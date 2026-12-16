package tui

import "core:testing"

@(private = "file")
widths :: proc(constraints: []Constraint, area: Rect, spacing: u16 = 0) -> []u16 {
	rects := layout_split(layout_horizontal(constraints, spacing = spacing), area, context.temp_allocator)
	out := make([]u16, len(rects), context.temp_allocator)
	for r, i in rects { out[i] = r.width }
	return out
}

@(private = "file")
expect_widths :: proc(t: ^testing.T, got: []u16, want: []u16, loc := #caller_location) {
	ok := len(got) == len(want)
	for w, i in want {
		ok = ok && got[i] == w
	}
	testing.expectf(t, ok, "got %v, want %v", got, want, loc = loc)
}

@(test)
test_layout_constraints :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	area := Rect{0, 0, 100, 10}

	expect_widths(t, widths({Length(10), Fill(1), Fill(3)}, area), {10, 22, 68})
	expect_widths(t, widths({Percentage(38), Fill(1)}, area), {38, 62})
	// Rounding remainder goes to the last Fill slot; the total is preserved.
	expect_widths(t, widths({Fill(1), Fill(1), Fill(1)}, area), {33, 33, 34})
	// Over-allocation is clamped to what is left.
	expect_widths(t, widths({Percentage(60), Percentage(60)}, area), {60, 40})
	expect_widths(t, widths({Length(80), Length(80), Fill(1)}, area), {80, 20, 0})
}

@(test)
test_layout_min_max :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	area := Rect{0, 0, 100, 10}

	// Min_Size keeps its minimum next to Fill, but grows when there is no Fill.
	expect_widths(t, widths({Min_Size(20), Fill(1)}, area), {20, 80})
	expect_widths(t, widths({Min_Size(20), Length(30)}, area), {70, 30})
	expect_widths(t, widths({Min_Size(10), Min_Size(10)}, area), {50, 50})
	// Max_Size takes up to its limit, and yields to fixed slots.
	expect_widths(t, widths({Max_Size(30), Fill(1)}, area), {30, 70})
	expect_widths(t, widths({Length(90), Max_Size(30)}, area), {90, 10})
	expect_widths(t, widths({Max_Size(30), Min_Size(80)}, area), {20, 80})
}

@(test)
test_layout_geometry :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	area := Rect{5, 2, 100, 10}

	// Spacing offsets each slot; positions are relative to the area.
	rects := layout_split(layout_horizontal({Length(10), Fill(1)}, spacing = 2), area, context.temp_allocator)
	testing.expect_value(t, rects[0], Rect{5, 2, 10, 10})
	testing.expect_value(t, rects[1], Rect{17, 2, 88, 10})

	// Margin shrinks the area on all sides before splitting.
	rects = layout_split(layout_vertical({Length(2), Fill(1)}, margin = 1), area, context.temp_allocator)
	testing.expect_value(t, rects[0], Rect{6, 3, 98, 2})
	testing.expect_value(t, rects[1], Rect{6, 5, 98, 6})

	// Spacing that does not fit is dropped.
	expect_widths(t, widths({Fill(1), Fill(1)}, Rect{0, 0, 4, 1}, spacing = 10), {2, 2})

	// Degenerate inputs.
	testing.expect(t, layout_split(layout_horizontal({}), area) == nil)
	for r in layout_split(layout_horizontal({Fill(1), Fill(1)}), Rect{}, context.temp_allocator) {
		testing.expect(t, rect_is_empty(r))
	}
}

@(test)
test_rect :: proc(t: ^testing.T) {
	r := Rect{10, 5, 20, 10}
	testing.expect_value(t, rect_right(r), 30)
	testing.expect_value(t, rect_bottom(r), 15)
	testing.expect_value(t, rect_area(r), 200)
	testing.expect(t, rect_contains(r, 10, 5))
	testing.expect(t, !rect_contains(r, 30, 5))
	testing.expect(t, !rect_contains(r, 10, 15))

	testing.expect_value(t, rect_inner(r, 2, 1), Rect{12, 6, 16, 8})
	testing.expect_value(t, rect_inner(r, 10, 1), RECT_ZERO)

	bounds := Rect{0, 0, 100, 10}
	testing.expect_value(t, rect_clamp(Rect{90, 5, 20, 10}, bounds), Rect{90, 5, 10, 5})
	testing.expect_value(t, rect_clamp(Rect{10, 2, 5, 5}, bounds), Rect{10, 2, 5, 5})
}
