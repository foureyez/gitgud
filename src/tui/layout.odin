package tui

// Direction controls whether a Layout splits its area horizontally or vertically.
Direction :: enum {
	Horizontal,
	Vertical,
}

// Constraint describes how much space one slot in a Layout should receive.
//
//   Length(n)     – exactly n columns/rows
//   Min_Size(n)   – at least n (takes remaining after fixed/percentage slots)
//   Max_Size(n)   – at most n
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

Length     :: distinct u16
Min_Size   :: distinct u16
Max_Size   :: distinct u16
Percentage :: distinct u16
Fill       :: distinct u16

// Layout describes how to split a Rect into N child Rects.
Layout :: struct {
	direction:   Direction,
	constraints: []Constraint,
	margin:      u16, // shrinks the outer area on all sides before splitting
	spacing:     u16, // gap between consecutive slots
}

// layout_split splits `area` according to `l` and returns one Rect per constraint.
// The returned slice is allocated with the given allocator.
layout_split :: proc(l: Layout, area: Rect, allocator := context.allocator) -> []Rect {
	n := len(l.constraints)
	if n == 0 { return nil }

	rects := make([]Rect, n, allocator)

	inner := rect_inner(area, l.margin, l.margin)
	if rect_is_empty(inner) { return rects }

	total_space: u16 = inner.width if l.direction == .Horizontal else inner.height
	total_spacing := l.spacing * u16(max(0, n - 1))
	if total_spacing >= total_space { total_spacing = 0 }
	available := int(total_space - total_spacing)

	sizes := make([]int, n, context.temp_allocator)
	remaining          := available
	total_fill_weight  := 0

	// Pass 1 — fixed-size constraints (Length, Percentage).
	for c, i in l.constraints {
		switch v in c {
		case Length:
			sz := min(int(v), remaining)
			sizes[i]   = sz
			remaining -= sz
		case Percentage:
			sz := min(available * int(v) / 100, remaining)
			sizes[i]   = sz
			remaining -= sz
		case Min_Size, Max_Size:
			// handled next
		case Fill:
			total_fill_weight += int(v)
		}
	}

	// Pass 2 — min/max constraints share what is left after fixed slots.
	for c, i in l.constraints {
		switch v in c {
		case Min_Size:
			sz := min(max(int(v), 0), remaining)
			sizes[i]   = sz
			remaining -= sz
		case Max_Size:
			sz := min(int(v), remaining)
			sizes[i]   = sz
			remaining -= sz
		case Length, Percentage, Fill:
			// handled in pass 1 / pass 3
		}
	}

	// Pass 3 — distribute remaining space to Fill slots (proportional by weight).
	if total_fill_weight > 0 && remaining > 0 {
		distributed := 0
		fills_left   := 0
		for c in l.constraints {
			if _, ok := c.(Fill); ok { fills_left += 1 }
		}
		for c, i in l.constraints {
			v, ok := c.(Fill)
			if !ok { continue }
			fills_left -= 1
			sz: int
			if fills_left == 0 {
				sz = remaining - distributed
			} else {
				sz = remaining * int(v) / total_fill_weight
			}
			sizes[i]      = sz
			distributed  += sz
		}
	}

	// Build output Rects.
	pos := u16(0)
	for i in 0..<n {
		sz := u16(max(sizes[i], 0))
		if l.direction == .Horizontal {
			rects[i] = Rect{
				x      = inner.x + pos,
				y      = inner.y,
				width  = sz,
				height = inner.height,
			}
		} else {
			rects[i] = Rect{
				x      = inner.x,
				y      = inner.y + pos,
				width  = inner.width,
				height = sz,
			}
		}
		pos += sz + l.spacing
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
