package tui

import "base:runtime"
import "core:log"
import "core:os"
import "core:strings"

import "../prof"

// Platform backends (terminal_posix.odin / terminal_windows.odin) provide:
//   _enable_raw_mode()   – save the current mode, switch to raw input + VT output
//   _disable_raw_mode()  – restore the saved mode
//   _terminal_size()     – window size in cells (0, 0 if unknown)
//   _read_input(buf, ms) – wait up to ms (-1 = forever) for input or a wake-up
//   _wake_init/_wake_destroy/_wake – doorbell that interrupts _read_input
//   _suspend()           – stop the process until continued (no-op on Windows)

Terminal :: struct {
	current:   Buffer,
	previous:  Buffer,
	output:    strings.Builder, // reused render scratch buffer
	input:     [64]byte, // unparsed input bytes carried between polls
	input_len: int,
	paste:     strings.Builder, // bracketed-paste accumulator
	styles:    ^Style_Table, // shared by both buffers: resolves Cell.style
	depth:     Color_Depth, // how many colours the terminal shows; RGB is converted to fit
	base:      Style, // colours for cells that leave them unset (see terminal_set_base)
}

@(private)
raw_enabled: bool

// Alternate screen, hidden cursor, mouse (press/drag/SGR) and bracketed paste.
@(private)
ENTER_SEQ :: "\x1b[?1049h\x1b[?25l\x1b[2J\x1b[?1000h\x1b[?1002h\x1b[?1006h\x1b[?2004h\x1b[?1004h"
@(private)
LEAVE_SEQ :: "\x1b[0m\x1b[?1004l\x1b[?2004l\x1b[?1006l\x1b[?1002l\x1b[?1000l\x1b[?25h\x1b[?1049l"

// terminal_init switches to raw mode and the alternate screen, and allocates
// buffers sized to the window. Pair with terminal_destroy.
init :: proc(allocator := context.allocator) -> Terminal {
	_enable_raw_mode()
	raw_enabled = true
	_wake_init()
	os.write_string(os.stdout, ENTER_SEQ)

	w, h := terminal_size()
	log.debugf("terminal size %dx%d", w, h)
	t := terminal_create(Rect{0, 0, w, h}, allocator)
	t.depth = color_depth_detect()
	log.debugf("colour depth %v", t.depth)
	return t
}

// terminal_set_color_depth overrides the detected colour depth (e.g. from a
// user setting when detection guesses wrong, as under tmux).
terminal_set_color_depth :: proc(t: ^Terminal, depth: Color_Depth) {
	t.depth = depth
	terminal_invalidate(t)
}

// terminal_set_base sets the foreground / background / modifiers used for
// every cell that does not specify its own. A theme sets its background and
// text colour here once, so no widget has to know about them. The whole
// screen is repainted.
terminal_set_base :: proc(t: ^Terminal, base: Style) {
	t.base = base
	terminal_invalidate(t)
}

// terminal_invalidate makes the next render redraw every cell.
terminal_invalidate :: proc(t: ^Terminal) {
	for &c in t.previous.content { c = Cell{char = -1, style = 0xffff} } // never equal to a real cell
}

// terminal_destroy restores the terminal and releases all buffers.
destroy :: proc(t: ^Terminal, allocator := context.allocator) {
	terminal_restore()
	_wake_destroy()
	strings.builder_destroy(&t.paste)
	terminal_free(t, allocator)
}

// terminal_create allocates a Terminal of the given size without touching the
// real terminal. Use it with terminal_render for tests and benchmarks.
terminal_create :: proc(area: Rect, allocator := context.allocator) -> Terminal {
	styles := new(Style_Table, allocator)
	style_table_init(styles, allocator)
	return Terminal {
		current = buffer_new(area, allocator, styles),
		previous = buffer_new(area, allocator, styles),
		output = strings.builder_make(allocator),
		styles = styles,
		depth = .True_Color,
	}
}

// terminal_free releases the buffers of a Terminal from terminal_create.
terminal_free :: proc(t: ^Terminal, allocator := context.allocator) {
	buffer_free(&t.current, allocator)
	buffer_free(&t.previous, allocator)
	strings.builder_destroy(&t.output)
	style_table_destroy(t.styles)
	free(t.styles, allocator)
	t.styles = nil
}

// terminal_restore leaves the alternate screen, shows the cursor and restores
// the original terminal mode. Safe to call more than once.
terminal_restore :: proc() {
	if !raw_enabled {return}
	os.write_string(os.stdout, LEAVE_SEQ)
	_disable_raw_mode()
	raw_enabled = false
	log.debug("terminal restored")
}

// assertion_failure_proc restores the terminal before reporting a panic or
// failed assertion. Install with:
//   context.assertion_failure_proc = tui.assertion_failure_proc
assertion_failure_proc :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
	terminal_restore()
	runtime.default_assertion_failure_proc(prefix, message, loc)
}

// terminal_size returns the window size in cells, falling back to 80x24.
terminal_size :: proc() -> (width, height: u16) {
	width, height = _terminal_size()
	if width == 0 {width = 80}
	if height == 0 {height = 24}
	return
}

// terminal_resize resizes both buffers if the window size changed and clears
// the screen so the next flush redraws everything. Returns true on change.
terminal_resize :: proc(t: ^Terminal, allocator := context.allocator) -> bool {
	w, h := terminal_size()
	if w == t.current.area.width && h == t.current.area.height {return false}
	buffer_resize(&t.current, Rect{0, 0, w, h}, allocator)
	buffer_resize(&t.previous, Rect{0, 0, w, h}, allocator)
	os.write_string(os.stdout, "\x1b[0m\x1b[2J")
	log.debugf("terminal resized to %dx%d", w, h)
	return true
}

@(private, rodata)
MODIFIER_SGR := [Modifier]int {
	.Bold      = 1,
	.Dim       = 2,
	.Italic    = 3,
	.Underline = 4,
	.Blink     = 5,
	.Reverse   = 7,
	.Hidden    = 8,
}

// terminal_flush writes the cells that differ between `current` and `previous`
// to stdout in one batched write, then swaps the buffers and clears `current`
// for the next frame.
flush :: proc(t: ^Terminal) {
	prof.scope(#procedure)
	if frame := terminal_render(t); len(frame) > 0 {
		prof.scope("write stdout")
		os.write_string(os.stdout, frame)
	}
}

// terminal_render builds the ANSI output for the changed cells into t.output,
// swaps the buffers and clears `current`, without writing anything. Returns ""
// when nothing changed. terminal_flush = terminal_render + one write.
terminal_render :: proc(t: ^Terminal) -> string {
	prof.scope(#procedure)
	sb := &t.output
	strings.builder_reset(sb)

	width := int(t.current.area.width)
	next_x, next_y := -1, -1 // where the terminal cursor sits after the last write
	last_id: Style_Id
	style_set := false

	for cell, i in t.current.content {
		if cell == t.previous.content[i] || cell.char == WIDE_CONTINUATION {continue}
		x, y := i % width, i / width

		if x != next_x || y != next_y {
			strings.write_string(sb, "\x1b[")
			strings.write_int(sb, y + 1)
			strings.write_byte(sb, ';')
			strings.write_int(sb, x + 1)
			strings.write_byte(sb, 'H')
		}

		if !style_set || cell.style != last_id {
			style := style_lookup(t.styles, cell.style)
			if style.fg == nil { style.fg = t.base.fg }
			if style.bg == nil { style.bg = t.base.bg }
			style.mods += t.base.mods
			strings.write_string(sb, "\x1b[0")
			for m in style.mods {
				strings.write_byte(sb, ';')
				strings.write_int(sb, MODIFIER_SGR[m])
			}
			strings.write_byte(sb, ';')
			write_color_sgr(sb, style.fg, t.depth, false)
			strings.write_byte(sb, ';')
			write_color_sgr(sb, style.bg, t.depth, true)
			strings.write_byte(sb, 'm')
			last_id, style_set = cell.style, true
		}

		strings.write_rune(sb, cell.char)
		next_x, next_y = x + int(rune_width(cell.char)), y
	}

	if strings.builder_len(sb^) > 0 {
		strings.write_string(sb, "\x1b[0m")
	}

	t.current, t.previous = t.previous, t.current
	buffer_reset(&t.current)
	return strings.to_string(sb^)
}

// suspend hands the terminal back to the shell (like Ctrl+Z in vim) and
// blocks until the process is continued, then re-enters the TUI and forces a
// full redraw. Call it from the Ctrl+Z key handler. No-op on Windows.
suspend :: proc(t: ^Terminal) {
	terminal_restore()
	_suspend()
	_enable_raw_mode()
	raw_enabled = true
	os.write_string(os.stdout, ENTER_SEQ)
	terminal_resize(t)
	terminal_invalidate(t)
	log.debug("resumed from suspend")
}

@(private)
PASTE_START :: "\x1b[200~"
@(private)
PASTE_END :: "\x1b[201~"

// poll_event returns the next event: posted events first (see post_event),
// then terminal resizes, then input. It waits up to timeout_ms (-1 = until
// something happens) and returns nil on timeout.
poll_event :: proc(t: ^Terminal, timeout_ms := 100) -> Event {
	if ev := next_event_ready(t); ev != nil { return ev }
	if t.input_len == 0 {
		prof.scope("wait for input") // idle time, not work
		t.input_len = max(_read_input(t.input[:], timeout_ms), 0)
		if t.input_len == 0 { return next_event_ready(t) }
	}
	if t.input_len >= len(PASTE_START) && string(t.input[:len(PASTE_START)]) == PASTE_START {
		consume_input(t, len(PASTE_START))
		return read_paste(t)
	}
	ev, n := parse_event(t.input[:t.input_len])
	if n == 0 {
		// Incomplete sequence split across reads: wait briefly for the rest.
		more := 0
		if t.input_len < len(t.input) { more = _read_input(t.input[t.input_len:], 50) }
		if more > 0 {
			t.input_len += more
			return poll_event(t, 0)
		}
		n = t.input_len // never completed: drop the fragment so we can't stall
	}
	n = clamp(n, 1, t.input_len)
	if ev == nil {
		log.debugf("dropped %d unparsed input byte(s): %q", n, t.input[:n])
	}
	consume_input(t, n)
	return ev
}

@(private)
next_event_ready :: proc(t: ^Terminal) -> Event {
	if ev := next_posted(); ev != nil { return ev }
	if terminal_resize(t) { return Resize_Event{t.current.area.width, t.current.area.height} }
	return nil
}

@(private)
consume_input :: proc(t: ^Terminal, n: int) {
	copy(t.input[:], t.input[n:t.input_len])
	t.input_len -= n
}

// read_paste collects bytes until the bracketed-paste terminator arrives.
@(private)
read_paste :: proc(t: ^Terminal) -> Event {
	if t.paste.buf == nil { t.paste = strings.builder_make(runtime.heap_allocator()) }
	strings.builder_reset(&t.paste)
	for {
		if t.input_len > 0 {
			strings.write_bytes(&t.paste, t.input[:t.input_len])
			t.input_len = 0
		}
		if end := strings.index(strings.to_string(t.paste), PASTE_END); end >= 0 {
			text := strings.clone(strings.to_string(t.paste)[:end], context.temp_allocator)
			// Anything after the terminator is ordinary input.
			rest := strings.to_string(t.paste)[end + len(PASTE_END):]
			n := min(len(rest), len(t.input))
			copy(t.input[:], rest[:n])
			t.input_len = n
			return Paste_Event{text}
		}
		t.input_len = max(_read_input(t.input[:], 1000), 0)
		if t.input_len == 0 && strings.builder_len(t.paste) > 1 << 26 { break } // runaway guard
	}
	return nil
}

// write_raw sends bytes straight to the terminal, outside the frame diff. It is
// for escape sequences that have no cell on screen (setting the clipboard with
// OSC 52). Call it from the UI thread, between frames.
write_raw :: proc(s: string) {
	os.write_string(os.stdout, s)
}
