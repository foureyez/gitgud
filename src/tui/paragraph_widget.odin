package tui

import "core:strings"
import "core:unicode/utf8"

import "../prof"

Alignment :: enum {
	Left,
	Center,
	Right,
}

// Span is a string fragment with a uniform style.
Span :: struct {
	text:  string,
	style: Style,
}

// Paragraph_Lines is spans pre-split into per-row styled segments, built once
// by paragraph_index so rendering and line counts are O(visible rows) instead
// of O(content). Every entry of `lines` slices into the single `backing`
// allocation — free both with paragraph_lines_free.
Paragraph_Lines :: struct {
	lines:   [][]Span,
	backing: []Span,
}

// paragraph_index splits spans on '\n' into rows of styled segments. With
// wrap_width > 0, long rows are additionally hard-wrapped at that column
// (runes are never split; a rune wider than wrap_width stays on its own row).
// Line semantics match the old renderer: a trailing '\n' does not create an
// extra empty row; consecutive '\n's produce empty rows.
paragraph_index :: proc(spans: []Span, wrap_width := 0, allocator := context.allocator) -> Paragraph_Lines {
	prof.scope(#procedure)
	segs := make([dynamic]Span, allocator)
	bounds := make([dynamic][2]int, allocator) // [start, end) seg range per row
	row_start, row_w := 0, 0

	close_row :: proc(segs: ^[dynamic]Span, bounds: ^[dynamic][2]int, row_start, row_w: ^int) {
		append(bounds, [2]int{row_start^, len(segs^)})
		row_start^ = len(segs^)
		row_w^ = 0
	}

	for span in spans {
		text := span.text
		for {
			nl := strings.index_byte(text, '\n')
			seg := text if nl < 0 else text[:nl]
			for len(seg) > 0 {
				if wrap_width <= 0 {
					append(&segs, Span{seg, span.style})
					break
				}
				if row_w >= wrap_width { close_row(&segs, &bounds, &row_start, &row_w) }
				n := cut_width(seg, wrap_width - row_w)
				if n == 0 && row_w > 0 {
					// Next rune doesn't fit: finish this row and retry.
					close_row(&segs, &bounds, &row_start, &row_w)
					n = cut_width(seg, wrap_width)
				}
				if n == 0 {
					// Single rune wider than a whole row: emit it anyway.
					_, n = utf8.decode_rune_in_string(seg)
				}
				append(&segs, Span{seg[:n], span.style})
				row_w += string_width(seg[:n])
				seg = seg[n:]
			}
			if nl < 0 { break }
			close_row(&segs, &bounds, &row_start, &row_w)
			text = text[nl + 1:]
		}
	}
	// The last row may not end with '\n'.
	if len(segs) > row_start { close_row(&segs, &bounds, &row_start, &row_w) }

	backing := segs[:] // stable: no more appends after this point
	lines := make([][]Span, len(bounds), allocator)
	for b, i in bounds { lines[i] = backing[b[0]:b[1]] }
	delete(bounds)
	return Paragraph_Lines{lines = lines, backing = backing}
}

paragraph_lines_free :: proc(pl: ^Paragraph_Lines, allocator := context.allocator) {
	delete(pl.lines, allocator)
	delete(pl.backing, allocator)
	pl.lines = nil
	pl.backing = nil
}

// Paragraph renders pre-indexed lines into a rectangular area.
// All content is clipped to the area; wrapping is decided at index time.
Paragraph :: struct {
	lines:      [][]Span,
	alignment:  Alignment,
	block:      Maybe(Block),
	scroll:     int, // vertical scroll offset in rows
	mark:       [2]int, // line range whose first cells get mark_style (the current diff hunk); x < 0 = none
	mark_style: Style, // applied over the cell's own style (keeps its fg)
}

// paragraph_render draws p into buf within area, rendering only the rows in
// [scroll, scroll + height).
paragraph_render :: proc(p: Paragraph, buf: ^Buffer, area: Rect) {
	prof.scope(#procedure)
	if rect_is_empty(area) { return }

	para_area := area
	if b, ok := p.block.(Block); ok {
		block_render(b, buf, area)
		para_area = block_inner(b, area)
	}
	if rect_is_empty(para_area) { return }

	start := clamp(p.scroll, 0, len(p.lines))
	end := min(start + int(para_area.height), len(p.lines))
	right := rect_right(para_area)

	for line, i in p.lines[start:end] {
		line_w := 0
		for s in line { line_w += string_width(s.text) }
		slack := max(int(para_area.width) - line_w, 0)

		x := para_area.x
		switch p.alignment {
		case .Left:
		case .Right:
			x += u16(slack)
		case .Center:
			x += u16(slack / 2)
		}

		y := para_area.y + u16(i)
		for s in line {
			x = buffer_set_string(buf, x, y, s.text, s.style, right - x)
		}
		row := start + i
		if p.mark.x >= 0 && p.mark.x <= row && row < p.mark.y {
			c := buffer_get(buf, para_area.x, y)
			st := buffer_style(buf, c^)
			if p.mark_style.bg != nil { st.bg = p.mark_style.bg }
			st.mods += p.mark_style.mods
			c.style = style_intern(buf.styles, st)
		}
	}
}

// paragraph_simple builds a Paragraph from plain string lines (no per-span styling).
paragraph_simple :: proc(lines: []string, style: Style = {}) -> Paragraph {
	spans := make([]Span, len(lines), context.temp_allocator)
	pl := make([][]Span, len(lines), context.temp_allocator)
	for line, i in lines {
		spans[i] = Span{line, style}
		pl[i] = spans[i:i + 1]
	}
	return Paragraph{lines = pl}
}

// cut_width returns the longest byte prefix of s that fits in max_cols
// without splitting a rune.
@(private)
cut_width :: proc(s: string, max_cols: int) -> (n: int) {
	w := 0
	for r, i in s {
		rw := int(rune_width(r))
		if w + rw > max_cols { break }
		w += rw
		n = i + utf8.rune_size(r)
	}
	return
}
