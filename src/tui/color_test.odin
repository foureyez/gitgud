package tui

import "core:strings"
import "core:testing"

@(private = "file")
sgr :: proc(c: Color, depth: Color_Depth, background := false) -> string {
	sb := strings.builder_make(context.temp_allocator)
	write_color_sgr(&sb, c, depth, background)
	return strings.to_string(sb)
}

@(test)
test_palette_sgr :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for depth in Color_Depth { // palette colours and the default are the same everywhere
		testing.expect_value(t, sgr(nil, depth), "39")
		testing.expect_value(t, sgr(nil, depth, true), "49")
		testing.expect_value(t, sgr(.Black, depth), "30")
		testing.expect_value(t, sgr(.White, depth), "37")
		testing.expect_value(t, sgr(.Bright_Black, depth), "90")
		testing.expect_value(t, sgr(.Bright_White, depth), "97")
		testing.expect_value(t, sgr(.Red, depth, true), "41")
		testing.expect_value(t, sgr(.Bright_Black, depth, true), "100")
		testing.expect_value(t, sgr(.Bright_White, depth, true), "107")
	}
}

@(test)
test_rgb_sgr :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	c := rgb(30, 144, 255)
	testing.expect_value(t, sgr(c, .True_Color), "38;2;30;144;255")
	testing.expect_value(t, sgr(c, .True_Color, true), "48;2;30;144;255")
	testing.expect_value(t, sgr(c, .Ansi256), "38;5;33") // dodger blue is xterm colour 33
	testing.expect_value(t, sgr(c, .Ansi256, true), "48;5;33")
	r := rgb(255, 20, 20)
	testing.expect_value(t, sgr(r, .Ansi16), "91") // closest palette colour: bright red
	testing.expect_value(t, sgr(r, .Ansi16, true), "101")
}

@(test)
test_color_parse :: proc(t: ^testing.T) {
	for c in ([]struct{ in_: string, want: Color }{
		{"#1e1e2e", RGB{0x1e, 0x1e, 0x2e}},
		{"1E1E2E", RGB{0x1e, 0x1e, 0x2e}},
		{"#fa0", RGB{0xff, 0xaa, 0x00}},
		{"red", Color_Ansi.Red},
		{"Bright-Black", Color_Ansi.Bright_Black},
		{"default", nil},
	}) {
		got, ok := color_parse(c.in_)
		testing.expect(t, ok, c.in_)
		testing.expect_value(t, got, c.want)
	}
	for bad in ([]string{"", "#12", "#12345g", "#1234567", "chartreuse", "fed", "abc"}) {
		_, ok := color_parse(bad)
		testing.expect(t, !ok, bad)
	}
	testing.expect_value(t, hex(0xcba6f7), Color(RGB{0xcb, 0xa6, 0xf7}))
	testing.expect_value(t, color_ansi_name(.Bright_Cyan), "bright-cyan")
}

@(test)
test_degrade_to_256 :: proc(t: ^testing.T) {
	// Cube corners, the grey ramp and a mid grey.
	testing.expect_value(t, rgb_to_ansi256({0, 0, 0}), 16)
	testing.expect_value(t, rgb_to_ansi256({255, 255, 255}), 231)
	testing.expect_value(t, rgb_to_ansi256({255, 0, 0}), 196)
	testing.expect_value(t, rgb_to_ansi256({0, 255, 0}), 46)
	testing.expect_value(t, rgb_to_ansi256({0, 0, 255}), 21)
	testing.expect_value(t, rgb_to_ansi256({128, 128, 128}), 244) // grey ramp is closer than the cube
	testing.expect_value(t, rgb_to_ansi256({8, 8, 8}), 232)
	// Dark theme backgrounds stay dark.
	idx := rgb_to_ansi256({0x1e, 0x1e, 0x2e})
	testing.expect(t, idx >= 232 && idx <= 237 || idx == 234, "dark background mapped to a dark colour")
}

@(test)
test_degrade_to_16 :: proc(t: ^testing.T) {
	testing.expect_value(t, rgb_to_ansi16({0, 0, 0}), Color_Ansi.Black)
	testing.expect_value(t, rgb_to_ansi16({250, 250, 250}), Color_Ansi.Bright_White)
	testing.expect_value(t, rgb_to_ansi16({200, 20, 20}), Color_Ansi.Red)
	testing.expect_value(t, rgb_to_ansi16({20, 200, 20}), Color_Ansi.Green)
	testing.expect_value(t, rgb_to_ansi16({220, 220, 30}), Color_Ansi.Yellow)
	testing.expect_value(t, rgb_to_ansi16({0x28, 0x2a, 0x36}), Color_Ansi.Black) // Dracula background
	for ansi in Color_Ansi { // every palette colour maps to itself
		testing.expect_value(t, rgb_to_ansi16(ANSI_RGB[ansi]), ansi)
	}
}

@(test)
test_render_uses_depth_and_base :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	term := terminal_create(Rect{0, 0, 4, 1})
	defer terminal_free(&term)

	buffer_set(&term.current, 0, 0, 'x', Style{fg = RGB{10, 20, 30}, bg = .Red})
	frame := terminal_render(&term)
	testing.expect(t, strings.contains(frame, "38;2;10;20;30"), frame)
	testing.expect(t, strings.contains(frame, "41"), frame)

	// 256 colours: same cell, indexed colour.
	terminal_set_color_depth(&term, .Ansi256)
	buffer_set(&term.current, 0, 0, 'x', Style{fg = RGB{10, 20, 30}, bg = .Red})
	frame = terminal_render(&term)
	testing.expect(t, strings.contains(frame, "38;5;"), frame)
	testing.expect(t, !strings.contains(frame, "38;2;"), frame)

	// 16 colours.
	terminal_set_color_depth(&term, .Ansi16)
	buffer_set(&term.current, 0, 0, 'x', Style{fg = RGB{10, 20, 30}})
	frame = terminal_render(&term)
	testing.expect(t, !strings.contains(frame, "38;"), frame)
	testing.expect(t, strings.contains(frame, ";30;"), frame) // near black -> palette black

	// The base style fills in unset colours everywhere, including blank cells,
	// and an explicit colour still wins.
	terminal_set_color_depth(&term, .True_Color)
	terminal_set_base(&term, Style{fg = RGB{1, 2, 3}, bg = RGB{4, 5, 6}})
	buffer_set(&term.current, 1, 0, 'y', Style{fg = .Green})
	frame = terminal_render(&term)
	testing.expect(t, strings.contains(frame, "38;2;1;2;3;48;2;4;5;6"), frame) // blank cells: base colours
	testing.expect(t, strings.contains(frame, "32;48;2;4;5;6"), frame) // 'y': own fg, base bg
	cells := strings.count(frame, "\x1b[0")
	testing.expect(t, cells >= 2)

	// Setting the base again repaints everything, even unchanged cells.
	terminal_set_base(&term, Style{bg = RGB{9, 9, 9}})
	frame = terminal_render(&term)
	testing.expect(t, strings.contains(frame, "48;2;9;9;9"), frame)
	testing.expect_value(t, strings.count(frame, "\x1b[1;"), 1) // one cursor jump, then a run of 4 cells
}

@(test)
test_style_patch_with_rgb :: proc(t: ^testing.T) {
	base := Style{fg = RGB{1, 1, 1}, bg = .Blue, mods = {.Bold}}
	patched := style_patch(base, Style{fg = nil, bg = RGB{2, 2, 2}, mods = {.Italic}})
	testing.expect_value(t, patched, Style{fg = RGB{1, 1, 1}, bg = RGB{2, 2, 2}, mods = {.Bold, .Italic}})
	testing.expect_value(t, style_fg(STYLE_DEFAULT, hex(0xff0000)).fg, Color(RGB{255, 0, 0}))
}
