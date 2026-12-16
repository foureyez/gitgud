package tui

import "../prof"

// Item_Kind says how a List row is drawn and whether it can be selected.
Item_Kind :: enum {
	Normal, // a selectable row
	Header, // a label (section title): drawn at the row-text column, never selectable
	Rule, // a horizontal line from the row-text column to the right edge, never selectable
}

// List_Item is a single row in a List widget.
List_Item :: struct {
	text:  string,
	style: Style,
	kind:  Item_Kind,
}

// List is the render-time configuration of a scrollable, selectable list.
// The persistent state lives in List_State, owned by the app.
List :: struct {
	items:            []List_Item,
	block:            Maybe(Block),
	highlight_style:  Style,  // style applied to the selected row
	highlight_symbol: string, // symbol prepended to the selected row (e.g. "▶ ")
}

// List_State holds the app's persistent list state across frames.
List_State :: struct {
	selected: int,
	offset:   int, // first visible row index
}

list_new :: proc(items: []List_Item) -> List {
	return List{items = items, highlight_style = style_reverse(STYLE_DEFAULT), highlight_symbol = "▶ "}
}

// list_render draws the list into `buf` inside `area`, updating
// state.offset so the selection stays visible.
list_render :: proc(l: List, buf: ^Buffer, area: Rect, state: ^List_State) {
	prof.scope(#procedure)
	if rect_is_empty(area) { return }

	list_area := area
	if b, ok := l.block.(Block); ok {
		block_render(b, buf, area)
		list_area = block_inner(b, area)
	}

	if rect_is_empty(list_area) || len(l.items) == 0 { return }

	symbol_width := min(u16(string_width(l.highlight_symbol)), list_area.width)

	viewport := int(list_area.height)
	state.selected = list_snap(l.items, state.selected)
	list_scroll_to_selected(len(l.items), state, viewport)
	// Keep section headers above the first selectable row in view.
	if state.selected == list_snap(l.items, 0) { state.offset = 0 }

	for i := state.offset; i < min(state.offset + viewport, len(l.items)); i += 1 {
		row := list_area.y + u16(i - state.offset)
		item := l.items[i]

		switch item.kind {
		case .Normal:
		case .Header: // aligned with the row text, i.e. after the highlight-symbol column
			buffer_set_string_truncated(buf, list_area.x + symbol_width, row, item.text, item.style, list_area.width - symbol_width)
			continue
		case .Rule:
			buffer_fill(buf, Rect{list_area.x + symbol_width, row, list_area.width - symbol_width, 1}, '─', item.style)
			continue
		}

		is_selected := i == state.selected
		item_style := item.style
		if is_selected {
			item_style = style_patch(item_style, l.highlight_style)
			// Flood the full row so the highlight extends to the right edge.
			buffer_fill(buf, Rect{list_area.x, row, list_area.width, 1}, ' ', item_style)
		}

		// Unselected rows get a blank prefix to stay aligned with the symbol.
		if is_selected {
			buffer_set_string(buf, list_area.x, row, l.highlight_symbol, item_style, symbol_width)
		} else {
			buffer_fill(buf, Rect{list_area.x, row, symbol_width, 1}, ' ', item_style)
		}

		buffer_set_string_truncated(
			buf,
			list_area.x + symbol_width,
			row,
			item.text,
			item_style,
			list_area.width - symbol_width,
		)
	}
}

// list_scroll_to_selected adjusts state.offset so state.selected is in view.
list_scroll_to_selected :: proc(items_len: int, state: ^List_State, viewport_height: int) {
	if items_len == 0 { return }
	state.selected = clamp(state.selected, 0, items_len - 1)

	if state.selected < state.offset {
		state.offset = state.selected
	} else if state.selected >= state.offset + viewport_height {
		state.offset = state.selected - viewport_height + 1
	}
}

// list_snap returns the selectable row nearest to `idx`, searching in
// direction `dir` (+1 down, -1 up) first and the other way second. Lists
// without headers return idx clamped into range.
list_snap :: proc(items: []List_Item, idx: int, dir := 1) -> int {
	n := len(items)
	if n == 0 { return 0 }
	i := clamp(idx, 0, n - 1)
	for step in ([2]int{dir, -dir}) {
		for j := i; j >= 0 && j < n; j += step {
			if items[j].kind == .Normal { return j }
		}
	}
	return i
}

// list_step moves the selection by `delta` rows (saturating) and lands on a
// selectable row, skipping headers and rules.
list_step :: proc(items: []List_Item, state: ^List_State, delta: int) {
	n := len(items)
	if n == 0 { return }
	d := clamp(delta, -n, n)
	state.selected = list_snap(items, clamp(state.selected + d, 0, n - 1), 1 if delta >= 0 else -1)
}
