package tui

import "core:strings"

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
	prof.scope(#procedure)
	if rect_is_empty(area) { return }

	para_area := area
	if b, ok := p.block.(Block); ok {
		block_render(b, buf, area)
		para_area = block_inner(b, area)
	}
	if rect_is_empty(para_area) { return }

	// Spans are split on '\n' into logical lines; each line is a list of
	// styled segments. Only lines inside the scroll window are drawn.
	emit :: proc(line: ^[dynamic]Span, row: ^int, p: Paragraph, buf: ^Buffer, para: Rect) {
		defer { clear(line); row^ += 1 }
		if row^ < int(p.scroll) { return }

		line_w := 0
		for s in line { line_w += string_width(s.text) }
		slack := max(int(para.width) - line_w, 0)

		x := para.x
		switch p.alignment {
		case .Left:
		case .Right:
			x += u16(slack)
		case .Center:
			x += u16(slack / 2)
		}

		y := para.y + u16(row^ - int(p.scroll))
		right := rect_right(para)
		for s in line {
			x = buffer_set_string(buf, x, y, s.text, s.style, right - x)
		}
	}

	line := make([dynamic]Span, context.temp_allocator)
	row := 0
	last := int(p.scroll) + int(para_area.height) // first row past the viewport

	for span in p.spans {
		text := span.text
		for row < last {
			nl := strings.index_byte(text, '\n')
			seg := text if nl < 0 else text[:nl]
			if seg != "" { append(&line, Span{seg, span.style}) }
			if nl < 0 { break }
			emit(&line, &row, p, buf, para_area)
			text = text[nl + 1:]
		}
	}
	// The last line may not end with '\n'.
	if len(line) > 0 && row < last {
		emit(&line, &row, p, buf, para_area)
	}
}

// paragraph_line_count returns the number of rows the spans occupy, for
// scroll limits and scrollbars.
paragraph_line_count :: proc(spans: []Span) -> int {
	prof.scope(#procedure)
	lines, trailing := 0, false
	for s in spans {
		if s.text == "" { continue }
		lines += strings.count(s.text, "\n")
		trailing = s.text[len(s.text) - 1] != '\n'
	}
	return lines + int(trailing)
}

// paragraph_simple builds a Paragraph from plain string lines (no per-span styling).
paragraph_simple :: proc(lines: []string, style: Style = {}) -> Paragraph {
	sb := strings.builder_make(context.temp_allocator)
	for line, i in lines {
		strings.write_string(&sb, line)
		if i < len(lines) - 1 { strings.write_byte(&sb, '\n') }
	}
	spans := make([]Span, 1, context.temp_allocator)
	spans[0] = Span {
		text  = strings.to_string(sb),
		style = style,
	}
	return Paragraph{spans = spans}
}
