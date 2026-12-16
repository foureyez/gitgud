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
	ls := List_State{selected = 5}

	b := buffer_new(Rect{0, 0, 10, 3})
	defer buffer_free(&b)
	list_render(l, &b, b.area, &ls)

	// The viewport scrolls so the selection is visible; rows stay aligned.
	testing.expect_value(t, ls.offset, 3)
	testing.expect_value(t, row_text(&b, 0), "  item3   ")
	testing.expect_value(t, row_text(&b, 2), "▶ item5   ")
	testing.expect(t, .Reverse in b.content[2 * 10 + 9].style.mods) // highlight fills the row

	// Scrolling back up.
	ls.selected = 0
	list_render(l, &b, b.area, &ls)
	testing.expect_value(t, ls.offset, 0)

	// Movement is bounded.
	list_step(l.items, &ls, -1)
	testing.expect_value(t, ls.selected, 0)
	ls.selected = 9
	list_step(l.items, &ls, 1)
	testing.expect_value(t, ls.selected, 9)
}

@(test)
test_tabs :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	tabs := tabs_new({"A", "B", "C"})
	b := buffer_new(Rect{0, 0, 14, 1})
	defer buffer_free(&b)
	ts := Tabs_State{}
	tabs_render(tabs, &b, b.area, &ts)
	testing.expect_value(t, row_text(&b, 0), " A │ B │ C    ")
	testing.expect_value(t, b.content[1].style, tabs.selected_style)
	testing.expect_value(t, b.content[5].style, tabs.style)

	// Clipped at the area edge.
	small := buffer_new(Rect{0, 0, 5, 1})
	defer buffer_free(&small)
	tabs_render(tabs, &small, small.area, &ts)
	testing.expect_value(t, row_text(&small, 0), " A │ ")

	tabs_prev(&ts, 3)
	testing.expect_value(t, ts.selected, 2)
	tabs_next(&ts, 3)
	testing.expect_value(t, ts.selected, 0)
}

@(test)
test_paragraph :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	spans := []Span{{"one\ntwo", STYLE_DEFAULT}, {"!\nthree\n", STYLE_DEFAULT}}
	pl := paragraph_index(spans)
	defer paragraph_lines_free(&pl)
	testing.expect_value(t, len(pl.lines), 3)
	one := paragraph_index({{"a", {}}, {"b", {}}})
	defer paragraph_lines_free(&one)
	testing.expect_value(t, len(one.lines), 1)
	none := paragraph_index({})
	defer paragraph_lines_free(&none)
	testing.expect_value(t, len(none.lines), 0)
	blank := paragraph_index({{"a\n\nb", {}}})
	defer paragraph_lines_free(&blank)
	testing.expect_value(t, len(blank.lines), 3)
	testing.expect_value(t, len(blank.lines[1]), 0)

	b := buffer_new(Rect{0, 0, 6, 2})
	defer buffer_free(&b)

	// Scrolled by one row; spans on the same line are joined.
	paragraph_render(Paragraph{lines = pl.lines, scroll = 1}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "two!  ")
	testing.expect_value(t, row_text(&b, 1), "three ")

	ab := paragraph_index({{"ab", {}}})
	defer paragraph_lines_free(&ab)
	buffer_reset(&b)
	paragraph_render(Paragraph{lines = ab.lines, alignment = .Right}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "    ab")
	buffer_reset(&b)
	paragraph_render(Paragraph{lines = ab.lines, alignment = .Center}, &b, b.area)
	testing.expect_value(t, row_text(&b, 0), "  ab  ")

	// Inside a block, text is clipped to the inner area.
	abcdef := paragraph_index({{"abcdef", {}}})
	defer paragraph_lines_free(&abcdef)
	big := buffer_new(Rect{0, 0, 6, 3})
	defer buffer_free(&big)
	paragraph_render(Paragraph{lines = abcdef.lines, block = Block{border_style = .Plain}}, &big, big.area)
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

@(test)
test_paragraph_wrap :: proc(t: ^testing.T) {
	pl := paragraph_index({{"abcdefg\nhi", {}}}, 3)
	defer paragraph_lines_free(&pl)
	testing.expect_value(t, len(pl.lines), 4) // abc / def / g / hi
	testing.expect_value(t, pl.lines[1][0].text, "def")
	testing.expect_value(t, pl.lines[2][0].text, "g")

	// A double-width rune never straddles the wrap column.
	wide := paragraph_index({{"a世b", {}}}, 2)
	defer paragraph_lines_free(&wide)
	testing.expect_value(t, len(wide.lines), 3)
}

@(test)
test_paragraph_simple :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	p := paragraph_simple({"x", "y"})
	testing.expect_value(t, len(p.lines), 2)
	testing.expect_value(t, p.lines[1][0].text, "y")
}

@(test)
test_tabs_hit :: proc(t: ^testing.T) {
	tabs := tabs_new({"A", "B", "C"}) // " A │ B │ C "
	area := Rect{0, 0, 14, 1}
	i, ok := tabs_hit(tabs, area, 1, 0)
	testing.expect(t, ok && i == 0)
	i, ok = tabs_hit(tabs, area, 5, 0)
	testing.expect(t, ok && i == 1)
	i, ok = tabs_hit(tabs, area, 9, 0)
	testing.expect(t, ok && i == 2)
	_, ok = tabs_hit(tabs, area, 13, 0)
	testing.expect(t, !ok)
	_, ok = tabs_hit(tabs, area, 1, 1)
	testing.expect(t, !ok)
}

@(test)
test_block_focused_border :: proc(t: ^testing.T) {
	b := buffer_new(Rect{0, 0, 6, 3})
	defer buffer_free(&b)
	block_render(Block{border_style = .Plain, focused = true, focused_border = .Thick}, &b, b.area)
	testing.expect_value(t, b.content[0].char, '┏')
	testing.expect_value(t, b.content[1].char, '━')
	testing.expect_value(t, b.content[6].char, '┃')
	// Unfocused keeps the declared style.
	buffer_reset(&b)
	block_render(Block{border_style = .Plain, focused = false, focused_border = .Thick}, &b, b.area)
	testing.expect_value(t, b.content[0].char, '┌')
}

@(test)
test_list_headers :: proc(t: ^testing.T) {
	items := []List_Item {
		{"Local", {}, .Header},
		{"", {}, .Rule},
		{"a", {}, .Normal},
		{"b", {}, .Normal},
		{"Remote", {}, .Header},
		{"", {}, .Rule},
		{"c", {}, .Normal},
	}
	testing.expect_value(t, list_snap(items, 0), 2)
	testing.expect_value(t, list_snap(items, 4), 6)
	testing.expect_value(t, list_snap(items, 4, -1), 3)

	ls := List_State{selected = 2}
	list_step(items, &ls, 1)
	testing.expect_value(t, ls.selected, 3)
	list_step(items, &ls, 1) // crosses the Remote header
	testing.expect_value(t, ls.selected, 6)
	list_step(items, &ls, 1) // already last
	testing.expect_value(t, ls.selected, 6)
	list_step(items, &ls, -1) // back over the header
	testing.expect_value(t, ls.selected, 3)
	list_step(items, &ls, -100)
	testing.expect_value(t, ls.selected, 2)
	list_step(items, &ls, max(int))
	testing.expect_value(t, ls.selected, 6)

	// Rendering: labels and rules are drawn, the highlight sits on a real row.
	l := list_new(items)
	b := buffer_new(Rect{0, 0, 10, 7})
	defer buffer_free(&b)
	ls = List_State{selected = 0} // snaps off the header
	list_render(l, &b, b.area, &ls)
	testing.expect_value(t, ls.selected, 2)
	// Headings and rules start where the row text starts (after the "▶ " column).
	testing.expect_value(t, row_text(&b, 0), "  Local   ")
	testing.expect_value(t, row_text(&b, 1), "  ────────")
	testing.expect_value(t, row_text(&b, 2), "▶ a       ")
	testing.expect_value(t, row_text(&b, 3), "  b       ")
	testing.expect_value(t, row_text(&b, 4), "  Remote  ")
}
