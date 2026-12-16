package tui

import "core:unicode/utf8"

// Key identifies a keyboard input action.
Key :: enum {
	None,
	Char,
	Enter,
	Backspace,
	Delete,
	Insert,
	Escape,
	Tab,
	Back_Tab,
	Up,
	Down,
	Left,
	Right,
	Page_Up,
	Page_Down,
	Home,
	End,
	F1,
	F2,
	F3,
	F4,
	F5,
	F6,
	F7,
	F8,
	F9,
	F10,
	F11,
	F12,
}

Modifier_Key :: enum {
	Shift,
	Alt,
	Ctrl,
}
Modifier_Keys :: bit_set[Modifier_Key]

Key_Event :: struct {
	key:  Key,
	char: rune, // valid when key == .Char
	mods: Modifier_Keys,
}

Resize_Event :: struct {
	width, height: u16,
}

Mouse_Kind :: enum {
	Down,
	Up,
	Drag,
	Move,
	Scroll_Up,
	Scroll_Down,
	Scroll_Left,
	Scroll_Right,
}

Mouse_Button :: enum {
	None,
	Left,
	Middle,
	Right,
}

// Mouse_Event coordinates are 0-based cell positions.
Mouse_Event :: struct {
	kind:   Mouse_Kind,
	button: Mouse_Button,
	x, y:   u16,
	mods:   Modifier_Keys,
}

// Focus_Event reports that the terminal window gained or lost focus (terminals
// that support focus reporting, mode 1004, send it).
Focus_Event :: struct {
	focused: bool,
}

// Paste_Event carries bracketed-paste text (owned by the frame's temp allocator).
Paste_Event :: struct {
	text: string,
}

// Custom_Event is how background workers report to the UI thread: kind is an
// app-defined tag, data an app-owned payload the handler must free.
Custom_Event :: struct {
	kind: int,
	data: rawptr,
}

// Event is nil when there is nothing to process (read timed out).
Event :: union {
	Key_Event,
	Mouse_Event,
	Resize_Event,
	Paste_Event,
	Focus_Event,
	Custom_Event,
}

// parse_event decodes the first event in `data` and returns it together with
// the number of bytes consumed, so one read containing several keys (fast
// typing, paste, key repeat) yields several events. The event is nil for
// unrecognised sequences, which are still consumed. A consumed count of 0
// means the data is an incomplete prefix of an event (e.g. a multi-byte rune
// or CSI sequence split across reads): keep the bytes and parse again once
// more input arrives.
parse_event :: proc(data: []byte) -> (Event, int) {
	if len(data) == 0 { return nil, 0 }

	b := data[0]
	switch {
	case b == 0x1b:
		if len(data) == 1 { return Key_Event{key = .Escape}, 1 }
		switch data[1] {
		case '[':
			if len(data) > 2 {
				ev, n := parse_csi(data[2:])
				if n == 0 { return nil, 0 }
				return ev, n + 2
			}
		case 'O':
			if len(data) > 2 { return csi_key(data[2], 0), 3 }
		}
		// Alt + key: parse the rest and tag it with Alt.
		inner, n := parse_event(data[1:])
		if n == 0 { return nil, 0 }
		if ke, ok := inner.(Key_Event); ok {
			ke.mods += {.Alt}
			return ke, n + 1
		}
		return Key_Event{key = .Escape}, 1
	case b == '\t':
		return Key_Event{key = .Tab}, 1
	case b == '\r' || b == '\n':
		return Key_Event{key = .Enter}, 1
	case b == 0x7f:
		return Key_Event{key = .Backspace}, 1
	case b >= 0x01 && b <= 0x1a:
		// Ctrl+A … Ctrl+Z.
		return Key_Event{key = .Char, char = rune('a' + b - 1), mods = {.Ctrl}}, 1
	}

	if b >= 0xc2 && b <= 0xf4 && len(data) < 4 && !utf8.full_rune(data) {
		return nil, 0 // lead byte of a rune split across reads: wait for the rest
	}
	ch, n := utf8.decode_rune(data)
	if ch == utf8.RUNE_ERROR { return nil, 1 }
	return Key_Event{key = .Char, char = ch}, n
}

// parse_csi handles the part of a CSI sequence after ESC [ : <params> <final>.
@(private)
parse_csi :: proc(data: []byte) -> (Event, int) {
	if len(data) > 0 && data[0] == '<' { return parse_sgr_mouse(data[1:]) }
	if len(data) > 0 {
		switch data[0] {
		case 'I': return Focus_Event{focused = true}, 1 // ESC [ I
		case 'O': return Focus_Event{focused = false}, 1 // ESC [ O
		}
	}
	params: [4]int
	idx := 0
	for b, i in data {
		switch b {
		case '0' ..= '9':
			if idx < len(params) { params[idx] = params[idx] * 10 + int(b - '0') }
		case ';':
			idx += 1
		case 0x20 ..= 0x2f, 0x3a, 0x3c ..= 0x3f:
			// Intermediate bytes and private markers (? > = <): ignored.
		case 0x40 ..= 0x7e:
			if b == '~' { return tilde_key(params[0], params[1]), i + 1 }
			return csi_key(b, params[1]), i + 1
		case:
			return nil, i + 1 // byte outside the CSI grammar: malformed
		}
	}
	return nil, 0 // unterminated so far; may complete with more input
}

// decode_mods converts an xterm modifier parameter (1 + bitmask) to Modifier_Keys.
@(private)
decode_mods :: proc(param: int) -> (mods: Modifier_Keys) {
	if param < 2 { return }
	m := param - 1
	if m & 1 != 0 { mods += {.Shift} }
	if m & 2 != 0 { mods += {.Alt} }
	if m & 4 != 0 { mods += {.Ctrl} }
	return
}

// csi_key maps the final byte of a CSI or SS3 sequence to a key.
@(private)
csi_key :: proc(final: byte, mod_param: int) -> Event {
	key: Key
	switch final {
	case 'A':
		key = .Up
	case 'B':
		key = .Down
	case 'C':
		key = .Right
	case 'D':
		key = .Left
	case 'H':
		key = .Home
	case 'F':
		key = .End
	case 'P':
		key = .F1
	case 'Q':
		key = .F2
	case 'R':
		key = .F3
	case 'S':
		key = .F4
	case 'Z':
		return Key_Event{key = .Back_Tab, mods = {.Shift}}
	case:
		return nil
	}
	return Key_Event{key = key, mods = decode_mods(mod_param)}
}

// TILDE_KEYS maps the code of `ESC [ <code> ; <mods> ~` sequences to a key.
@(private, rodata)
TILDE_KEYS := [25]Key {
	1  = .Home,
	2  = .Insert,
	3  = .Delete,
	4  = .End,
	5  = .Page_Up,
	6  = .Page_Down,
	7  = .Home,
	8  = .End,
	11 = .F1,
	12 = .F2,
	13 = .F3,
	14 = .F4,
	15 = .F5,
	17 = .F6,
	18 = .F7,
	19 = .F8,
	20 = .F9,
	21 = .F10,
	23 = .F11,
	24 = .F12,
}

@(private)
tilde_key :: proc(code, mod_param: int) -> Event {
	if code < 0 || code >= len(TILDE_KEYS) || TILDE_KEYS[code] == .None { return nil }
	return Key_Event{key = TILDE_KEYS[code], mods = decode_mods(mod_param)}
}

// parse_sgr_mouse decodes SGR extended mouse reports (ESC [ < b ; x ; y M/m).
@(private)
parse_sgr_mouse :: proc(data: []byte) -> (Event, int) {
	params: [3]int
	idx := 0
	for b, i in data {
		switch b {
		case '0' ..= '9':
			if idx < len(params) { params[idx] = params[idx] * 10 + int(b - '0') }
		case ';':
			idx += 1
		case 'M', 'm':
			cb := params[0]
			ev := Mouse_Event {
				x = u16(max(params[1] - 1, 0)),
				y = u16(max(params[2] - 1, 0)),
			}
			if cb & 4 != 0 { ev.mods += {.Shift} }
			if cb & 8 != 0 { ev.mods += {.Alt} }
			if cb & 16 != 0 { ev.mods += {.Ctrl} }
			switch {
			case cb & 64 != 0:
				// Wheel: low 2 bits pick direction.
				switch cb & 3 {
				case 0: ev.kind = .Scroll_Up
				case 1: ev.kind = .Scroll_Down
				case 2: ev.kind = .Scroll_Left
				case 3: ev.kind = .Scroll_Right
				}
				ev.button = .None
			case cb & 32 != 0:
				// Motion: button 3 means no button held.
				btn := cb & 3
				ev.kind = .Move if btn == 3 else .Drag
				ev.button = Mouse_Button(btn + 1) if btn < 3 else .None
			case:
				ev.kind = .Down if b == 'M' else .Up
				ev.button = Mouse_Button((cb & 3) + 1) if cb & 3 < 3 else .None
			}
			return ev, i + 2 // include the leading '<'
		}
	}
	return nil, 0 // incomplete report: wait for more input
}
