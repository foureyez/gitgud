package tui

import "core:unicode"

import "../prof"

// Cell is one character position in the terminal grid: a rune plus its visual
// style, stored as an id into the buffer's Style_Table (see Style_Id). Two cells
// are equal when their 8 bytes are, which is what makes the frame diff fast.
Cell :: struct {
	char:  rune,
	style: Style_Id,
	_:     u16,
}

CELL_DEFAULT :: Cell {
	char  = ' ',
	style = STYLE_ID_DEFAULT,
}

// WIDE_CONTINUATION marks the cell covered by the right half of a
// double-width rune (CJK, emoji) stored in the cell to its left.
WIDE_CONTINUATION :: rune(0)

// Buffer is an offscreen grid of Cells that widgets render into.
// The Terminal owns two Buffers (current/previous) for double-buffering.
Buffer :: struct {
	area:        Rect,
	content:     []Cell,
	styles:      ^Style_Table, // resolves Cell.style; shared by a Terminal's two buffers
	owns_styles: bool,
}

// buffer_new allocates a buffer. Pass the Style_Table to share (the Terminal
// does, so its two buffers agree on ids); by default the buffer gets its own.
buffer_new :: proc(area: Rect, allocator := context.allocator, styles: ^Style_Table = nil) -> Buffer {
	b := Buffer {
		area    = area,
		content = make([]Cell, int(area.width) * int(area.height), allocator),
		styles  = styles,
	}
	if b.styles == nil {
		b.styles = new(Style_Table, allocator)
		style_table_init(b.styles, allocator)
		b.owns_styles = true
	}
	buffer_reset(&b)
	return b
}

buffer_free :: proc(b: ^Buffer, allocator := context.allocator) {
	delete(b.content, allocator)
	b.content = nil
	if b.owns_styles {
		style_table_destroy(b.styles)
		free(b.styles, allocator)
		b.styles, b.owns_styles = nil, false
	}
}

// buffer_style returns the Style of a cell of this buffer.
buffer_style :: #force_inline proc(b: ^Buffer, c: Cell) -> Style {
	return style_lookup(b.styles, c.style)
}

buffer_reset :: proc(b: ^Buffer) {
	prof.scope(#procedure)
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

// TAB_WIDTH is the number of spaces a '\t' expands to.
TAB_WIDTH :: 4

// rune_width is the number of terminal columns a rune occupies: 0, 1, 2,
// or TAB_WIDTH for '\t'.
rune_width :: proc(r: rune) -> u16 {
	if r == '\t' { return TAB_WIDTH }
	return u16(unicode.normalized_east_asian_width(r))
}

// string_width is the number of terminal columns a string occupies.
string_width :: proc(s: string) -> (w: int) {
	for r in s { w += int(rune_width(r)) }
	return
}

// buffer_get returns the cell at (x, y). The position must be inside b.area.
buffer_get :: #force_inline proc(b: ^Buffer, x, y: u16) -> ^Cell {
	return &b.content[int(y - b.area.y) * int(b.area.width) + int(x - b.area.x)]
}

// buffer_set writes one rune at (x, y) and returns its display width.
// Out-of-bounds writes and zero-width runes are dropped; a double-width rune
// in the last column is replaced by a space and '\t' becomes TAB_WIDTH spaces.
buffer_set :: proc(b: ^Buffer, x, y: u16, ch: rune, style: Style) -> u16 {
	return buffer_set_id(b, x, y, ch, style_intern(b.styles, style))
}

// buffer_set_id is buffer_set for a style that is already interned, so runs of
// cells (strings, fills) look the style up once.
buffer_set_id :: proc(b: ^Buffer, x, y: u16, ch: rune, style: Style_Id) -> u16 {
	if ch == '\t' {
		for i in u16(0) ..< TAB_WIDTH { buffer_set_id(b, x + i, y, ' ', style) }
		return TAB_WIDTH
	}
	w := rune_width(ch)
	if w == 0 || !rect_contains(b.area, x, y) { return w }

	right := rect_right(b.area)
	c := buffer_get(b, x, y)
	// Overwriting half of a wide rune blanks its other half.
	if c.char == WIDE_CONTINUATION && x > b.area.x { buffer_get(b, x - 1, y).char = ' ' }
	if rune_width(c.char) == 2 && x + 1 < right { buffer_get(b, x + 1, y).char = ' ' }

	if w == 2 {
		if x + 1 >= right {
			c^ = {char = ' ', style = style}
			return 1
		}
		buffer_get(b, x + 1, y)^ = {char = WIDE_CONTINUATION, style = style}
	}
	c^ = {char = ch, style = style}
	return w
}

// buffer_set_string writes `s` left to right from (x, y), stopping before it
// exceeds `max_width` columns or the buffer's right edge. Returns the x after
// the last written rune.
buffer_set_string :: proc(b: ^Buffer, x, y: u16, s: string, style: Style, max_width: u16 = max(u16)) -> u16 {
	limit := min(int(x) + int(max_width), int(rect_right(b.area)))
	id := style_intern(b.styles, style)
	cx := x
	for ch in s {
		if int(cx) + int(rune_width(ch)) > limit { break }
		cx += buffer_set_id(b, cx, y, ch, id)
	}
	return cx
}

// buffer_set_string_truncated writes a string capped to max_width columns,
// replacing the last visible column with '…' if the string is longer.
buffer_set_string_truncated :: proc(b: ^Buffer, x, y: u16, s: string, style: Style, max_width: u16) {
	if max_width == 0 { return }
	if string_width(s) <= int(max_width) {
		buffer_set_string(b, x, y, s, style, max_width)
		return
	}
	cx := buffer_set_string(b, x, y, s, style, max_width - 1)
	buffer_set(b, cx, y, '…', style)
}

// buffer_fill floods a rectangular area with a single character and style.
buffer_fill :: proc(b: ^Buffer, area: Rect, ch: rune, style: Style) {
	id := style_intern(b.styles, style)
	for row in area.y ..< rect_bottom(area) {
		for col in area.x ..< rect_right(area) {
			buffer_set_id(b, col, row, ch, id)
		}
	}
}
