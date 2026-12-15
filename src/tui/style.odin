package tui

Color :: enum u8 {
	Default,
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
	if patch.fg != .Default do r.fg = patch.fg
	if patch.bg != .Default do r.bg = patch.bg
	r.mods += patch.mods
	return r
}

// color_ansi_fg returns the ANSI SGR code for a foreground color.
// Black…White map to 30–37, Bright_Black…Bright_White to 90–97.
color_ansi_fg :: proc(c: Color) -> int {
	switch c {
	case .Default:
		return 39
	case .Black ..= .White:
		return 30 + int(c - .Black)
	case .Bright_Black ..= .Bright_White:
		return 90 + int(c - .Bright_Black)
	}
	return 39
}

// color_ansi_bg returns the ANSI SGR code for a background color (fg + 10).
color_ansi_bg :: proc(c: Color) -> int {
	return color_ansi_fg(c) + 10
}
