package tui

import "../prof"

// Direction controls whether a Layout splits its area horizontally or vertically.
Direction :: enum {
	Horizontal,
	Vertical,
}

// Constraint describes how much space one slot in a Layout should receive.
//
//   Length(n)     – exactly n columns/rows
//   Min_Size(n)   – at least n; grows into leftover space when there are no Fill slots
//   Max_Size(n)   – up to n of the space left after Length/Percentage/Min_Size
//   Percentage(p) – p percent of the available space (0-100)
//   Fill(w)       – fill leftover space; w is the weight relative to other Fill slots
//
Constraint :: union {
	Length,
	Min_Size,
	Max_Size,
	Percentage,
	Fill,
}

Length :: distinct u16
Min_Size :: distinct u16
Max_Size :: distinct u16
Percentage :: distinct u16
Fill :: distinct u16

// Layout describes how to split a Rect into N child Rects.
Layout :: struct {
	direction:   Direction,
	constraints: []Constraint,
	margin:      u16, // shrinks the outer area on all sides before splitting
	spacing:     u16, // gap between consecutive slots
}

// layout_split splits `area` according to `l` and returns one Rect per constraint.
// The returned slice is allocated with the given allocator.
//
//   1. Length, Percentage and the minimum of each Min_Size are allocated.
//   2. Max_Size slots take up to their limit from what is left.
//   3. The leftover goes to Fill slots by weight; with no Fill slots it is
//      shared equally by the Min_Size slots so they grow past their minimum.
layout_split :: proc(l: Layout, area: Rect, allocator := context.allocator) -> []Rect {
	prof.scope(#procedure)
	n := len(l.constraints)
	if n == 0 { return nil }

	rects := make([]Rect, n, allocator)

	inner := rect_inner(area, l.margin, l.margin)
	if rect_is_empty(inner) { return rects }

	horizontal := l.direction == .Horizontal
	total := int(inner.width if horizontal else inner.height)
	spacing := int(l.spacing)
	if spacing * (n - 1) >= total { spacing = 0 }
	available := total - spacing * (n - 1)
	remaining := available

	sizes := make([]int, n, context.temp_allocator)
	weights := make([]int, n, context.temp_allocator)
	total_weight := 0

	take :: proc(remaining: ^int, want: int) -> int {
		sz := clamp(want, 0, remaining^)
		remaining^ -= sz
		return sz
	}

	for c, i in l.constraints {
		switch v in c {
		case Length:
			sizes[i] = take(&remaining, int(v))
		case Percentage:
			sizes[i] = take(&remaining, available * int(v) / 100)
		case Min_Size:
			sizes[i] = take(&remaining, int(v))
		case Max_Size: // pass 2
		case Fill:
			weights[i] = int(v)
			total_weight += int(v)
		}
	}

	for c, i in l.constraints {
		if v, ok := c.(Max_Size); ok { sizes[i] = take(&remaining, int(v)) }
	}

	if total_weight == 0 {
		for c, i in l.constraints {
			if _, ok := c.(Min_Size); ok {
				weights[i] = 1
				total_weight += 1
			}
		}
	}
	if total_weight > 0 {
		leftover, last := remaining, 0
		for w, i in weights {
			if w == 0 { continue }
			sizes[i] += take(&remaining, leftover * w / total_weight)
			last = i
		}
		sizes[last] += remaining // rounding remainder
	}

	pos := 0
	for sz, i in sizes {
		if horizontal {
			rects[i] = Rect{inner.x + u16(pos), inner.y, u16(sz), inner.height}
		} else {
			rects[i] = Rect{inner.x, inner.y + u16(pos), inner.width, u16(sz)}
		}
		pos += sz + spacing
	}

	return rects
}

// Convenience constructors.

layout_horizontal :: proc(constraints: []Constraint, margin: u16 = 0, spacing: u16 = 0) -> Layout {
	return Layout{direction = .Horizontal, constraints = constraints, margin = margin, spacing = spacing}
}

layout_vertical :: proc(constraints: []Constraint, margin: u16 = 0, spacing: u16 = 0) -> Layout {
	return Layout{direction = .Vertical, constraints = constraints, margin = margin, spacing = spacing}
}
