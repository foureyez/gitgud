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
