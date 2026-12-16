package tui

import "../prof"

// List_Item is a single row in a List widget.
List_Item :: struct {
	text:  string,
	style: Style,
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
	list_scroll_to_selected(len(l.items), state, viewport)

	for i := state.offset; i < min(state.offset + viewport, len(l.items)); i += 1 {
		row := list_area.y + u16(i - state.offset)
		item := l.items[i]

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

// list_move_up decrements the selection by 1.
list_move_up :: proc(state: ^List_State) {
	if state.selected > 0 { state.selected -= 1 }
}

// list_move_down increments the selection by 1.
list_move_down :: proc(state: ^List_State, items_len: int) {
	if state.selected < items_len - 1 { state.selected += 1 }
}
