package tui

import "core:strings"

// Text_Edit is an editable text buffer with a cursor, for single-line inputs
// and multi-line text areas. The app owns it and feeds it key events; render
// draws it wrapped to the area width and shows the cursor as a reversed cell
// (the terminal cursor stays hidden).
Text_Edit :: struct {
	text:      [dynamic]rune,
	cursor:    int, // rune index, 0 ..= len(text)
	multiline: bool, // newlines allowed (Alt+Enter, paste); false: they become spaces
	scroll:    int, // first visible wrapped line (kept in view by text_edit_render)
	width:     int, // wrap width of the last render, used by Up / Down
}

text_edit_destroy :: proc(e: ^Text_Edit) {
	delete(e.text)
	e^ = {}
}

text_edit_clear :: proc(e: ^Text_Edit) {
	clear(&e.text)
	e.cursor, e.scroll = 0, 0
}

// text_edit_string returns the content as a string owned by the caller.
text_edit_string :: proc(e: ^Text_Edit, allocator := context.allocator) -> string {
	sb := strings.builder_make(allocator)
	for r in e.text { strings.write_rune(&sb, r) }
	return strings.to_string(sb)
}

text_edit_insert :: proc(e: ^Text_Edit, r: rune) {
	r := r
	if r == '\r' { return }
	if r == '\n' && !e.multiline { r = ' ' }
	if r < ' ' && r != '\n' { return } // other control characters
	inject_at(&e.text, e.cursor, r)
	e.cursor += 1
}

text_edit_insert_string :: proc(e: ^Text_Edit, s: string) {
	for r in s { text_edit_insert(e, r) }
}

// text_edit_key applies an editing key and reports whether it was used.
// Enter and Tab are left to the caller (submit / change field); Alt+Enter
// inserts a newline in multi-line edits.
text_edit_key :: proc(e: ^Text_Edit, ke: Key_Event) -> bool {
	plain := ke.mods == {}
	ctrl := ke.mods == {.Ctrl}
	#partial switch ke.key {
	case .Char:
		switch {
		case plain: text_edit_insert(e, ke.char)
		case ctrl:
			switch ke.char {
			case 'a': e.cursor = line_start(e, e.cursor)
			case 'e': e.cursor = line_end(e, e.cursor)
			case 'b': e.cursor = max(e.cursor - 1, 0)
			case 'f': e.cursor = min(e.cursor + 1, len(e.text))
			case 'u': delete_range(e, line_start(e, e.cursor), e.cursor)
			case 'k': delete_range(e, e.cursor, line_end(e, e.cursor))
			case 'w': delete_range(e, word_start(e, e.cursor), e.cursor)
			case: return false
			}
		case: return false
		}
	case .Enter:
		if ke.mods != {.Alt} || !e.multiline { return false }
		text_edit_insert(e, '\n')
	case .Backspace:
		if ke.mods == {.Alt} { delete_range(e, word_start(e, e.cursor), e.cursor) } else { delete_range(e, e.cursor - 1, e.cursor) }
	case .Delete: delete_range(e, e.cursor, e.cursor + 1)
	case .Left: e.cursor = max(e.cursor - 1, 0)
	case .Right: e.cursor = min(e.cursor + 1, len(e.text))
	case .Home: e.cursor = line_start(e, e.cursor)
	case .End: e.cursor = line_end(e, e.cursor)
	case .Up: if e.multiline { move_vertical(e, -1) } else { e.cursor = 0 }
	case .Down: if e.multiline { move_vertical(e, 1) } else { e.cursor = len(e.text) }
	case: return false
	}
	return true
}

@(private)
delete_range :: proc(e: ^Text_Edit, from_, to_: int) {
	from, to := clamp(from_, 0, len(e.text)), clamp(to_, 0, len(e.text))
	if from >= to { return }
	remove_range(&e.text, from, to)
	e.cursor = from
}

// line_start / line_end bound the logical line (between '\n's) around i.
@(private)
line_start :: proc(e: ^Text_Edit, at: int) -> int {
	i := clamp(at, 0, len(e.text))
	for i > 0 && e.text[i - 1] != '\n' { i -= 1 }
	return i
}

@(private)
line_end :: proc(e: ^Text_Edit, at: int) -> int {
	i := clamp(at, 0, len(e.text))
	for i < len(e.text) && e.text[i] != '\n' { i += 1 }
	return i
}

@(private)
word_start :: proc(e: ^Text_Edit, at: int) -> int {
	i := clamp(at, 0, len(e.text))
	for i > 0 && e.text[i - 1] == ' ' { i -= 1 }
	for i > 0 && e.text[i - 1] != ' ' && e.text[i - 1] != '\n' { i -= 1 }
	return i
}

// Wrapped is one display line: runes [start, end) of the text.
@(private)
Wrapped :: struct {
	start, end: int,
}

// wrap_lines splits the text into display lines of at most `width` columns,
// breaking at newlines and, when a rune does not fit, between runes. A text
// whose last line is exactly full gets an extra empty line so the cursor has
// somewhere to sit.
@(private)
wrap_lines :: proc(e: ^Text_Edit, max_width: int, allocator := context.temp_allocator) -> []Wrapped {
	lines := make([dynamic]Wrapped, allocator)
	width := max(max_width, 1)
	start, col := 0, 0
	for r, i in e.text {
		if r == '\n' {
			append(&lines, Wrapped{start, i})
			start, col = i + 1, 0
			continue
		}
		w := int(rune_width(r))
		if col + w > width && i > start {
			append(&lines, Wrapped{start, i})
			start, col = i, 0
		}
		col += w
	}
	append(&lines, Wrapped{start, len(e.text)})
	if col >= width && len(e.text) > 0 && e.text[len(e.text) - 1] != '\n' { append(&lines, Wrapped{len(e.text), len(e.text)}) }
	return lines[:]
}

// cursor_line finds the display line holding index i. At a soft-wrap
// boundary the cursor belongs to the start of the next line.
@(private)
cursor_line :: proc(lines: []Wrapped, i: int) -> int {
	for l, k in lines {
		if i < l.start || i > l.end { continue }
		if i == l.end && k + 1 < len(lines) && lines[k + 1].start == i { continue }
		return k
	}
	return len(lines) - 1
}

@(private)
column_of :: proc(e: ^Text_Edit, l: Wrapped, i: int) -> int {
	col := 0
	for k in l.start ..< min(i, l.end) { col += int(rune_width(e.text[k])) }
	return col
}

@(private)
move_vertical :: proc(e: ^Text_Edit, dir: int) {
	lines := wrap_lines(e, e.width if e.width > 0 else 40)
	k := cursor_line(lines, e.cursor)
	target := k + dir
	if target < 0 { e.cursor = 0; return }
	if target >= len(lines) { e.cursor = len(e.text); return }
	want := column_of(e, lines[k], e.cursor)
	l := lines[target]
	col, i := 0, l.start
	for i < l.end {
		w := int(rune_width(e.text[i]))
		if col + w > want { break }
		col += w
		i += 1
	}
	e.cursor = i
}

// text_edit_render draws the text wrapped to `area`, scrolled to keep the
// cursor visible. With `focused`, the cursor cell is drawn reversed.
text_edit_render :: proc(e: ^Text_Edit, buf: ^Buffer, area: Rect, style: Style, focused: bool) {
	if rect_is_empty(area) { return }
	e.width = int(area.width)
	lines := wrap_lines(e, e.width)
	cl := cursor_line(lines, e.cursor)
	height := int(area.height)
	if cl < e.scroll { e.scroll = cl }
	if cl >= e.scroll + height { e.scroll = cl - height + 1 }
	e.scroll = clamp(e.scroll, 0, max(len(lines) - 1, 0))

	for row in 0 ..< height {
		k := e.scroll + row
		if k >= len(lines) { break }
		x := area.x
		y := area.y + u16(row)
		for i in lines[k].start ..< lines[k].end {
			x += buffer_set(buf, x, y, e.text[i], style)
		}
	}

	if focused && cl >= e.scroll && cl < e.scroll + height {
		l := lines[cl]
		x := area.x + u16(min(column_of(e, l, e.cursor), int(area.width) - 1))
		y := area.y + u16(cl - e.scroll)
		ch := e.text[e.cursor] if e.cursor < l.end else ' '
		if ch == '\n' { ch = ' ' }
		buffer_set(buf, x, y, ch, style_reverse(style))
	}
}

// text_edit_lines is the number of wrapped display lines at `width`.
text_edit_lines :: proc(e: ^Text_Edit, width: int) -> int {
	return len(wrap_lines(e, width))
}

// text_edit_cursor_line is the wrapped line (0-based) the cursor is on at the
// width of the last render; callers use it to hand Up / Down to a neighbour field.
text_edit_cursor_line :: proc(e: ^Text_Edit) -> int {
	return cursor_line(wrap_lines(e, e.width if e.width > 0 else 40), e.cursor)
}
