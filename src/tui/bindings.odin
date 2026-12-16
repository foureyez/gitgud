package tui

// Binding ties a key to an app-defined action and a help-bar description.
// Bindings are data: one table per context drives both key dispatch and the
// generated help bar, so the two can never drift apart. A is typically an enum.
Binding :: struct($A: typeid) {
	key:    Key_Event,
	label:  string, // shown in the help bar, e.g. "j/↓"; "" hides the binding
	desc:   string,
	action: A,
}

// key_char is a convenience constructor for a plain character key.
key_char :: proc(c: rune, mods: Modifier_Keys = {}) -> Key_Event {
	return Key_Event{key = .Char, char = c, mods = mods}
}

key_special :: proc(k: Key, mods: Modifier_Keys = {}) -> Key_Event {
	return Key_Event{key = k, mods = mods}
}

// binding_find returns the action bound to ev, scanning bindings in order.
binding_find :: proc(bindings: []Binding($A), ev: Key_Event) -> (action: A, ok: bool) {
	for b in bindings {
		if b.key.key != ev.key || b.key.mods != ev.mods { continue }
		if ev.key == .Char && b.key.char != ev.char { continue }
		return b.action, true
	}
	return
}

// hints_render draws "label desc" pairs separated by two spaces on one row,
// clipping at the area's right edge. Bindings without a label are skipped;
// consecutive bindings sharing a label+desc (aliases) are shown once.
hints_render :: proc(bindings: []Binding($A), buf: ^Buffer, area: Rect, key_style, desc_style: Style) {
	if rect_is_empty(area) { return }
	x, right := area.x, rect_right(area)
	prev: ^Binding(A)
	for &b in bindings {
		if b.label == "" || (prev != nil && prev.label == b.label && prev.desc == b.desc) { continue }
		prev = &b
		// A hint is shown whole or not at all: never "P pu" cut off by the edge.
		need := string_width(b.label) + 1 + string_width(b.desc)
		if int(x) + need > int(right) { break }
		x = buffer_set_string(buf, x, area.y, b.label, key_style, right - x)
		x = buffer_set_string(buf, x, area.y, " ", desc_style, right - x)
		x = buffer_set_string(buf, x, area.y, b.desc, desc_style, right - x)
		x = buffer_set_string(buf, x, area.y, "  ", desc_style, right - x)
	}
}
