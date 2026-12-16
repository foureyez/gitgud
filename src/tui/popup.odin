package tui

// buffer_clear blanks `area` (default cell) so an overlay drawn afterwards
// doesn't show what was underneath. Render popups last.
buffer_clear :: proc(b: ^Buffer, area: Rect) {
	buffer_fill(b, area, ' ', STYLE_DEFAULT)
}

// rect_centered returns a width x height rect centered in parent (clamped to it).
rect_centered :: proc(parent: Rect, width, height: u16) -> Rect {
	w, h := min(width, parent.width), min(height, parent.height)
	return Rect{parent.x + (parent.width - w) / 2, parent.y + (parent.height - h) / 2, w, h}
}
