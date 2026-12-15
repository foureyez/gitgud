package tui

// Cell is one character position in the terminal grid: a rune plus its visual style.
Cell :: struct {
	char:  rune,
	style: Style,
}

CELL_DEFAULT :: Cell{char = ' ', style = STYLE_DEFAULT}

// Buffer is an offscreen grid of Cells that widgets render into.
// The Terminal owns two Buffers (current/previous) for double-buffering.
Buffer :: struct {
	area:    Rect,
	content: []Cell,
}

// Cell_Update records a changed cell position and its new value, used by buffer_diff.
Cell_Update :: struct {
	x, y: u16,
	cell: Cell,
}

buffer_new :: proc(area: Rect, allocator := context.allocator) -> Buffer {
	n := int(area.width) * int(area.height)
	content := make([]Cell, n, allocator)
	for &c in content {
		c = CELL_DEFAULT
	}
	return Buffer{area = area, content = content}
}

buffer_free :: proc(b: ^Buffer, allocator := context.allocator) {
	delete(b.content, allocator)
	b.content = nil
}

buffer_reset :: proc(b: ^Buffer) {
	for &c in b.content {
		c = CELL_DEFAULT
	}
}

// buffer_resize reallocates the backing slice when dimensions change and resets content.
buffer_resize :: proc(b: ^Buffer, new_area: Rect, allocator := context.allocator) {
	n := int(new_area.width) * int(new_area.height)
	if n != len(b.content) {
		delete(b.content, allocator)
		b.content = make([]Cell, n, allocator)
	}
	b.area = new_area
	buffer_reset(b)
}

@(private)
buf_idx :: #force_inline proc(b: ^Buffer, x, y: u16) -> int {
	return int(y - b.area.y) * int(b.area.width) + int(x - b.area.x)
}

buffer_get :: #force_inline proc(b: ^Buffer, x, y: u16) -> ^Cell {
	return &b.content[buf_idx(b, x, y)]
}

buffer_set :: proc(b: ^Buffer, x, y: u16, ch: rune, style: Style) {
	if x < b.area.x || x >= b.area.x + b.area.width  { return }
	if y < b.area.y || y >= b.area.y + b.area.height { return }
	c := buffer_get(b, x, y)
	c.char  = ch
	c.style = style
}

// buffer_set_string writes a string left to right starting at (x, y),
// clipping at the right edge of the buffer. Returns the x after the last write.
buffer_set_string :: proc(b: ^Buffer, x, y: u16, s: string, style: Style) -> u16 {
	cx   := x
	maxX := b.area.x + b.area.width
	if y < b.area.y || y >= b.area.y + b.area.height { return cx }
	for ch in s {
		if cx >= maxX { break }
		c := buffer_get(b, cx, y)
		c.char  = ch
		c.style = style
		cx += 1
	}
	return cx
}

// buffer_set_string_truncated writes a string capped to max_width columns,
// replacing the last visible column with '…' if the string is longer.
buffer_set_string_truncated :: proc(b: ^Buffer, x, y: u16, s: string, style: Style, max_width: u16) {
	if max_width == 0 { return }

	// Count runes without allocation to decide if truncation is needed.
	rune_count := 0
	for _ in s { rune_count += 1 }

	if u16(rune_count) <= max_width {
		buffer_set_string(b, x, y, s, style)
		return
	}

	// Write max_width-1 runes then an ellipsis.
	cx    := x
	limit := int(max_width) - 1
	n     := 0
	for ch in s {
		if n >= limit { break }
		buffer_set(b, cx, y, ch, style)
		cx += 1
		n  += 1
	}
	buffer_set(b, cx, y, '…', style)
}

// buffer_fill floods a rectangular area with a single character and style.
buffer_fill :: proc(b: ^Buffer, area: Rect, ch: rune, style: Style) {
	for row := area.y; row < area.y + area.height; row += 1 {
		for col := area.x; col < area.x + area.width; col += 1 {
			buffer_set(b, col, row, ch, style)
		}
	}
}

// buffer_diff returns every cell that differs between prev and next.
// Both buffers must have the same area dimensions. The returned slice is
// allocated with the given allocator and must be freed by the caller.
buffer_diff :: proc(prev, next: ^Buffer, allocator := context.allocator) -> []Cell_Update {
	updates := make([dynamic]Cell_Update, 0, 64, allocator)
	n       := len(next.content)
	same_sz := len(prev.content) == n

	for i in 0..<n {
		nc := next.content[i]
		if same_sz && prev.content[i] == nc { continue }
		col := u16(i % int(next.area.width)) + next.area.x
		row := u16(i / int(next.area.width)) + next.area.y
		append(&updates, Cell_Update{x = col, y = row, cell = nc})
	}

	return updates[:]
}
