package tui

import "core:sync"
import "core:testing"

@(test)
test_parse_event :: proc(t: ^testing.T) {
	Case :: struct {
		input:    string,
		event:    Event,
		consumed: int,
	}
	cases := []Case {
		// Plain and control characters.
		{"jk", Key_Event{key = .Char, char = 'j'}, 1},
		{"é", Key_Event{key = .Char, char = 'é'}, 2},
		{"中", Key_Event{key = .Char, char = '中'}, 3},
		{"\r", Key_Event{key = .Enter}, 1},
		{"\n", Key_Event{key = .Enter}, 1},
		{"\t", Key_Event{key = .Tab}, 1},
		{"\x7f", Key_Event{key = .Backspace}, 1},
		{"\x03", Key_Event{key = .Char, char = 'c', mods = {.Ctrl}}, 1},
		{"\xff", nil, 1}, // invalid UTF-8 is skipped

		// Focus reporting.
		{"\x1b[I", Focus_Event{focused = true}, 3},
		{"\x1b[O", Focus_Event{focused = false}, 3},

		// Escape and Alt.
		{"\x1b", Key_Event{key = .Escape}, 1},
		{"\x1bx", Key_Event{key = .Char, char = 'x', mods = {.Alt}}, 2},
		{"\x1b\x01", Key_Event{key = .Char, char = 'a', mods = {.Ctrl, .Alt}}, 2},
		{"\x1b[", Key_Event{key = .Char, char = '[', mods = {.Alt}}, 2},
		{"\x1bO", Key_Event{key = .Char, char = 'O', mods = {.Alt}}, 2},

		// CSI sequences, with and without modifiers.
		{"\x1b[A\x1b[B", Key_Event{key = .Up}, 3},
		{"\x1b[1;5A", Key_Event{key = .Up, mods = {.Ctrl}}, 6},
		{"\x1b[1;5C", Key_Event{key = .Right, mods = {.Ctrl}}, 6},
		{"\x1b[1;2H", Key_Event{key = .Home, mods = {.Shift}}, 6},
		{"\x1b[F", Key_Event{key = .End}, 3},
		{"\x1b[Z", Key_Event{key = .Back_Tab, mods = {.Shift}}, 3},

		// Tilde codes.
		{"\x1b[3~", Key_Event{key = .Delete}, 4},
		{"\x1b[5~", Key_Event{key = .Page_Up}, 4},
		{"\x1b[6;5~", Key_Event{key = .Page_Down, mods = {.Ctrl}}, 6},
		{"\x1b[15~", Key_Event{key = .F5}, 5},
		{"\x1b[24;3~", Key_Event{key = .F12, mods = {.Alt}}, 7},

		// SS3 sequences.
		{"\x1bOP", Key_Event{key = .F1}, 3},
		{"\x1bOA", Key_Event{key = .Up}, 3},

		// Unknown / unterminated sequences are consumed, not turned into Escape.
		{"\x1b[99~x", nil, 5},
		{"\x1b[?1u", nil, 5},
		{"\x1b[12;3", nil, 0}, // unterminated: wait for more input
	}
	for c in cases {
		ev, n := parse_event(transmute([]byte)c.input)
		testing.expectf(t, ev == c.event, "%q: got %v, want %v", c.input, ev, c.event)
		testing.expectf(t, n == c.consumed, "%q: consumed %d, want %d", c.input, n, c.consumed)
	}

	ev, n := parse_event(nil)
	testing.expect(t, ev == nil && n == 0)
}

@(test)
test_poll_event_drains_queued_input :: proc(t: ^testing.T) {
	// Buffers match the current window size, so poll_event does not resize.
	w, h := terminal_size()
	term := Terminal {
		current  = buffer_new(Rect{0, 0, w, h}),
		previous = buffer_new(Rect{0, 0, w, h}),
	}
	defer {
		buffer_free(&term.current)
		buffer_free(&term.previous)
	}

	queue_test_begin()
	defer sync.mutex_unlock(&queue_test_mu)

	// Three keys arriving in a single read.
	input := "j\x1b[Bq"
	copy(term.input[:], input)
	term.input_len = len(input)

	testing.expect_value(t, poll_event(&term), Event(Key_Event{key = .Char, char = 'j'}))
	testing.expect_value(t, poll_event(&term), Event(Key_Event{key = .Down}))
	testing.expect_value(t, poll_event(&term), Event(Key_Event{key = .Char, char = 'q'}))
	testing.expect_value(t, term.input_len, 0)
}

@(test)
test_parse_sgr_mouse :: proc(t: ^testing.T) {
	ev, n := parse_event(transmute([]byte)string("\x1b[<0;10;5M"))
	m, ok := ev.(Mouse_Event)
	testing.expect(t, ok)
	testing.expect_value(t, n, 10)
	testing.expect_value(t, m.kind, Mouse_Kind.Down)
	testing.expect_value(t, m.button, Mouse_Button.Left)
	testing.expect_value(t, m.x, 9)
	testing.expect_value(t, m.y, 4)

	ev, _ = parse_event(transmute([]byte)string("\x1b[<0;10;5m"))
	m, _ = ev.(Mouse_Event)
	testing.expect_value(t, m.kind, Mouse_Kind.Up)

	ev, _ = parse_event(transmute([]byte)string("\x1b[<65;1;1M"))
	m, _ = ev.(Mouse_Event)
	testing.expect_value(t, m.kind, Mouse_Kind.Scroll_Down)

	ev, _ = parse_event(transmute([]byte)string("\x1b[<32;3;4M"))
	m, _ = ev.(Mouse_Event)
	testing.expect_value(t, m.kind, Mouse_Kind.Drag)
	testing.expect_value(t, m.button, Mouse_Button.Left)
}

@(test)
test_parse_incomplete :: proc(t: ^testing.T) {
	// A 3-byte rune ('€' = E2 82 AC) cut after 1 and 2 bytes: wait for more.
	euro := transmute([]byte)string("€")
	for cut in 1 ..< len(euro) {
		ev, n := parse_event(euro[:cut])
		testing.expect(t, ev == nil && n == 0)
	}
	ev, n := parse_event(euro)
	ke, ok := ev.(Key_Event)
	testing.expect(t, ok && ke.char == '€' && n == 3)

	// CSI / SGR mouse sequences cut short: wait for more.
	for s in ([]string{"\x1b[1;", "\x1b[<0;10", "\x1b[<0;10;"}) {
		ev, n = parse_event(transmute([]byte)s)
		testing.expect(t, ev == nil && n == 0)
	}
	// Alt + split rune is also incomplete.
	ev, n = parse_event([]byte{0x1b, 0xe2})
	testing.expect(t, ev == nil && n == 0)
	// Garbage inside a CSI is consumed, not stalled on.
	ev, n = parse_event(transmute([]byte)string("\x1b[1\x01"))
	testing.expect(t, ev == nil && n > 0)
}
