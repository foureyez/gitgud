package tui

import "core:strings"

// Color_Ansi is one of the 16 terminal palette colours. What they look like
// depends on the user's terminal theme; use RGB for exact colours.
Color_Ansi :: enum u8 {
	Black,
	Red,
	Green,
	Yellow,
	Blue,
	Magenta,
	Cyan,
	White,
	Bright_Black,
	Bright_Red,
	Bright_Green,
	Bright_Yellow,
	Bright_Blue,
	Bright_Magenta,
	Bright_Cyan,
	Bright_White,
}

// RGB is a 24-bit colour. Terminals without true-colour support get the
// nearest palette colour instead (see Color_Depth).
RGB :: struct {
	r, g, b: u8,
}

// Color is nil (the terminal's default colour), one of the 16 palette colours
// or an RGB value. Enum literals work directly: `Style{fg = .Cyan}`.
Color :: union {
	Color_Ansi,
	RGB,
}

Modifier :: enum u8 {
	Bold,
	Dim,
	Italic,
	Underline,
	Blink,
	Reverse,
	Hidden,
}

Modifiers :: bit_set[Modifier]

Style :: struct {
	fg:   Color,
	bg:   Color,
	mods: Modifiers,
}

STYLE_DEFAULT :: Style{}

// rgb builds an RGB colour.
rgb :: proc "contextless" (r, g, b: u8) -> Color {
	return RGB{r, g, b}
}

// hex builds an RGB colour from 0xRRGGBB.
hex :: proc "contextless" (v: u32) -> Color {
	return RGB{u8(v >> 16), u8(v >> 8), u8(v)}
}

// color_parse reads "#rrggbb", "rrggbb", "#rgb" (with the #), a palette name ("red",
// "bright-black") or "default" (nil).
color_parse :: proc(text: string) -> (c: Color, ok: bool) {
	s := strings.trim_space(text)
	if strings.equal_fold(s, "default") || s == "" { return nil, s != "" }

	for name in Color_Ansi { // palette names first: "red" must not be read as a 3-digit hex colour
		if strings.equal_fold(s, color_ansi_name(name)) { return name, true }
	}

	digits := s[1:] if s[0] == '#' else s
	short_form := s[0] == '#' && len(digits) == 3 // "#rgb" needs the '#', "rrggbb" does not
	if len(digits) == 6 || short_form {
		v: u32
		for ch in transmute([]u8)digits {
			d: u32
			switch ch {
			case '0' ..= '9': d = u32(ch - '0')
			case 'a' ..= 'f': d = u32(ch - 'a') + 10
			case 'A' ..= 'F': d = u32(ch - 'A') + 10
			case: d = 99
			}
			if d > 15 { return nil, false }
			v = v << 4 | d
		}
		if short_form { v = (v >> 8 & 0xf) * 0x110000 + (v >> 4 & 0xf) * 0x1100 + (v & 0xf) * 0x11 }
		return hex(v), true
	}
	return nil, false
}

// color_ansi_name is the config spelling of a palette colour: "bright-black".
color_ansi_name :: proc(c: Color_Ansi) -> string {
	switch c {
	case .Black: return "black"
	case .Red: return "red"
	case .Green: return "green"
	case .Yellow: return "yellow"
	case .Blue: return "blue"
	case .Magenta: return "magenta"
	case .Cyan: return "cyan"
	case .White: return "white"
	case .Bright_Black: return "bright-black"
	case .Bright_Red: return "bright-red"
	case .Bright_Green: return "bright-green"
	case .Bright_Yellow: return "bright-yellow"
	case .Bright_Blue: return "bright-blue"
	case .Bright_Magenta: return "bright-magenta"
	case .Bright_Cyan: return "bright-cyan"
	case .Bright_White: return "bright-white"
	}
	return ""
}

style_fg :: proc(s: Style, c: Color) -> Style {
	r := s
	r.fg = c
	return r
}

style_bg :: proc(s: Style, c: Color) -> Style {
	r := s
	r.bg = c
	return r
}

style_bold :: proc(s: Style) -> Style {
	r := s
	r.mods += {.Bold}
	return r
}

style_dim :: proc(s: Style) -> Style {
	r := s
	r.mods += {.Dim}
	return r
}

style_italic :: proc(s: Style) -> Style {
	r := s
	r.mods += {.Italic}
	return r
}

style_underline :: proc(s: Style) -> Style {
	r := s
	r.mods += {.Underline}
	return r
}

style_reverse :: proc(s: Style) -> Style {
	r := s
	r.mods += {.Reverse}
	return r
}

// style_patch merges non-default fields from `patch` onto `base`.
// Use this for theming: a widget can apply a user-supplied style on top of its default.
style_patch :: proc(base, patch: Style) -> Style {
	r := base
	if patch.fg != nil do r.fg = patch.fg
	if patch.bg != nil do r.bg = patch.bg
	r.mods += patch.mods
	return r
}

// ── Colour depth ─────────────────────────────────────────────────────────────

// Color_Depth is how many colours the terminal can show. RGB colours are
// converted to fit when the terminal is not true-colour.
Color_Depth :: enum {
	Ansi16,
	Ansi256,
	True_Color,
}

// color_depth_detect guesses the depth from the environment: COLORTERM
// (truecolor / 24bit) means 24-bit, a TERM ending in "256color" means 256,
// anything else 16. Windows consoles with VT support are treated as 24-bit.
color_depth_detect :: proc() -> Color_Depth {
	return _color_depth_detect()
}

@(private, rodata)
ANSI_RGB := [Color_Ansi]RGB {
	.Black          = {0, 0, 0},
	.Red            = {205, 0, 0},
	.Green          = {0, 205, 0},
	.Yellow         = {205, 205, 0},
	.Blue           = {0, 0, 238},
	.Magenta        = {205, 0, 205},
	.Cyan           = {0, 205, 205},
	.White          = {229, 229, 229},
	.Bright_Black   = {127, 127, 127},
	.Bright_Red     = {255, 0, 0},
	.Bright_Green   = {0, 255, 0},
	.Bright_Yellow  = {255, 255, 0},
	.Bright_Blue    = {92, 92, 255},
	.Bright_Magenta = {255, 0, 255},
	.Bright_Cyan    = {0, 255, 255},
	.Bright_White   = {255, 255, 255},
}

@(private, rodata)
CUBE_LEVELS := [6]int{0, 95, 135, 175, 215, 255}

@(private)
color_distance :: proc "contextless" (a, b: RGB) -> int {
	// Weighted so green differences count most, as the eye does.
	dr, dg, db := int(a.r) - int(b.r), int(a.g) - int(b.g), int(a.b) - int(b.b)
	return 30 * dr * dr + 59 * dg * dg + 11 * db * db
}

// rgb_to_ansi16 returns the palette colour closest to c.
rgb_to_ansi16 :: proc(c: RGB) -> Color_Ansi {
	best, best_d := Color_Ansi.Black, max(int)
	for ansi in Color_Ansi {
		if d := color_distance(c, ANSI_RGB[ansi]); d < best_d { best, best_d = ansi, d }
	}
	return best
}

// rgb_to_ansi256 returns the xterm 256-colour index closest to c: the 6x6x6
// cube (16-231) or the grey ramp (232-255), whichever is nearer.
rgb_to_ansi256 :: proc(c: RGB) -> u8 {
	nearest_level :: proc(v: u8) -> int {
		best, best_d := 0, max(int)
		for lvl, i in CUBE_LEVELS {
			d := abs(int(v) - lvl)
			if d < best_d { best, best_d = i, d }
		}
		return best
	}
	ri, gi, bi := nearest_level(c.r), nearest_level(c.g), nearest_level(c.b)
	cube := RGB{u8(CUBE_LEVELS[ri]), u8(CUBE_LEVELS[gi]), u8(CUBE_LEVELS[bi])}
	cube_index := 16 + 36 * ri + 6 * gi + bi

	// Grey ramp: 24 steps from 8 to 238.
	avg := (int(c.r) + int(c.g) + int(c.b)) / 3
	step := clamp((avg - 8 + 5) / 10, 0, 23)
	grey_level := u8(8 + 10 * step)
	grey := RGB{grey_level, grey_level, grey_level}

	if color_distance(c, grey) < color_distance(c, cube) { return u8(232 + step) }
	return u8(cube_index)
}

// color_resolve converts a colour to what a terminal of the given depth can
// show; palette colours and nil are never changed.
color_resolve :: proc(c: Color, depth: Color_Depth) -> Color {
	value, is_rgb := c.(RGB)
	if !is_rgb || depth == .True_Color { return c }
	if depth == .Ansi16 { return rgb_to_ansi16(value) }
	return c // 256-colour output is produced by write_color_sgr
}

// write_color_sgr appends the SGR parameters (without ESC[ / m) that select
// `c` as foreground or background, converting RGB to the terminal's depth.
write_color_sgr :: proc(sb: ^strings.Builder, c: Color, depth: Color_Depth, background: bool) {
	base := 40 if background else 30
	switch v in color_resolve(c, depth) {
	case nil:
		strings.write_int(sb, base + 9)
	case Color_Ansi:
		if v <= .White {
			strings.write_int(sb, base + int(v))
		} else {
			strings.write_int(sb, base + 60 + int(v) - int(Color_Ansi.Bright_Black))
		}
	case RGB:
		if depth == .Ansi256 {
			strings.write_string(sb, "48;5;" if background else "38;5;")
			strings.write_int(sb, int(rgb_to_ansi256(v)))
		} else {
			strings.write_string(sb, "48;2;" if background else "38;2;")
			strings.write_int(sb, int(v.r))
			strings.write_byte(sb, ';')
			strings.write_int(sb, int(v.g))
			strings.write_byte(sb, ';')
			strings.write_int(sb, int(v.b))
		}
	}
}

// color_equal compares two colours without the generic union comparison,
// which is slow in the renderer's per-cell diff loop.
color_equal :: #force_inline proc "contextless" (a, b: Color) -> bool {
	switch av in a {
	case nil: return b == nil
	case Color_Ansi:
		bv, ok := b.(Color_Ansi)
		return ok && av == bv
	case RGB:
		bv, ok := b.(RGB)
		return ok && av == bv
	}
	return false
}

style_equal :: #force_inline proc "contextless" (a, b: Style) -> bool {
	return a.mods == b.mods && color_equal(a.fg, b.fg) && color_equal(a.bg, b.bg)
}

// ── Style interning ──────────────────────────────────────────────────────────

// Style_Id names an interned Style. Cells store this 16-bit id instead of the
// 9-byte Style, which keeps a Cell at 8 bytes: the frame diff scans two whole
// buffers per frame, so cell size is what decides how fast it is.
Style_Id :: distinct u16

STYLE_ID_DEFAULT :: Style_Id(0)

@(private)
STYLE_SLOTS :: 8192 // hash slots; a program uses a few dozen distinct styles

// Style_Table holds every distinct Style seen by the buffers that share it.
// Id 0 is always the default style.
Style_Table :: struct {
	styles:     [dynamic]Style,
	slots:      [STYLE_SLOTS]u16, // open addressing: id + 1, 0 = empty
	last_style: Style, // one-entry cache: runs of cells share a style
	last_id:    Style_Id,
	overflowed: bool,
}

style_table_init :: proc(t: ^Style_Table, allocator := context.allocator) {
	t.styles = make([dynamic]Style, 0, 64, allocator)
	for &s in t.slots { s = 0 }
	t.last_style, t.last_id, t.overflowed = {}, 0, false
	append(&t.styles, STYLE_DEFAULT)
	t.slots[style_hash(STYLE_DEFAULT) & (STYLE_SLOTS - 1)] = 1
}

style_table_destroy :: proc(t: ^Style_Table) {
	delete(t.styles)
	t.styles = nil
}

@(private)
color_hash :: #force_inline proc "contextless" (c: Color) -> u32 {
	switch v in c {
	case nil: return 0
	case Color_Ansi: return 0x100 | u32(v)
	case RGB: return 0x1000000 | u32(v.r) << 16 | u32(v.g) << 8 | u32(v.b)
	}
	return 0
}

@(private)
style_hash :: #force_inline proc "contextless" (s: Style) -> u32 {
	h := u32(transmute(u8)s.mods) * 0x9E3779B1
	h ~= color_hash(s.fg) * 0x85EBCA6B
	h ~= color_hash(s.bg) * 0xC2B2AE35
	return h ~ (h >> 15)
}

// style_intern returns the id of `s`, adding it to the table the first time.
// If the table is ever full (it holds 4096 styles) further new styles fall
// back to the default style rather than failing.
style_intern :: proc(t: ^Style_Table, s: Style) -> Style_Id {
	if style_equal(s, t.last_style) { return t.last_id }
	idx := style_hash(s) & (STYLE_SLOTS - 1)
	for {
		slot := t.slots[idx]
		if slot == 0 { break }
		if style_equal(t.styles[slot - 1], s) {
			t.last_style, t.last_id = s, Style_Id(slot - 1)
			return t.last_id
		}
		idx = (idx + 1) & (STYLE_SLOTS - 1)
	}
	if len(t.styles) >= STYLE_SLOTS / 2 {
		t.overflowed = true
		return STYLE_ID_DEFAULT
	}
	append(&t.styles, s)
	id := Style_Id(len(t.styles) - 1)
	t.slots[idx] = u16(id) + 1
	t.last_style, t.last_id = s, id
	return id
}

// style_lookup resolves an id back to its Style.
style_lookup :: #force_inline proc "contextless" (t: ^Style_Table, id: Style_Id) -> Style {
	return t.styles[id]
}
