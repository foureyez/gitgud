package tui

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
	return Tabs{
		titles         = titles,
		style          = STYLE_DEFAULT,
		selected_style = style_bold(style_fg(STYLE_DEFAULT, .Yellow)),
		divider        = '│',
	}
}

// tabs_render draws the tab bar into buf within area.
tabs_render :: proc(t: Tabs, buf: ^Buffer, area: Rect) {
	if rect_is_empty(area) { return }

	tabs_area := area
	if b, ok := t.block.(Block); ok {
		block_render(b, buf, area)
		tabs_area = block_inner(b, area)
	}
	if rect_is_empty(tabs_area) { return }

	x := tabs_area.x
	y := tabs_area.y

	// In Odin, `for value, index in slice` → title is the string, i is the int index.
	for title, i in t.titles {
		if x >= tabs_area.x + tabs_area.width { break }

		is_sel := i == t.selected
		ts     := t.selected_style if is_sel else t.style

		// Leading space.
		if x < tabs_area.x + tabs_area.width {
			buffer_set(buf, x, y, ' ', ts)
			x += 1
		}

		// Tab title.
		for ch in title {
			if x >= tabs_area.x + tabs_area.width { break }
			buffer_set(buf, x, y, ch, ts)
			x += 1
		}

		// Trailing space.
		if x < tabs_area.x + tabs_area.width {
			buffer_set(buf, x, y, ' ', ts)
			x += 1
		}

		// Divider between tabs (not after the last one).
		if i < len(t.titles) - 1 && x < tabs_area.x + tabs_area.width {
			buffer_set(buf, x, y, t.divider, t.style)
			x += 1
		}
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
