package tui

import "core:strings"
import "core:testing"

@(private = "file")
Act :: enum {
	Up,
	Quit,
}

@(test)
test_bindings :: proc(t: ^testing.T) {
	table := []Binding(Act) {
		{key_char('k'), "k/↑", "up", .Up},
		{key_special(.Up), "k/↑", "up", .Up},
		{key_char('q'), "q", "quit", .Quit},
	}
	a, ok := binding_find(table, key_special(.Up))
	testing.expect(t, ok && a == .Up)
	a, ok = binding_find(table, key_char('q'))
	testing.expect(t, ok && a == .Quit)
	_, ok = binding_find(table, key_char('q', {.Ctrl}))
	testing.expect(t, !ok)

	b := buffer_new(Rect{0, 0, 30, 1})
	defer buffer_free(&b)
	hints_render(table, &b, b.area, {}, {})
	testing.expect(t, strings.has_prefix(row_text(&b, 0), "k/↑ up  q quit  "))
}

@(test)
test_popup_helpers :: proc(t: ^testing.T) {
	testing.expect_value(t, rect_centered(Rect{0, 0, 20, 10}, 10, 4), Rect{5, 3, 10, 4})
	testing.expect_value(t, rect_centered(Rect{0, 0, 6, 3}, 10, 4), Rect{0, 0, 6, 3})
}

@(test)
test_hints_are_shown_whole_or_not_at_all :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	bindings := []Binding(int){
		{label = "q", desc = "quit"},
		{label = "Ctrl+p", desc = "palette"},
		{label = "j/k", desc = "move"},
	}
	// "q quit" + 2 spaces is 8 columns, "Ctrl+p palette" 14 more, "j/k move" 8 more.
	b := buffer_new(Rect{0, 0, 40, 1})
	defer buffer_free(&b)

	// 24 columns hold the first two; the third would be cut off, so it is left out entirely.
	hints_render(bindings, &b, Rect{0, 0, 24, 1}, STYLE_DEFAULT, STYLE_DEFAULT)
	text := strings.trim_right(row_text(&b, 0), " ")
	testing.expect_value(t, text, "q quit  Ctrl+p palette")

	// 21 columns: the second hint no longer fits, so only the first is drawn (no "Ctrl+p pala").
	buffer_reset(&b)
	hints_render(bindings, &b, Rect{0, 0, 21, 1}, STYLE_DEFAULT, STYLE_DEFAULT)
	testing.expect_value(t, strings.trim_right(row_text(&b, 0), " "), "q quit")

	// Room for everything: all three appear (the last needs no trailing spaces).
	buffer_reset(&b)
	hints_render(bindings, &b, Rect{0, 0, 32, 1}, STYLE_DEFAULT, STYLE_DEFAULT)
	testing.expect_value(t, strings.trim_right(row_text(&b, 0), " "), "q quit  Ctrl+p palette  j/k move")

	// Too narrow for even the first hint: nothing, rather than "q qui".
	buffer_reset(&b)
	hints_render(bindings, &b, Rect{0, 0, 5, 1}, STYLE_DEFAULT, STYLE_DEFAULT)
	testing.expect_value(t, strings.trim_right(row_text(&b, 0), " "), "")
}
