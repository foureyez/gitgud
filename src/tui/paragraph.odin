package tui

import "core:strings"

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

// Paragraph renders a sequence of Spans into a rectangular area.
// Spans may contain newline characters ('\n') to advance to the next row.
// All content is clipped to the area; no wrapping is performed.
Paragraph :: struct {
	spans:     []Span,
	alignment: Alignment,
	block:     Maybe(Block),
	scroll:    u16, // vertical scroll offset in rows
}

// paragraph_render draws p into buf within area.
paragraph_render :: proc(p: Paragraph, buf: ^Buffer, area: Rect) {
	if rect_is_empty(area) { return }

	para_area := area
	if b, ok := p.block.(Block); ok {
		block_render(b, buf, area)
		para_area = block_inner(b, area)
	}
	if rect_is_empty(para_area) { return }

	// We iterate spans, splitting on '\n' to track logical rows.
	// When a row falls within the scroll window, we emit it into the buffer.
	logical_row := u16(0)

	// Accumulate runs for the current logical line before rendering.
	// Fixed-size scratch; reallocated if more spans somehow exist.
	Span_Run :: struct {
		text:  string,
		style: Style,
	}
	runs      := make([dynamic]Span_Run, context.temp_allocator)

	flush_row :: proc(
		runs:      []Span_Run,
		buf:       ^Buffer,
		para:      Rect,
		log_row:   u16,
		scroll:    u16,
		alignment: Alignment,
	) {
		if log_row < scroll { return }
		vis_row := log_row - scroll
		if vis_row >= para.height { return }

		y := para.y + vis_row

		// Measure the total rune width of this line.
		total_w := 0
		for r in runs {
			for _ in r.text { total_w += 1 }
		}

		avail := int(para.width)
		start_x: u16
		switch alignment {
		case .Left:
			start_x = para.x
		case .Right:
			start_x = para.x + u16(max(avail - total_w, 0))
		case .Center:
			start_x = para.x + u16(max(avail - total_w, 0) / 2)
		}

		cx := start_x
		for r in runs {
			for ch in r.text {
				if cx >= para.x + para.width { break }
				buffer_set(buf, cx, y, ch, r.style)
				cx += 1
			}
		}
	}

	for span in p.spans {
		seg_start := 0
		raw       := transmute([]byte)span.text
		for bi := 0; bi <= len(raw); bi += 1 {
			at_end    := bi == len(raw)
			at_newline := !at_end && raw[bi] == '\n'

			if at_newline || at_end {
				seg := span.text[seg_start:bi]
				if seg != "" {
					append(&runs, Span_Run{text = seg, style = span.style})
				}
				if at_newline {
					flush_row(runs[:], buf, para_area, logical_row, p.scroll, p.alignment)
					clear(&runs)
					logical_row += 1
				}
				seg_start = bi + 1
			}
		}
	}

	// Flush the last line (which may not end with '\n').
	if len(runs) > 0 {
		flush_row(runs[:], buf, para_area, logical_row, p.scroll, p.alignment)
	}
}

// paragraph_simple builds a Paragraph from plain string lines (no per-span styling).
paragraph_simple :: proc(lines: []string, style: Style = {}) -> Paragraph {
	sb := strings.builder_make(context.temp_allocator)
	for line, i in lines {
		strings.write_string(&sb, line)
		if i < len(lines) - 1 { strings.write_byte(&sb, '\n') }
	}
	spans    := make([]Span, 1, context.temp_allocator)
	spans[0]  = Span{text = strings.to_string(sb), style = style}
	return Paragraph{spans = spans}
}
