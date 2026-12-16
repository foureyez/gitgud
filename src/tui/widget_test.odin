package tui

import "core:fmt"
import "core:testing"

@(test)
test_style :: proc(t: ^testing.T) {
	testing.expect_value(t, color_ansi_fg(.Default), 39)
	testing.expect_value(t, color_ansi_fg(.Black), 30)
	testing.expect_value(t, color_ansi_fg(.White), 37)
	testing.expect_value(t, color_ansi_fg(.Bright_Black), 90)
	testing.expect_value(t, color_ansi_fg(.Bright_White), 97)
	testing.expect_value(t, color_ansi_bg(.Default), 49)
	testing.expect_value(t, color_ansi_bg(.Red), 41)
	testing.expect_value(t, color_ansi_bg(.Bright_Black), 100)

	base := Style{fg = .Red, bg = .Blue, mods = {.Bold}}
	patched := style_patch(base, Style{fg = .Green, mods = {.Italic}})
	testing.expect_value(t, patched, Style{fg = .Green, bg = .Blue, mods = {.Bold, .Italic}})
	testing.expect_value(t, style_bold(style_fg(STYLE_DEFAULT, .Cyan)), Style{fg = .Cyan, mods = {.Bold}})
}

@(test)
test_block :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	area := Rect{0, 0, 20, 10}
	testing.expect_value(t, block_inner(Block{border_style = .Plain, padding = {1, 2, 1, 2}}, area), Rect{3, 2, 14, 6})
	testing.expect_value(t, block_inner(Block{}, area), area)
	testing.expect_value(t, block_inner(Block{border_style = .Plain}, Rect{0, 0, 2, 2}), RECT_ZERO)

	b := buffer_new(Rect{0, 0, 12, 3})
	defer buffer_free(&b)
	block_render(Block{title = "Hello", subtitle = "x", border_style = .Plain}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "┌ Hello ───┐")
	testing.expect_value(t, row_text(&b, 1), "│          │")
	testing.expect_value(t, row_text(&b, 2), "└─────── x ┘")

	// Long titles are clipped inside the border.
	buffer_reset(&b)
	block_render(Block{title = "Hello World!", border_style = .Rounded}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "╭ Hello Wo ╮")

	// Focus recolours the border.
	block_render(Block{border_style = .Plain, focused = true}, &b, b.area)
	testing.expect_value(t, b.content[0].style.fg, Color.Cyan)
}

@(test)
test_list :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	items: [10]List_Item
	for &item, i in items {
		item.text = fmt.tprintf("item%d", i)
	}
	l := list_new(items[:])
	l.selected = 5

	b := buffer_new(Rect{0, 0, 10, 3})
	defer buffer_free(&b)
	list_render(&l, &b, b.area)

	// The viewport scrolls so the selection is visible; rows stay aligned.
	testing.expect_value(t, l.offset, 3)
	testing.expect_value(t, row_text(&b, 0), "  item3   ")
	testing.expect_value(t, row_text(&b, 2), "▶ item5   ")
	testing.expect(t, .Reverse in b.content[2 * 10 + 9].style.mods) // highlight fills the row

	// Scrolling back up.
	l.selected = 0
	list_render(&l, &b, b.area)
	testing.expect_value(t, l.offset, 0)

	// Movement is bounded.
	list_move_up(&l)
	testing.expect_value(t, l.selected, 0)
	l.selected = 9
	list_move_down(&l)
	testing.expect_value(t, l.selected, 9)
}

@(test)
test_tabs :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	tabs := tabs_new({"A", "B", "C"})
	b := buffer_new(Rect{0, 0, 14, 1})
	defer buffer_free(&b)
	tabs_render(tabs, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), " A │ B │ C    ")
	testing.expect_value(t, b.content[1].style, tabs.selected_style)
	testing.expect_value(t, b.content[5].style, tabs.style)

	// Clipped at the area edge.
	small := buffer_new(Rect{0, 0, 5, 1})
	defer buffer_free(&small)
	tabs_render(tabs, &small, small.area)
	testing.expect_value(t, row_text(&small, 0), " A │ ")

	tabs_prev(&tabs)
	testing.expect_value(t, tabs.selected, 2)
	tabs_next(&tabs)
	testing.expect_value(t, tabs.selected, 0)
}

@(test)
test_paragraph :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	spans := []Span{{"one\ntwo", STYLE_DEFAULT}, {"!\nthree\n", STYLE_DEFAULT}}
	testing.expect_value(t, paragraph_line_count(spans), 3)
	testing.expect_value(t, paragraph_line_count({{"a", {}}, {"b", {}}}), 1)
	testing.expect_value(t, paragraph_line_count({}), 0)

	b := buffer_new(Rect{0, 0, 6, 2})
	defer buffer_free(&b)

	// Scrolled by one row; spans on the same line are joined.
	paragraph_render(Paragraph{spans = spans, scroll = 1}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "two!  ")
	testing.expect_value(t, row_text(&b, 1), "three ")

	buffer_reset(&b)
	paragraph_render(Paragraph{spans = {{"ab", {}}}, alignment = .Right}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "    ab")
	buffer_reset(&b)
	paragraph_render(Paragraph{spans = {{"ab", {}}}, alignment = .Center}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "  ab  ")

	// Inside a block, text is clipped to the inner area.
	big := buffer_new(Rect{0, 0, 6, 3})
	defer buffer_free(&big)
	paragraph_render(Paragraph{spans = {{"abcdef", {}}}, block = Block{border_style = .Plain}}, &big, big.area)
	testing.expect_value(t, row_text(&big, 1), "│abcd│")
}

@(test)
test_scrollbar :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	sb := scrollbar_default()

	b := buffer_new(Rect{0, 0, 1, 12}) // track of 10 cells
	defer buffer_free(&b)

	// Hidden when everything fits.
	scrollbar_render(sb, Scrollbar_State{content_length = 5, viewport_size = 10}, &b, b.area)
	testing.expect_value(t, b.content[0].char, ' ')

	// Thumb at the top / bottom for the first / last scroll position.
	scrollbar_render(sb, Scrollbar_State{content_length = 100, viewport_size = 10, position = 0}, &b, b.area)
	testing.expect_value(t, b.content[0].char, sb.begin_symbol)
	testing.expect_value(t, b.content[1].char, sb.thumb_symbol)
	testing.expect_value(t, b.content[10].char, sb.track_symbol)
	testing.expect_value(t, b.content[11].char, sb.end_symbol)

	scrollbar_render(sb, Scrollbar_State{content_length = 100, viewport_size = 10, position = 90}, &b, b.area)
	testing.expect_value(t, b.content[10].char, sb.thumb_symbol)
	testing.expect_value(t, b.content[1].char, sb.track_symbol)

	// Horizontal.
	h := buffer_new(Rect{0, 0, 6, 2})
	defer buffer_free(&h)
	hs := scrollbar_horizontal()
	scrollbar_render(hs, Scrollbar_State{content_length = 8, viewport_size = 4, position = 4}, &h, h.area)
	testing.expect_value(t, row_text(&h, 1), "◄──██►")
}
