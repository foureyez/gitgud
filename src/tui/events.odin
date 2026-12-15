package tui

import "core:os"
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
	F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
}

Modifier_Key :: enum {
	Shift,
	Alt,
	Ctrl,
}
Modifier_Keys :: bit_set[Modifier_Key]

Key_Event :: struct {
	key:  Key,
	char: rune,         // valid when key == .Char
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

// poll_event reads stdin (non-blocking, up to 100 ms wait set by VTIME) and
// returns the next Event, or nil if no input arrived.
poll_event :: proc() -> Event {
	buf: [32]byte
	n, _ := os.read(os.stdin, buf[:])
	if n <= 0 { return nil }
	return parse_event(buf[:n])
}

@(private)
parse_event :: proc(data: []byte) -> Event {
	if len(data) == 0 { return nil }

	b := data[0]

	if b == 0x1b {
		if len(data) == 1 { return Key_Event{key = .Escape} }

		switch data[1] {
		case '[': return parse_csi(data[2:])
		case 'O': return parse_ss3(data[2:])
		}

		// Alt + something: recursively parse the rest and tag with Alt.
		inner := parse_event(data[1:])
		if ke, ok := inner.(Key_Event); ok {
			ke.mods += {.Alt}
			return ke
		}
		return Key_Event{key = .Escape}
	}

	// Ctrl+letter: bytes 0x01–0x1a map to Ctrl+A … Ctrl+Z.
	if b >= 0x01 && b <= 0x1a && b != 0x09 && b != 0x0a && b != 0x0d {
		return Key_Event{key = .Char, char = rune('a' + b - 1), mods = {.Ctrl}}
	}

	switch b {
	case 0x09: return Key_Event{key = .Tab}
	case 0x0a, 0x0d: return Key_Event{key = .Enter}
	case 0x7f: return Key_Event{key = .Backspace}
	}

	// Regular printable character (may be multi-byte UTF-8).
	ch, _ := utf8.decode_rune(data)
	if ch != utf8.RUNE_ERROR {
		return Key_Event{key = .Char, char = ch}
	}

	return nil
}

// parse_csi handles CSI sequences: ESC [ <params> <final>
@(private)
parse_csi :: proc(data: []byte) -> Event {
	if len(data) == 0 { return Key_Event{key = .Escape} }

	params: [4]int
	param_idx := 0
	i := 0

	for i < len(data) && data[i] >= '0' && data[i] <= '9' {
		params[param_idx] = params[param_idx] * 10 + int(data[i] - '0')
		i += 1
	}

	if i < len(data) && data[i] == ';' {
		param_idx += 1
		i += 1
		for i < len(data) && data[i] >= '0' && data[i] <= '9' {
			params[param_idx] = params[param_idx] * 10 + int(data[i] - '0')
			i += 1
		}
	}

	if i >= len(data) { return Key_Event{key = .Escape} }

	// Decode modifier from second parameter (xterm convention: param2 - 1 = bitmask).
	mods := Modifier_Keys{}
	if param_idx >= 1 && params[1] >= 2 {
		m := params[1] - 1
		if m & 1 != 0 { mods += {.Shift} }
		if m & 2 != 0 { mods += {.Alt}   }
		if m & 4 != 0 { mods += {.Ctrl}  }
	}

	switch data[i] {
	case 'A': return Key_Event{key = .Up,       mods = mods}
	case 'B': return Key_Event{key = .Down,     mods = mods}
	case 'C': return Key_Event{key = .Right,    mods = mods}
	case 'D': return Key_Event{key = .Left,     mods = mods}
	case 'H': return Key_Event{key = .Home}
	case 'F': return Key_Event{key = .End}
	case 'Z': return Key_Event{key = .Back_Tab, mods = {.Shift}}
	case '~':
		switch params[0] {
		case 1, 7: return Key_Event{key = .Home}
		case 2:    return Key_Event{key = .Insert}
		case 3:    return Key_Event{key = .Delete}
		case 4, 8: return Key_Event{key = .End}
		case 5:    return Key_Event{key = .Page_Up}
		case 6:    return Key_Event{key = .Page_Down}
		case 11:   return Key_Event{key = .F1}
		case 12:   return Key_Event{key = .F2}
		case 13:   return Key_Event{key = .F3}
		case 14:   return Key_Event{key = .F4}
		case 15:   return Key_Event{key = .F5}
		case 17:   return Key_Event{key = .F6}
		case 18:   return Key_Event{key = .F7}
		case 19:   return Key_Event{key = .F8}
		case 20:   return Key_Event{key = .F9}
		case 21:   return Key_Event{key = .F10}
		case 23:   return Key_Event{key = .F11}
		case 24:   return Key_Event{key = .F12}
		}
	}

	return Key_Event{key = .Escape}
}

// parse_ss3 handles SS3 sequences: ESC O <char>  (F1-F4 and arrows on some terminals)
@(private)
parse_ss3 :: proc(data: []byte) -> Event {
	if len(data) == 0 { return Key_Event{key = .Escape} }
	switch data[0] {
	case 'A': return Key_Event{key = .Up}
	case 'B': return Key_Event{key = .Down}
	case 'C': return Key_Event{key = .Right}
	case 'D': return Key_Event{key = .Left}
	case 'H': return Key_Event{key = .Home}
	case 'F': return Key_Event{key = .End}
	case 'P': return Key_Event{key = .F1}
	case 'Q': return Key_Event{key = .F2}
	case 'R': return Key_Event{key = .F3}
	case 'S': return Key_Event{key = .F4}
	}
	return Key_Event{key = .Escape}
}
