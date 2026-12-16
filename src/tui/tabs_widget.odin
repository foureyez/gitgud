package tui

import "../prof"

// Tabs renders a horizontal tab bar.
Tabs :: struct {
	titles:         []string,
	selected:       int,
	block:          Maybe(Block),
	style:          Style, // style for unselected tabs
	selected_style: Style, // style for the active tab
	divider:        rune,  // character between tabs; default '│'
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
tabs_render :: proc(t: Tabs, buf: ^Buffer, area: Rect) {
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
		ts := t.selected_style if i == t.selected else t.style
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
tabs_next :: proc(t: ^Tabs) {
	if len(t.titles) == 0 { return }
	t.selected = (t.selected + 1) % len(t.titles)
}

// tabs_prev wraps the selection to the previous tab.
tabs_prev :: proc(t: ^Tabs) {
	if len(t.titles) == 0 { return }
	t.selected = (t.selected - 1 + len(t.titles)) % len(t.titles)
}
