package tui

// Border_Style selects the box-drawing characters used for a Block's border.
Border_Style :: enum {
	None,
	Plain,   // ┌ ─ ┐ │ └ ─ ┘
	Rounded, // ╭ ─ ╮ │ ╰ ─ ╯
	Double,  // ╔ ═ ╗ ║ ╚ ═ ╝
	Thick,   // ┏ ━ ┓ ┃ ┗ ━ ┛
	Dashed,  // ┌ ╌ ┐ ╎ └ ╌ ┘
}

Padding :: struct {
	top, right, bottom, left: u16,
}

Block :: struct {
	title:          string,
	title_style:    Style,
	subtitle:       string,
	subtitle_style: Style,
	border_style:   Border_Style,
	border_color:   Style,
	padding:        Padding,
	focused:        bool, // when true the border is drawn in cyan
}

@(private)
Border_Glyphs :: struct {
	tl, tr, bl, br: rune, // corners
	h, v:           rune, // horizontal/vertical edges
}

@(private)
GLYPHS := [Border_Style]Border_Glyphs {
	.None    = {' ', ' ', ' ', ' ', ' ', ' '},
	.Plain   = {'┌', '┐', '└', '┘', '─', '│'},
	.Rounded = {'╭', '╮', '╰', '╯', '─', '│'},
	.Double  = {'╔', '╗', '╚', '╝', '═', '║'},
	.Thick   = {'┏', '┓', '┗', '┛', '━', '┃'},
	.Dashed  = {'┌', '┐', '└', '┘', '╌', '╎'},
}

// block_inner returns the drawable area inside a Block's border and padding.
block_inner :: proc(b: Block, area: Rect) -> Rect {
	bw := u16(1) if b.border_style != .None else u16(0)

	left   := bw + b.padding.left
	right  := bw + b.padding.right
	top    := bw + b.padding.top
	bottom := bw + b.padding.bottom

	total_h := left + right
	total_v := top  + bottom

	if area.width <= total_h || area.height <= total_v {
		return RECT_ZERO
	}
	return Rect{
		x      = area.x + left,
		y      = area.y + top,
		width  = area.width  - total_h,
		height = area.height - total_v,
	}
}

// block_render draws the border and titles of `b` into `buf` within `area`.
// Call block_inner to get the inner Rect to pass to child widgets.
block_render :: proc(b: Block, buf: ^Buffer, area: Rect) {
	if rect_is_empty(area) || b.border_style == .None { return }

	g  := GLYPHS[b.border_style]
	bc := b.border_color
	if b.focused {
		bc = style_fg(bc, .Cyan)
	}

	r  := area
	x1 := r.x
	x2 := r.x + r.width  - 1
	y1 := r.y
	y2 := r.y + r.height - 1

	// Corners.
	buffer_set(buf, x1, y1, g.tl, bc)
	buffer_set(buf, x2, y1, g.tr, bc)
	buffer_set(buf, x1, y2, g.bl, bc)
	buffer_set(buf, x2, y2, g.br, bc)

	// Horizontal edges.
	for x := x1 + 1; x < x2; x += 1 {
		buffer_set(buf, x, y1, g.h, bc)
		buffer_set(buf, x, y2, g.h, bc)
	}

	// Vertical edges.
	for y := y1 + 1; y < y2; y += 1 {
		buffer_set(buf, x1, y, g.v, bc)
		buffer_set(buf, x2, y, g.v, bc)
	}

	// Title on the top edge: ┌ ‹space›‹title›‹space› ───┐
	if b.title != "" && r.width > 4 {
		available := int(r.width) - 4
		cx := x1 + 1
		buffer_set(buf, cx, y1, ' ', bc)
		cx += 1
		n := 0
		for ch in b.title {
			if n >= available { break }
			buffer_set(buf, cx, y1, ch, b.title_style)
			cx += 1
			n  += 1
		}
		buffer_set(buf, cx, y1, ' ', bc)
	}

	// Subtitle on the bottom-right edge.
	if b.subtitle != "" && r.width > 4 {
		sub_len := 0
		for _ in b.subtitle { sub_len += 1 }
		needed := u16(sub_len + 2) // two surrounding spaces
		if needed + 2 <= r.width {
			cx := x2 - needed
			buffer_set(buf, cx, y2, ' ', bc)
			cx += 1
			for ch in b.subtitle {
				buffer_set(buf, cx, y2, ch, b.subtitle_style)
				cx += 1
			}
			buffer_set(buf, cx, y2, ' ', bc)
		}
	}
}
