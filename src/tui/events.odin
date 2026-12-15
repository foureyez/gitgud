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

// Event is nil when there is nothing to process (read timed out).
Event :: union {
	Key_Event,
	Resize_Event,
}

// parse_event decodes the first event in `data` and returns it together with
// the number of bytes consumed, so one read containing several keys (fast
// typing, paste, key repeat) yields several events. The event is nil for
// unrecognised sequences, which are still consumed.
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
				return ev, n + 2
			}
		case 'O':
			if len(data) > 2 { return csi_key(data[2], 0), 3 }
		}
		// Alt + key: parse the rest and tag it with Alt.
		inner, n := parse_event(data[1:])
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

	ch, n := utf8.decode_rune(data)
	if ch == utf8.RUNE_ERROR { return nil, 1 }
	return Key_Event{key = .Char, char = ch}, n
}

// parse_csi handles the part of a CSI sequence after ESC [ : <params> <final>.
@(private)
parse_csi :: proc(data: []byte) -> (Event, int) {
	params: [4]int
	idx := 0
	for b, i in data {
		switch b {
		case '0' ..= '9':
			if idx < len(params) { params[idx] = params[idx] * 10 + int(b - '0') }
		case ';':
			idx += 1
		case 0x40 ..= 0x7e:
			if b == '~' { return tilde_key(params[0], params[1]), i + 1 }
			return csi_key(b, params[1]), i + 1
		}
	}
	return nil, len(data) // unterminated sequence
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
