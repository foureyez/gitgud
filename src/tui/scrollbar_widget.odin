package tui

import "../prof"

Scrollbar_Orientation :: enum {
	Vertical_Right,
	Vertical_Left,
	Horizontal_Bottom,
	Horizontal_Top,
}

Scrollbar :: struct {
	orientation:  Scrollbar_Orientation,
	thumb_style:  Style,
	track_style:  Style,
	begin_symbol: rune, // ▲ / ◄
	end_symbol:   rune, // ▼ / ►
	thumb_symbol: rune, // █
	track_symbol: rune, // │ / ─
}

Scrollbar_State :: struct {
	content_length: int, // total number of rows/columns
	viewport_size:  int, // visible rows/columns
	position:       int, // current scroll position
}

scrollbar_default :: proc() -> Scrollbar {
	return Scrollbar {
		orientation = .Vertical_Right,
		thumb_style = style_fg(STYLE_DEFAULT, .Cyan),
		track_style = style_fg(STYLE_DEFAULT, .Bright_Black),
		begin_symbol = '▲',
		end_symbol = '▼',
		thumb_symbol = '█',
		track_symbol = '│',
	}
}

scrollbar_horizontal :: proc() -> Scrollbar {
	return Scrollbar {
		orientation = .Horizontal_Bottom,
		thumb_style = style_fg(STYLE_DEFAULT, .Cyan),
		track_style = style_fg(STYLE_DEFAULT, .Bright_Black),
		begin_symbol = '◄',
		end_symbol = '►',
		thumb_symbol = '█',
		track_symbol = '─',
	}
}

// scrollbar_render draws the scrollbar into buf within area.
// No scrollbar is drawn if all content fits in the viewport.
scrollbar_render :: proc(sb: Scrollbar, state: Scrollbar_State, buf: ^Buffer, area: Rect) {
	prof.scope(#procedure)
	if rect_is_empty(area) { return }
	if state.content_length <= state.viewport_size { return }

	is_vert := sb.orientation == .Vertical_Right || sb.orientation == .Vertical_Left

	track_len: int
	if is_vert {
		track_len = int(area.height) - 2
	} else {
		track_len = int(area.width) - 2
	}
	if track_len <= 0 { return }

	// The thumb travels over track_len - thumb_size cells as position goes 0 → max_scroll.
	thumb_size := clamp(track_len * state.viewport_size / state.content_length, 1, track_len)
	max_scroll := state.content_length - state.viewport_size
	thumb_pos := (track_len - thumb_size) * clamp(state.position, 0, max_scroll) / max_scroll

	if is_vert {
		x := area.x
		if sb.orientation == .Vertical_Right { x = area.x + area.width - 1 }

		buffer_set(buf, x, area.y, sb.begin_symbol, sb.track_style)
		buffer_set(buf, x, area.y + area.height - 1, sb.end_symbol, sb.track_style)

		for i in 0 ..< track_len {
			y := area.y + 1 + u16(i)
			if i >= thumb_pos && i < thumb_pos + thumb_size {
				buffer_set(buf, x, y, sb.thumb_symbol, sb.thumb_style)
			} else {
				buffer_set(buf, x, y, sb.track_symbol, sb.track_style)
			}
		}
	} else {
		y := area.y
		if sb.orientation == .Horizontal_Bottom { y = area.y + area.height - 1 }

		buffer_set(buf, area.x, y, sb.begin_symbol, sb.track_style)
		buffer_set(buf, area.x + area.width - 1, y, sb.end_symbol, sb.track_style)

		for i in 0 ..< track_len {
			x := area.x + 1 + u16(i)
			if i >= thumb_pos && i < thumb_pos + thumb_size {
				buffer_set(buf, x, y, sb.thumb_symbol, sb.thumb_style)
			} else {
				buffer_set(buf, x, y, sb.track_symbol, sb.track_style)
			}
		}
	}
}
