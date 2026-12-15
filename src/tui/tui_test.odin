package tui

import "core:strings"
import "core:testing"

@(test)
test_parse_event :: proc(t: ^testing.T) {
	Case :: struct {
		input:    string,
		event:    Event,
		consumed: int,
	}
	cases := []Case {
		{"jk", Key_Event{key = .Char, char = 'j'}, 1},
		{"é", Key_Event{key = .Char, char = 'é'}, 2},
		{"\r", Key_Event{key = .Enter}, 1},
		{"\x03", Key_Event{key = .Char, char = 'c', mods = {.Ctrl}}, 1},
		{"\x1b", Key_Event{key = .Escape}, 1},
		{"\x1bx", Key_Event{key = .Char, char = 'x', mods = {.Alt}}, 2},
		{"\x1b[A\x1b[B", Key_Event{key = .Up}, 3},
		{"\x1b[1;5C", Key_Event{key = .Right, mods = {.Ctrl}}, 6},
		{"\x1b[1;2H", Key_Event{key = .Home, mods = {.Shift}}, 6},
		{"\x1b[3~", Key_Event{key = .Delete}, 4},
		{"\x1b[24;3~", Key_Event{key = .F12, mods = {.Alt}}, 7},
		{"\x1bOP", Key_Event{key = .F1}, 3},
		{"\x1b[Z", Key_Event{key = .Back_Tab, mods = {.Shift}}, 3},
		{"\x1b[99~x", nil, 5}, // unknown sequences are consumed, not turned into Escape
	}
	for c in cases {
		ev, n := parse_event(transmute([]byte)c.input)
		testing.expectf(t, ev == c.event, "%q: got %v, want %v", c.input, ev, c.event)
		testing.expectf(t, n == c.consumed, "%q: consumed %d, want %d", c.input, n, c.consumed)
	}
}

@(test)
test_layout_split :: proc(t: ^testing.T) {
	area := Rect{0, 0, 100, 10}
	sizes :: proc(constraints: []Constraint, area: Rect) -> [dynamic]u16 {
		out: [dynamic]u16
		for r in layout_split(layout_horizontal(constraints), area, context.temp_allocator) {
			append(&out, r.width)
		}
		return out
	}
	expect_sizes :: proc(t: ^testing.T, got: [dynamic]u16, want: []u16, loc := #caller_location) {
		defer delete(got)
		testing.expectf(t, len(got) == len(want), "got %v, want %v", got, want, loc = loc)
		for w, i in want {
			testing.expectf(t, got[i] == w, "got %v, want %v", got, want, loc = loc)
		}
	}

	expect_sizes(t, sizes({Length(10), Fill(1), Fill(3)}, area), {10, 22, 68})
	expect_sizes(t, sizes({Percentage(38), Fill(1)}, area), {38, 62})
	// Min_Size keeps its minimum next to Fill, but grows when there is no Fill.
	expect_sizes(t, sizes({Min_Size(20), Fill(1)}, area), {20, 80})
	expect_sizes(t, sizes({Min_Size(20), Length(30)}, area), {70, 30})
	// Max_Size takes up to its limit.
	expect_sizes(t, sizes({Max_Size(30), Fill(1)}, area), {30, 70})
	expect_sizes(t, sizes({Length(90), Max_Size(30)}, area), {90, 10})

	rects := layout_split(layout_horizontal({Length(10), Fill(1)}, spacing = 2), area, context.temp_allocator)
	testing.expect_value(t, rects[1], Rect{12, 0, 88, 10})
	free_all(context.temp_allocator)
}

@(test)
test_buffer_wide_runes :: proc(t: ^testing.T) {
	b := buffer_new(Rect{0, 0, 4, 1})
	defer buffer_free(&b)

	x := buffer_set_string(&b, 0, 0, "中a", STYLE_DEFAULT)
	testing.expect_value(t, x, 3)
	testing.expect_value(t, b.content[0].char, '中')
	testing.expect_value(t, b.content[1].char, WIDE_CONTINUATION)
	testing.expect_value(t, b.content[2].char, 'a')

	// Overwriting the right half of a wide rune blanks the left half.
	buffer_set(&b, 1, 0, 'z', STYLE_DEFAULT)
	testing.expect_value(t, b.content[0].char, ' ')
	testing.expect_value(t, b.content[1].char, 'z')

	// A wide rune never splits across the right edge.
	buffer_reset(&b)
	testing.expect_value(t, buffer_set_string(&b, 2, 0, "ab中", STYLE_DEFAULT), 4)
	testing.expect_value(t, buffer_set(&b, 3, 0, '中', STYLE_DEFAULT), 1)
	testing.expect_value(t, b.content[3].char, ' ')

	// Tabs expand to spaces instead of being dropped as control characters.
	buffer_reset(&b)
	testing.expect_value(t, buffer_set_string(&b, 0, 0, "\tx", STYLE_DEFAULT, 4), 0 + TAB_WIDTH)
	testing.expect_value(t, string_width("\tx"), TAB_WIDTH + 1)

	// Truncation accounts for display width.
	buffer_reset(&b)
	buffer_set_string_truncated(&b, 0, 0, "中文字", STYLE_DEFAULT, 4)
	testing.expect_value(t, b.content[0].char, '中')
	testing.expect_value(t, b.content[2].char, '…')
}

@(test)
test_render_frame_clears_stale_cells :: proc(t: ^testing.T) {
	area := Rect{0, 0, 5, 1}
	term := Terminal {
		current  = buffer_new(area),
		previous = buffer_new(area),
		output   = strings.builder_make(),
	}
	defer {
		buffer_free(&term.current)
		buffer_free(&term.previous)
		strings.builder_destroy(&term.output)
	}

	buffer_set_string(&term.current, 0, 0, "abc", STYLE_DEFAULT)
	testing.expect(t, strings.contains(render_frame(&term), "abc"))

	// An unchanged frame produces no output...
	buffer_set_string(&term.current, 0, 0, "abc", STYLE_DEFAULT)
	testing.expect_value(t, render_frame(&term), "")

	// ...and must not leave stale content behind for the next frame.
	buffer_set_string(&term.current, 0, 0, "a", STYLE_DEFAULT)
	frame := render_frame(&term)
	testing.expectf(t, strings.contains(frame, "\x1b[1;2H"), "expected cursor move to clear 'bc', got %q", frame)
	testing.expect_value(t, term.previous.content[1].char, ' ')
}

@(test)
test_paragraph :: proc(t: ^testing.T) {
	spans := []Span{{"one\ntwo", STYLE_DEFAULT}, {"!\nthree\n", STYLE_DEFAULT}}
	testing.expect_value(t, paragraph_line_count(spans), 3)
	testing.expect_value(t, paragraph_line_count({{"a", {}}, {"b", {}}}), 1)

	b := buffer_new(Rect{0, 0, 6, 2})
	defer buffer_free(&b)
	paragraph_render(Paragraph{spans = spans, scroll = 1}, &b, b.area)
	testing.expect_value(t, b.content[0].char, 't')
	testing.expect_value(t, b.content[3].char, '!')
	testing.expect_value(t, b.content[6].char, 't') // "three"
	free_all(context.temp_allocator)
}

@(test)
test_scrollbar_thumb_reaches_end :: proc(t: ^testing.T) {
	b := buffer_new(Rect{0, 0, 1, 12}) // track of 10 cells
	defer buffer_free(&b)
	sb := scrollbar_default()
	scrollbar_render(sb, Scrollbar_State{content_length = 100, viewport_size = 10, position = 90}, &b, b.area)
	testing.expect_value(t, b.content[10].char, sb.thumb_symbol)
	testing.expect_value(t, b.content[1].char, sb.track_symbol)
}

@(test)
test_color_codes :: proc(t: ^testing.T) {
	testing.expect_value(t, color_ansi_fg(.Default), 39)
	testing.expect_value(t, color_ansi_fg(.Red), 31)
	testing.expect_value(t, color_ansi_fg(.Bright_White), 97)
	testing.expect_value(t, color_ansi_bg(.Bright_Black), 100)
}
