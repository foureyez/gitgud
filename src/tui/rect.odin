package tui

Rect :: struct {
	x, y:          u16,
	width, height: u16,
}

RECT_ZERO :: Rect{}

rect_right :: #force_inline proc(r: Rect) -> u16 {
	return r.x + r.width
}

rect_bottom :: #force_inline proc(r: Rect) -> u16 {
	return r.y + r.height
}

rect_area :: #force_inline proc(r: Rect) -> u32 {
	return u32(r.width) * u32(r.height)
}

rect_is_empty :: #force_inline proc(r: Rect) -> bool {
	return r.width == 0 || r.height == 0
}

rect_contains :: proc(r: Rect, x, y: u16) -> bool {
	return x >= r.x && x < rect_right(r) && y >= r.y && y < rect_bottom(r)
}

// rect_inner shrinks a rect by `h` columns on each horizontal side and `v` rows
// on each vertical side. Returns RECT_ZERO if the margins exceed the area.
rect_inner :: proc(r: Rect, h, v: u16) -> Rect {
	if r.width <= h * 2 || r.height <= v * 2 {
		return RECT_ZERO
	}
	return Rect{
		x      = r.x + h,
		y      = r.y + v,
		width  = r.width  - h * 2,
		height = r.height - v * 2,
	}
}

// rect_clamp keeps `r` fully inside `bounds`, adjusting position and clamping size.
rect_clamp :: proc(r, bounds: Rect) -> Rect {
	x := clamp(r.x, bounds.x, bounds.x + bounds.width)
	y := clamp(r.y, bounds.y, bounds.y + bounds.height)
	w := min(r.width,  bounds.width  - (x - bounds.x))
	h := min(r.height, bounds.height - (y - bounds.y))
	return Rect{x, y, w, h}
}
