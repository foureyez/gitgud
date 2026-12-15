package tui

import "core:strings"

// row_text returns row y of b as a string (temp-allocated), skipping the
// continuation cells of wide runes so the text reads as it appears on screen.
row_text :: proc(b: ^Buffer, y: u16) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for x in b.area.x ..< rect_right(b.area) {
		c := buffer_get(b, x, y)
		if c.char != WIDE_CONTINUATION { strings.write_rune(&sb, c.char) }
	}
	return strings.to_string(sb)
}
