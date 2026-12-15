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
color_ansi_fg :: proc(c: Color) -> int {
	switch c {
	case .Default:        return 39
	case .Black:          return 30
	case .Red:            return 31
	case .Green:          return 32
	case .Yellow:         return 33
	case .Blue:           return 34
	case .Magenta:        return 35
	case .Cyan:           return 36
	case .White:          return 37
	case .Bright_Black:   return 90
	case .Bright_Red:     return 91
	case .Bright_Green:   return 92
	case .Bright_Yellow:  return 93
	case .Bright_Blue:    return 94
	case .Bright_Magenta: return 95
	case .Bright_Cyan:    return 96
	case .Bright_White:   return 97
	}
	return 39
}

// color_ansi_bg returns the ANSI SGR code for a background color.
color_ansi_bg :: proc(c: Color) -> int {
	switch c {
	case .Default:        return 49
	case .Black:          return 40
	case .Red:            return 41
	case .Green:          return 42
	case .Yellow:         return 43
	case .Blue:           return 44
	case .Magenta:        return 45
	case .Cyan:           return 46
	case .White:          return 47
	case .Bright_Black:   return 100
	case .Bright_Red:     return 101
	case .Bright_Green:   return 102
	case .Bright_Yellow:  return 103
	case .Bright_Blue:    return 104
	case .Bright_Magenta: return 105
	case .Bright_Cyan:    return 106
	case .Bright_White:   return 107
	}
	return 49
}
