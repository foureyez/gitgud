package tui

import "core:testing"

@(test)
test_buffer_set_bounds :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	b := buffer_new(Rect{2, 1, 4, 2})
	defer buffer_free(&b)

	// Writes outside the area are ignored (no crash, no wrap-around).
	buffer_set(&b, 0, 1, 'x', STYLE_DEFAULT)
	buffer_set(&b, 6, 1, 'x', STYLE_DEFAULT)
	buffer_set(&b, 2, 3, 'x', STYLE_DEFAULT)
	buffer_set_string(&b, 0, 1, "abcdefgh", STYLE_DEFAULT)
	testing.expect_value(t, row_text(&b, 1), "cdef")

	// max_width and the right edge both clip.
	buffer_reset(&b)
	testing.expect_value(t, buffer_set_string(&b, 2, 2, "abcdef", STYLE_DEFAULT, 2), 4)
	testing.expect_value(t, row_text(&b, 2), "ab  ")
	testing.expect_value(t, buffer_set_string(&b, 4, 2, "xyz", STYLE_DEFAULT), 6)
	testing.expect_value(t, row_text(&b, 2), "abxy")
}

@(test)
test_buffer_fill_and_resize :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	b := buffer_new(Rect{0, 0, 4, 2})
	defer buffer_free(&b)

	// Fill is clipped to the buffer.
	buffer_fill(&b, Rect{2, 1, 10, 10}, '#', STYLE_DEFAULT)
	testing.expect_value(t, row_text(&b, 0), "    ")
	testing.expect_value(t, row_text(&b, 1), "  ##")

	buffer_resize(&b, Rect{0, 0, 3, 3})
	testing.expect_value(t, len(b.content), 9)
	testing.expect_value(t, row_text(&b, 1), "   ")
}

@(test)
test_buffer_wide_runes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	b := buffer_new(Rect{0, 0, 4, 1})
	defer buffer_free(&b)

	testing.expect_value(t, string_width("中a"), 3)
	testing.expect_value(t, string_width("😀"), 2)

	x := buffer_set_string(&b, 0, 0, "中a", STYLE_DEFAULT)
	testing.expect_value(t, x, 3)
	testing.expect_value(t, b.content[0].char, '中')
	testing.expect_value(t, b.content[1].char, WIDE_CONTINUATION)
	testing.expect_value(t, row_text(&b, 0), "中a ")

	// Overwriting either half of a wide rune blanks the other half.
	buffer_set(&b, 1, 0, 'z', STYLE_DEFAULT)
	testing.expect_value(t, row_text(&b, 0), " za ")
	buffer_set_string(&b, 0, 0, "中", STYLE_DEFAULT)
	buffer_set(&b, 0, 0, 'y', STYLE_DEFAULT)
	testing.expect_value(t, row_text(&b, 0), "y a ")

	// A wide rune never splits across the right edge.
	buffer_reset(&b)
	testing.expect_value(t, buffer_set_string(&b, 2, 0, "ab中", STYLE_DEFAULT), 4)
	testing.expect_value(t, buffer_set(&b, 3, 0, '中', STYLE_DEFAULT), 1)
	testing.expect_value(t, b.content[3].char, ' ')
	buffer_reset(&b)
	testing.expect_value(t, buffer_set_string(&b, 0, 0, "a中中", STYLE_DEFAULT), 3)
	testing.expect_value(t, row_text(&b, 0), "a中 ")
}

@(test)
test_buffer_tabs_and_truncation :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	b := buffer_new(Rect{0, 0, 8, 1})
	defer buffer_free(&b)

	// Tabs expand to spaces instead of being dropped as control characters.
	testing.expect_value(t, string_width("\tx"), TAB_WIDTH + 1)
	buffer_fill(&b, b.area, '.', STYLE_DEFAULT)
	testing.expect_value(t, buffer_set_string(&b, 0, 0, "\tx", STYLE_DEFAULT), TAB_WIDTH + 1)
	testing.expect_value(t, row_text(&b, 0), "    x...")

	// Truncation by display width.
	buffer_reset(&b)
	buffer_set_string_truncated(&b, 0, 0, "abcdefghij", STYLE_DEFAULT, 5)
	testing.expect_value(t, row_text(&b, 0), "abcd…   ")
	buffer_reset(&b)
	buffer_set_string_truncated(&b, 0, 0, "abc", STYLE_DEFAULT, 3)
	testing.expect_value(t, row_text(&b, 0), "abc     ")
	buffer_reset(&b)
	buffer_set_string_truncated(&b, 0, 0, "中文字", STYLE_DEFAULT, 4)
	testing.expect_value(t, row_text(&b, 0), "中…     ")
}
