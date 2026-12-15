package tui

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"

// Winsize is the kernel struct returned by TIOCGWINSZ ioctl.
Winsize :: struct {
	rows, cols:     u16,
	xpixel, ypixel: u16,
}

TIOCGWINSZ :: u32(0x5413)

Terminal :: struct {
	current:    Buffer,
	previous:   Buffer,
	output:     strings.Builder, // reused render scratch buffer
	raw_saved:  posix.termios,
	raw_mode:   bool,
	alt_screen: bool,
}

// terminal_new creates a Terminal sized to the current terminal dimensions.
terminal_new :: proc(allocator := context.allocator) -> Terminal {
	w, h := terminal_size()
	area := Rect{0, 0, w, h}
	t := Terminal{
		current  = buffer_new(area, allocator),
		previous = buffer_new(area, allocator),
		output   = strings.builder_make(allocator),
	}
	return t
}

// terminal_free releases all buffers.
terminal_free :: proc(t: ^Terminal, allocator := context.allocator) {
	buffer_free(&t.current,  allocator)
	buffer_free(&t.previous, allocator)
	strings.builder_destroy(&t.output)
}

// terminal_size queries the kernel for the current terminal dimensions.
terminal_size :: proc() -> (width, height: u16) {
	ws: Winsize
	linux.ioctl(linux.Fd(1), TIOCGWINSZ, uintptr(&ws))
	if ws.cols == 0 { ws.cols = 80 }
	if ws.rows == 0 { ws.rows = 24 }
	return ws.cols, ws.rows
}

// terminal_enter_raw_mode switches stdin to raw (non-canonical, no-echo) mode.
terminal_enter_raw_mode :: proc(t: ^Terminal) {
	posix.tcgetattr(posix.STDIN_FILENO, &t.raw_saved)
	raw := t.raw_saved

	// Local flags: disable echo, canonical mode, signal generation, extensions.
	raw.c_lflag -= {.ECHO, .ICANON, .ISIG, .IEXTEN}
	// Input flags: disable XON/XOFF, CR→NL translation, break signal, parity, strip.
	raw.c_iflag -= {.IXON, .ICRNL, .BRKINT, .INPCK, .ISTRIP}
	// Output flags: disable post-processing.
	raw.c_oflag -= {.OPOST}
	// Control flags: 8-bit characters (CS8 = CS6 | CS7 bits).
	raw.c_cflag -= {.CS6, .CS7}
	raw.c_cflag += {.CS6, .CS7}
	// Non-blocking read with 100 ms timeout.
	raw.c_cc[.VMIN]  = 0
	raw.c_cc[.VTIME] = 1

	posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &raw)
	t.raw_mode = true
}

// terminal_exit_raw_mode restores the saved terminal settings.
terminal_exit_raw_mode :: proc(t: ^Terminal) {
	if !t.raw_mode { return }
	posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &t.raw_saved)
	t.raw_mode = false
}

// terminal_enter_alt_screen switches to the alternate screen buffer and hides the cursor.
terminal_enter_alt_screen :: proc(t: ^Terminal) {
	os.write_string(os.stdout, "\x1b[?1049h\x1b[?25l")
	t.alt_screen = true
}

// terminal_exit_alt_screen restores the primary screen buffer and shows the cursor.
terminal_exit_alt_screen :: proc(t: ^Terminal) {
	if !t.alt_screen { return }
	os.write_string(os.stdout, "\x1b[?1049l\x1b[?25h")
	t.alt_screen = false
}

// terminal_resize updates both buffers to the current terminal dimensions,
// forcing a full redraw on the next flush.
terminal_resize :: proc(t: ^Terminal, allocator := context.allocator) {
	w, h := terminal_size()
	buffer_resize(&t.current,  Rect{0, 0, w, h}, allocator)
	buffer_resize(&t.previous, Rect{0, 0, w, h}, allocator)
}

// terminal_flush diffs current vs previous buffer and writes only the changed
// cells to stdout as a batched ANSI escape sequence, then swaps the buffers.
terminal_flush :: proc(t: ^Terminal) {
	updates := buffer_diff(&t.previous, &t.current, context.temp_allocator)
	defer delete(updates, context.temp_allocator)

	if len(updates) == 0 { return }

	strings.builder_reset(&t.output)
	sb := &t.output

	last_x    : i32 = -2
	last_y    : i32 = -1
	last_style: Style = {}
	style_set := false

	for u in updates {
		x, y, cell := u.x, u.y, u.cell

		// Only emit cursor-move if not continuing on the same row.
		if i32(y) != last_y || i32(x) != last_x + 1 {
			fmt.sbprintf(sb, "\x1b[%d;%dH", y + 1, x + 1)
		}

		// Emit SGR only when the style actually changes.
		if !style_set || cell.style != last_style {
			strings.write_string(sb, "\x1b[0m") // reset all

			s := cell.style
			if .Bold      in s.mods { strings.write_string(sb, "\x1b[1m") }
			if .Dim       in s.mods { strings.write_string(sb, "\x1b[2m") }
			if .Italic    in s.mods { strings.write_string(sb, "\x1b[3m") }
			if .Underline in s.mods { strings.write_string(sb, "\x1b[4m") }
			if .Blink     in s.mods { strings.write_string(sb, "\x1b[5m") }
			if .Reverse   in s.mods { strings.write_string(sb, "\x1b[7m") }
			if .Hidden    in s.mods { strings.write_string(sb, "\x1b[8m") }

			fg := color_ansi_fg(s.fg)
			bg := color_ansi_bg(s.bg)
			fmt.sbprintf(sb, "\x1b[%d;%dm", fg, bg)

			last_style = s
			style_set  = true
		}

		strings.write_rune(sb, cell.char)

		last_x = i32(x)
		last_y = i32(y)
	}

	// Park the cursor out of the way and reset SGR.
	strings.write_string(sb, "\x1b[0m")

	os.write(os.stdout, transmute([]byte)strings.to_string(t.output))

	// Swap: copy current → previous, then clear current for the next frame.
	copy(t.previous.content, t.current.content)
	t.previous.area = t.current.area
	buffer_reset(&t.current)
}
