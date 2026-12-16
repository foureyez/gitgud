package tui

import "core:testing"

@(private = "file")
typed :: proc(e: ^Text_Edit, s: string) {
	for r in s { testing.expect(nil, text_edit_key(e, Key_Event{key = .Char, char = r})) }
}

@(test)
test_text_edit_basic :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	e: Text_Edit
	defer text_edit_destroy(&e)
	typed(&e, "hello")
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "hello")
	text_edit_key(&e, Key_Event{key = .Left})
	text_edit_key(&e, Key_Event{key = .Left})
	typed(&e, "XY")
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "helXYlo")
	text_edit_key(&e, Key_Event{key = .Backspace})
	text_edit_key(&e, Key_Event{key = .Delete})
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "helXo")

	// Home / End and the Ctrl line shortcuts.
	text_edit_key(&e, Key_Event{key = .Home})
	testing.expect_value(t, e.cursor, 0)
	text_edit_key(&e, Key_Event{key = .End})
	testing.expect_value(t, e.cursor, 5)
	text_edit_key(&e, Key_Event{key = .Char, char = 'u', mods = {.Ctrl}})
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "")

	// Unicode is edited by rune, not byte.
	typed(&e, "añb")
	text_edit_key(&e, Key_Event{key = .Left})
	text_edit_key(&e, Key_Event{key = .Backspace})
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "ab")
}

@(test)
test_text_edit_single_line_rejects_newlines :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	e: Text_Edit
	defer text_edit_destroy(&e)
	text_edit_insert_string(&e, "a\nb")
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "a b") // pasted newline -> space
	testing.expect(t, !text_edit_key(&e, Key_Event{key = .Enter, mods = {.Alt}}))
	testing.expect(t, !text_edit_key(&e, Key_Event{key = .Enter})) // submit belongs to the caller
	testing.expect(t, !text_edit_key(&e, Key_Event{key = .Tab}))
}

@(test)
test_text_edit_multiline :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	e := Text_Edit{multiline = true, width = 10}
	defer text_edit_destroy(&e)
	typed(&e, "one")
	text_edit_key(&e, Key_Event{key = .Enter, mods = {.Alt}})
	typed(&e, "twelve")
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "one\ntwelve")
	testing.expect(t, !text_edit_key(&e, Key_Event{key = .Enter})) // plain Enter still submits

	// Up keeps the column; Ctrl+A / Ctrl+E work on the logical line.
	text_edit_key(&e, Key_Event{key = .Up})
	testing.expect_value(t, e.cursor, 3) // end of "one" (column 6 clamped)
	text_edit_key(&e, Key_Event{key = .Down})
	testing.expect_value(t, e.cursor, 4 + 3) // column 3 of "twelve"
	text_edit_key(&e, Key_Event{key = .Char, char = 'a', mods = {.Ctrl}})
	testing.expect_value(t, e.cursor, 4)
	text_edit_key(&e, Key_Event{key = .Char, char = 'k', mods = {.Ctrl}})
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "one\n")
	text_edit_key(&e, Key_Event{key = .Backspace}) // joins the lines
	testing.expect_value(t, text_edit_string(&e, context.temp_allocator), "one")
}

@(test)
test_text_edit_wrap_and_render :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	e := Text_Edit{multiline = true}
	defer text_edit_destroy(&e)
	text_edit_insert_string(&e, "abcdefgh") // 8 runes in a width-4 area: 2 full lines + empty cursor line
	testing.expect_value(t, text_edit_lines(&e, 4), 3)
	testing.expect_value(t, text_edit_lines(&e, 10), 1)

	b := buffer_new(Rect{0, 0, 4, 3})
	defer buffer_free(&b)
	text_edit_render(&e, &b, b.area, STYLE_DEFAULT, true)
	testing.expect_value(t, row_text(&b, 0), "abcd")
	testing.expect_value(t, row_text(&b, 1), "efgh")
	// The cursor sits on the empty third line, drawn reversed.
	testing.expect(t, .Reverse in buffer_style(&b, b.content[8]).mods)

	// A narrow viewport scrolls to keep the cursor line visible.
	small := buffer_new(Rect{0, 0, 4, 1})
	defer buffer_free(&small)
	text_edit_render(&e, &small, small.area, STYLE_DEFAULT, true)
	testing.expect_value(t, e.scroll, 2)

	// Wide runes wrap by columns, never splitting a rune.
	w := Text_Edit{multiline = true}
	defer text_edit_destroy(&w)
	text_edit_insert_string(&w, "a世b")
	testing.expect_value(t, text_edit_lines(&w, 2), 3) // a / 世 / b
}
