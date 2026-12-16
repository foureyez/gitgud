package tui

import "../prof"

// Tabs is the render-time configuration of a horizontal tab bar.
Tabs :: struct {
	titles:         []string,
	block:          Maybe(Block),
	style:          Style, // style for unselected tabs
	selected_style: Style, // style for the active tab
	divider:        rune,  // character between tabs; default '│'
}

// Tabs_State holds the app's persistent tab selection.
Tabs_State :: struct {
	selected: int,
}

tabs_new :: proc(titles: []string) -> Tabs {
	return Tabs {
		titles = titles,
		style = STYLE_DEFAULT,
		selected_style = style_bold(style_fg(STYLE_DEFAULT, .Yellow)),
		divider = '│',
	}
}

// tabs_render draws the tab bar into buf within area.
tabs_render :: proc(t: Tabs, buf: ^Buffer, area: Rect, state: ^Tabs_State) {
	prof.scope(#procedure)
	if rect_is_empty(area) { return }

	tabs_area := area
	if b, ok := t.block.(Block); ok {
		block_render(b, buf, area)
		tabs_area = block_inner(b, area)
	}
	if rect_is_empty(tabs_area) { return }

	x := tabs_area.x
	y := tabs_area.y
	right := rect_right(tabs_area)

	// Renders: ‹space›‹title›‹space›‹divider› … with no divider after the last tab.
	for title, i in t.titles {
		ts := t.selected_style if i == state.selected else t.style
		x = buffer_set_string(buf, x, y, " ", ts, right - x)
		x = buffer_set_string(buf, x, y, title, ts, right - x)
		x = buffer_set_string(buf, x, y, " ", ts, right - x)
		if i < len(t.titles) - 1 && x < right {
			x += buffer_set(buf, x, y, t.divider, t.style)
		}
		if x >= right { break }
	}
}

// tabs_next wraps the selection to the next tab.
tabs_next :: proc(state: ^Tabs_State, count: int) {
	if count == 0 { return }
	state.selected = (state.selected + 1) % count
}

// tabs_prev wraps the selection to the previous tab.
tabs_prev :: proc(state: ^Tabs_State, count: int) {
	if count == 0 { return }
	state.selected = (state.selected - 1 + count) % count
}

// tabs_hit returns the index of the tab drawn under column x on row y of
// area (matching the layout of tabs_render), for mouse hit-testing.
tabs_hit :: proc(t: Tabs, area: Rect, x, y: u16) -> (index: int, ok: bool) {
	tabs_area := area
	if b, has := t.block.(Block); has { tabs_area = block_inner(b, area) }
	if !rect_contains(tabs_area, x, y) { return }
	cx := int(tabs_area.x)
	for title, i in t.titles {
		w := string_width(title) + 2
		if int(x) < cx + w { return i, true }
		cx += w + int(rune_width(t.divider))
	}
	return
}
