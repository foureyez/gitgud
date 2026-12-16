package app

import "core:fmt"
import "core:strings"

import "../tui"

// Theme is a colour palette. Every colour the UI uses is derived from these
// roles (see theme_styles), so adding a theme is just adding a table entry.
//
// The palettes are the published ones of the well-known editor / terminal
// themes (Catppuccin, Dracula, Nord, Gruvbox, ...), as RGB. On terminals that
// cannot show 24-bit colour the tui library converts them to the nearest
// 256- or 16-colour value.
Theme :: struct {
	name:      string, // config spelling: lower case, dashes
	dark:      bool,
	fg:        tui.Color, // text; nil = the terminal's own
	bg:        tui.Color, // background; nil = the terminal's own
	selection: tui.Color, // background of the selected row; nil = reverse video
	accent:    tui.Color, // focused border, titles, activity
	dim:       tui.Color, // borders, hints, secondary text
	red:       tui.Color,
	green:     tui.Color,
	yellow:    tui.Color,
	orange:    tui.Color, // changed files
	blue:      tui.Color,
	magenta:   tui.Color,
	cyan:      tui.Color,
}

// Styles is every style the UI draws with. Build it from a theme with
// theme_styles; the running app keeps the result in `S`.
Styles :: struct {
	header, border, title, status, key, section:                   tui.Style,
	staged, changed, untracked:                                    tui.Style,
	diff_add, diff_rem, diff_hdr, diff_meta, diff_hunk:            tui.Style,
	commit, commit_row, branch_current, remote, conflict:          tui.Style,
	selection, activity:                                           tui.Style,
	accent: tui.Color, // focused-border colour
}

// S is the active style set. It is written once at startup (theme_apply) and
// only read afterwards.
S := theme_styles(&THEMES[0])

// theme_styles maps a theme's palette onto the UI's style roles.
theme_styles :: proc "contextless" (t: ^Theme) -> Styles {
	s: Styles
	// The plain theme leaves text colour to the terminal; its headers use a bright white.
	s.header = {fg = t.fg if t.fg != nil else tui.Color(.Bright_White), mods = {.Bold}}
	s.border = {fg = t.dim}
	s.title = {fg = t.accent, mods = {.Bold}}
	s.status = {fg = t.dim}
	s.key = {fg = t.yellow, mods = {.Bold}}
	s.section = {fg = t.blue, mods = {.Bold}}
	s.staged = {fg = t.green}
	s.changed = {fg = t.orange}
	s.untracked = {fg = t.red}
	s.diff_add = {fg = t.green}
	s.diff_rem = {fg = t.red}
	s.diff_hdr = {fg = t.cyan, mods = {.Bold}}
	s.diff_meta = {fg = t.dim}
	s.diff_hunk = {fg = t.cyan}
	s.commit = {fg = t.yellow, mods = {.Bold}}
	s.commit_row = {fg = t.cyan}
	s.branch_current = {fg = t.green, mods = {.Bold}}
	s.remote = {fg = t.magenta}
	s.conflict = {fg = t.red, mods = {.Bold}}
	s.activity = {fg = t.accent, mods = {.Bold}}
	s.selection = {bg = t.selection, mods = {.Bold}} if t.selection != nil else {mods = {.Reverse}}
	s.accent = t.accent
	return s
}

// theme_base is the colour pair given to every cell that sets none: the
// theme's text colour on its background.
theme_base :: proc(t: ^Theme) -> tui.Style {
	return {fg = t.fg, bg = t.bg}
}

// theme_apply makes `t` the active theme. Call it before anything is drawn.
theme_apply :: proc(t: ^Theme) {
	S = theme_styles(t)
}

// theme_normalize makes "Catppuccin_Mocha" and "catppuccin mocha" match
// "catppuccin-mocha".
@(private = "file")
theme_normalize :: proc(name: string) -> string {
	s := strings.to_lower(strings.trim_space(name), context.temp_allocator)
	b := transmute([]u8)s
	for &c in b {
		if c == '_' || c == ' ' { c = '-' }
	}
	return s
}

@(private = "file")
THEME_ALIASES := [?][2]string {
	{"catppuccin", "catppuccin-mocha"},
	{"gruvbox", "gruvbox-dark"},
	{"gruvbox-hard", "gruvbox-dark-hard"},
	{"gruvboxhard", "gruvbox-dark-hard"},
	{"solarized", "solarized-dark"},
	{"tokyonight", "tokyo-night"},
	{"onedark", "one-dark"},
	{"rosepine", "rose-pine"},
	{"rosepine-moon", "rose-pine-moon"},
	{"rosepine-dawn", "rose-pine-dawn"},
	{"everforest", "everforest-dark"},
	{"plain", "default"},
	{"terminal", "default"},
}

// theme_find looks a theme up by name (case-insensitive, `_` and spaces count
// as dashes; a few short aliases such as "catppuccin" and "gruvbox" work too).
theme_find :: proc(name: string) -> (index: int, ok: bool) {
	want := theme_normalize(name)
	for alias in THEME_ALIASES {
		if want == alias[0] { want = alias[1] }
	}
	for t, i in THEMES {
		if t.name == want { return i, true }
	}
	return 0, false
}

// theme_names lists the theme names for messages: "default, catppuccin-mocha, ...".
theme_names :: proc(allocator := context.temp_allocator) -> string {
	sb := strings.builder_make(allocator)
	for t, i in THEMES {
		if i > 0 { strings.write_string(&sb, ", ") }
		strings.write_string(&sb, t.name)
	}
	return strings.to_string(sb)
}

// print_themes implements `gitgud --themes`: every theme with a swatch of its
// palette drawn in true colour, so a theme can be picked without trying it.
print_themes :: proc() {
	fmt.println("Themes (set `theme = <name>` in the config file):")
	fmt.println()
	for t in THEMES {
		kind := "dark " if t.dark else "light"
		fmt.printf("  %-22s %s  ", t.name, kind)
		for c in ([]tui.Color{t.red, t.orange, t.yellow, t.green, t.cyan, t.blue, t.magenta}) {
			rgb, ok := c.(tui.RGB)
			if ok {
				fmt.printf("\x1b[48;2;%d;%d;%dm  \x1b[0m", rgb.r, rgb.g, rgb.b)
			} else if ansi, is_ansi := c.(tui.Color_Ansi); is_ansi {
				fmt.printf("\x1b[%dm  \x1b[0m", 40 + int(ansi) if ansi <= .White else 100 + int(ansi) - int(tui.Color_Ansi.Bright_Black))
			}
		}
		fmt.println()
	}
	fmt.println()
	fmt.println("`default` uses your terminal's own colours; the others set their own background.")
}

// THEMES is the built-in list. Index 0 is the default and must stay "default".
// Palettes follow each theme's published colours.
THEMES := [?]Theme {
	{
		name = "default",
		dark = true,
		accent = .Cyan,
		dim = .Bright_Black,
		red = .Red,
		green = .Green,
		yellow = .Yellow,
		orange = .Yellow,
		blue = .Blue,
		magenta = .Magenta,
		cyan = .Cyan,
	},
	// ── Catppuccin (https://catppuccin.com)
	{
		name = "catppuccin-mocha", dark = true,
		fg = tui.RGB{0xcd, 0xd6, 0xf4}, bg = tui.RGB{0x1e, 0x1e, 0x2e}, selection = tui.RGB{0x45, 0x47, 0x5a},
		accent = tui.RGB{0xb4, 0xbe, 0xfe}, dim = tui.RGB{0x7f, 0x84, 0x9c},
		red = tui.RGB{0xf3, 0x8b, 0xa8}, green = tui.RGB{0xa6, 0xe3, 0xa1}, yellow = tui.RGB{0xf9, 0xe2, 0xaf},
		orange = tui.RGB{0xfa, 0xb3, 0x87}, blue = tui.RGB{0x89, 0xb4, 0xfa}, magenta = tui.RGB{0xcb, 0xa6, 0xf7},
		cyan = tui.RGB{0x89, 0xdc, 0xeb},
	},
	{
		name = "catppuccin-macchiato", dark = true,
		fg = tui.RGB{0xca, 0xd3, 0xf5}, bg = tui.RGB{0x24, 0x27, 0x3a}, selection = tui.RGB{0x49, 0x4d, 0x64},
		accent = tui.RGB{0xb7, 0xbd, 0xf8}, dim = tui.RGB{0x80, 0x87, 0xa2},
		red = tui.RGB{0xed, 0x87, 0x96}, green = tui.RGB{0xa6, 0xda, 0x95}, yellow = tui.RGB{0xee, 0xd4, 0x9f},
		orange = tui.RGB{0xf5, 0xa9, 0x7f}, blue = tui.RGB{0x8a, 0xad, 0xf4}, magenta = tui.RGB{0xc6, 0xa0, 0xf6},
		cyan = tui.RGB{0x91, 0xd7, 0xe3},
	},
	{
		name = "catppuccin-frappe", dark = true,
		fg = tui.RGB{0xc6, 0xd0, 0xf5}, bg = tui.RGB{0x30, 0x34, 0x46}, selection = tui.RGB{0x51, 0x57, 0x6d},
		accent = tui.RGB{0xba, 0xbb, 0xf1}, dim = tui.RGB{0x83, 0x8b, 0xa7},
		red = tui.RGB{0xe7, 0x82, 0x84}, green = tui.RGB{0xa6, 0xd1, 0x89}, yellow = tui.RGB{0xe5, 0xc8, 0x90},
		orange = tui.RGB{0xef, 0x9f, 0x76}, blue = tui.RGB{0x8c, 0xaa, 0xee}, magenta = tui.RGB{0xca, 0x9e, 0xe6},
		cyan = tui.RGB{0x99, 0xd1, 0xdb},
	},
	{
		name = "catppuccin-latte", dark = false,
		fg = tui.RGB{0x4c, 0x4f, 0x69}, bg = tui.RGB{0xef, 0xf1, 0xf5}, selection = tui.RGB{0xbc, 0xc0, 0xcc},
		accent = tui.RGB{0x72, 0x87, 0xfd}, dim = tui.RGB{0x8c, 0x8f, 0xa1},
		red = tui.RGB{0xd2, 0x0f, 0x39}, green = tui.RGB{0x40, 0xa0, 0x2b}, yellow = tui.RGB{0xdf, 0x8e, 0x1d},
		orange = tui.RGB{0xfe, 0x64, 0x0b}, blue = tui.RGB{0x1e, 0x66, 0xf5}, magenta = tui.RGB{0x88, 0x39, 0xef},
		cyan = tui.RGB{0x04, 0xa5, 0xe5},
	},
	// ── Dracula (https://draculatheme.com)
	{
		name = "dracula", dark = true,
		fg = tui.RGB{0xf8, 0xf8, 0xf2}, bg = tui.RGB{0x28, 0x2a, 0x36}, selection = tui.RGB{0x44, 0x47, 0x5a},
		accent = tui.RGB{0xbd, 0x93, 0xf9}, dim = tui.RGB{0x62, 0x72, 0xa4},
		red = tui.RGB{0xff, 0x55, 0x55}, green = tui.RGB{0x50, 0xfa, 0x7b}, yellow = tui.RGB{0xf1, 0xfa, 0x8c},
		orange = tui.RGB{0xff, 0xb8, 0x6c}, blue = tui.RGB{0xbd, 0x93, 0xf9}, magenta = tui.RGB{0xff, 0x79, 0xc6},
		cyan = tui.RGB{0x8b, 0xe9, 0xfd},
	},
	// ── Nord (https://www.nordtheme.com)
	{
		name = "nord", dark = true,
		fg = tui.RGB{0xd8, 0xde, 0xe9}, bg = tui.RGB{0x2e, 0x34, 0x40}, selection = tui.RGB{0x43, 0x4c, 0x5e},
		accent = tui.RGB{0x88, 0xc0, 0xd0}, dim = tui.RGB{0x61, 0x6e, 0x88},
		red = tui.RGB{0xbf, 0x61, 0x6a}, green = tui.RGB{0xa3, 0xbe, 0x8c}, yellow = tui.RGB{0xeb, 0xcb, 0x8b},
		orange = tui.RGB{0xd0, 0x87, 0x70}, blue = tui.RGB{0x81, 0xa1, 0xc1}, magenta = tui.RGB{0xb4, 0x8e, 0xad},
		cyan = tui.RGB{0x8f, 0xbc, 0xbb},
	},
	// ── Gruvbox (https://github.com/morhetz/gruvbox)
	{
		name = "gruvbox-dark", dark = true,
		fg = tui.RGB{0xeb, 0xdb, 0xb2}, bg = tui.RGB{0x28, 0x28, 0x28}, selection = tui.RGB{0x50, 0x49, 0x45},
		accent = tui.RGB{0x8e, 0xc0, 0x7c}, dim = tui.RGB{0x92, 0x83, 0x74},
		red = tui.RGB{0xfb, 0x49, 0x34}, green = tui.RGB{0xb8, 0xbb, 0x26}, yellow = tui.RGB{0xfa, 0xbd, 0x2f},
		orange = tui.RGB{0xfe, 0x80, 0x19}, blue = tui.RGB{0x83, 0xa5, 0x98}, magenta = tui.RGB{0xd3, 0x86, 0x9b},
		cyan = tui.RGB{0x8e, 0xc0, 0x7c},
	},
	{ // the "hard" contrast: the same colours on bg0_hard
		name = "gruvbox-dark-hard", dark = true,
		fg = tui.RGB{0xeb, 0xdb, 0xb2}, bg = tui.RGB{0x1d, 0x20, 0x21}, selection = tui.RGB{0x50, 0x49, 0x45},
		accent = tui.RGB{0x8e, 0xc0, 0x7c}, dim = tui.RGB{0x92, 0x83, 0x74},
		red = tui.RGB{0xfb, 0x49, 0x34}, green = tui.RGB{0xb8, 0xbb, 0x26}, yellow = tui.RGB{0xfa, 0xbd, 0x2f},
		orange = tui.RGB{0xfe, 0x80, 0x19}, blue = tui.RGB{0x83, 0xa5, 0x98}, magenta = tui.RGB{0xd3, 0x86, 0x9b},
		cyan = tui.RGB{0x8e, 0xc0, 0x7c},
	},
	{
		name = "gruvbox-light", dark = false,
		fg = tui.RGB{0x3c, 0x38, 0x36}, bg = tui.RGB{0xfb, 0xf1, 0xc7}, selection = tui.RGB{0xd5, 0xc4, 0xa1},
		accent = tui.RGB{0x42, 0x7b, 0x58}, dim = tui.RGB{0x7c, 0x6f, 0x64},
		red = tui.RGB{0x9d, 0x00, 0x06}, green = tui.RGB{0x79, 0x74, 0x0e}, yellow = tui.RGB{0xb5, 0x76, 0x14},
		orange = tui.RGB{0xaf, 0x3a, 0x03}, blue = tui.RGB{0x07, 0x66, 0x78}, magenta = tui.RGB{0x8f, 0x3f, 0x71},
		cyan = tui.RGB{0x42, 0x7b, 0x58},
	},
	{
		name = "gruvbox-light-hard", dark = false,
		fg = tui.RGB{0x3c, 0x38, 0x36}, bg = tui.RGB{0xf9, 0xf5, 0xd7}, selection = tui.RGB{0xd5, 0xc4, 0xa1},
		accent = tui.RGB{0x42, 0x7b, 0x58}, dim = tui.RGB{0x7c, 0x6f, 0x64},
		red = tui.RGB{0x9d, 0x00, 0x06}, green = tui.RGB{0x79, 0x74, 0x0e}, yellow = tui.RGB{0xb5, 0x76, 0x14},
		orange = tui.RGB{0xaf, 0x3a, 0x03}, blue = tui.RGB{0x07, 0x66, 0x78}, magenta = tui.RGB{0x8f, 0x3f, 0x71},
		cyan = tui.RGB{0x42, 0x7b, 0x58},
	},
	// ── Tokyo Night (https://github.com/folke/tokyonight.nvim, "night")
	{
		name = "tokyo-night", dark = true,
		fg = tui.RGB{0xc0, 0xca, 0xf5}, bg = tui.RGB{0x1a, 0x1b, 0x26}, selection = tui.RGB{0x28, 0x34, 0x57},
		accent = tui.RGB{0x7a, 0xa2, 0xf7}, dim = tui.RGB{0x73, 0x7a, 0xa2},
		red = tui.RGB{0xf7, 0x76, 0x8e}, green = tui.RGB{0x9e, 0xce, 0x6a}, yellow = tui.RGB{0xe0, 0xaf, 0x68},
		orange = tui.RGB{0xff, 0x9e, 0x64}, blue = tui.RGB{0x7a, 0xa2, 0xf7}, magenta = tui.RGB{0xbb, 0x9a, 0xf7},
		cyan = tui.RGB{0x7d, 0xcf, 0xff},
	},
	// ── Solarized (https://ethanschoonover.com/solarized)
	{
		name = "solarized-dark", dark = true,
		fg = tui.RGB{0x83, 0x94, 0x96}, bg = tui.RGB{0x00, 0x2b, 0x36}, selection = tui.RGB{0x07, 0x36, 0x42},
		accent = tui.RGB{0x26, 0x8b, 0xd2}, dim = tui.RGB{0x58, 0x6e, 0x75},
		red = tui.RGB{0xdc, 0x32, 0x2f}, green = tui.RGB{0x85, 0x99, 0x00}, yellow = tui.RGB{0xb5, 0x89, 0x00},
		orange = tui.RGB{0xcb, 0x4b, 0x16}, blue = tui.RGB{0x26, 0x8b, 0xd2}, magenta = tui.RGB{0xd3, 0x36, 0x82},
		cyan = tui.RGB{0x2a, 0xa1, 0x98},
	},
	{
		name = "solarized-light", dark = false,
		fg = tui.RGB{0x65, 0x7b, 0x83}, bg = tui.RGB{0xfd, 0xf6, 0xe3}, selection = tui.RGB{0xee, 0xe8, 0xd5},
		accent = tui.RGB{0x26, 0x8b, 0xd2}, dim = tui.RGB{0x93, 0xa1, 0xa1},
		red = tui.RGB{0xdc, 0x32, 0x2f}, green = tui.RGB{0x85, 0x99, 0x00}, yellow = tui.RGB{0xb5, 0x89, 0x00},
		orange = tui.RGB{0xcb, 0x4b, 0x16}, blue = tui.RGB{0x26, 0x8b, 0xd2}, magenta = tui.RGB{0xd3, 0x36, 0x82},
		cyan = tui.RGB{0x2a, 0xa1, 0x98},
	},
	// ── One Dark (Atom, https://github.com/joshdick/onedark.vim)
	{
		name = "one-dark", dark = true,
		fg = tui.RGB{0xab, 0xb2, 0xbf}, bg = tui.RGB{0x28, 0x2c, 0x34}, selection = tui.RGB{0x3e, 0x44, 0x52},
		accent = tui.RGB{0x61, 0xaf, 0xef}, dim = tui.RGB{0x7f, 0x84, 0x8e},
		red = tui.RGB{0xe0, 0x6c, 0x75}, green = tui.RGB{0x98, 0xc3, 0x79}, yellow = tui.RGB{0xe5, 0xc0, 0x7b},
		orange = tui.RGB{0xd1, 0x9a, 0x66}, blue = tui.RGB{0x61, 0xaf, 0xef}, magenta = tui.RGB{0xc6, 0x78, 0xdd},
		cyan = tui.RGB{0x56, 0xb6, 0xc2},
	},
	// ── Monokai
	{
		name = "monokai", dark = true,
		fg = tui.RGB{0xf8, 0xf8, 0xf2}, bg = tui.RGB{0x27, 0x28, 0x22}, selection = tui.RGB{0x49, 0x48, 0x3e},
		accent = tui.RGB{0x66, 0xd9, 0xef}, dim = tui.RGB{0x75, 0x71, 0x5e},
		red = tui.RGB{0xf9, 0x26, 0x72}, green = tui.RGB{0xa6, 0xe2, 0x2e}, yellow = tui.RGB{0xe6, 0xdb, 0x74},
		orange = tui.RGB{0xfd, 0x97, 0x1f}, blue = tui.RGB{0x66, 0xd9, 0xef}, magenta = tui.RGB{0xae, 0x81, 0xff},
		cyan = tui.RGB{0x66, 0xd9, 0xef},
	},
	// ── Rosé Pine (https://rosepinetheme.com)
	{
		name = "rose-pine", dark = true,
		fg = tui.RGB{0xe0, 0xde, 0xf4}, bg = tui.RGB{0x19, 0x17, 0x24}, selection = tui.RGB{0x40, 0x3d, 0x52},
		accent = tui.RGB{0xc4, 0xa7, 0xe7}, dim = tui.RGB{0x90, 0x8c, 0xaa},
		red = tui.RGB{0xeb, 0x6f, 0x92}, green = tui.RGB{0x9c, 0xcf, 0xd8}, yellow = tui.RGB{0xf6, 0xc1, 0x77},
		orange = tui.RGB{0xeb, 0xbc, 0xba}, blue = tui.RGB{0x31, 0x74, 0x8f}, magenta = tui.RGB{0xc4, 0xa7, 0xe7},
		cyan = tui.RGB{0x31, 0x74, 0x8f},
	},
	{
		name = "rose-pine-moon", dark = true,
		fg = tui.RGB{0xe0, 0xde, 0xf4}, bg = tui.RGB{0x23, 0x21, 0x36}, selection = tui.RGB{0x44, 0x41, 0x5a},
		accent = tui.RGB{0xc4, 0xa7, 0xe7}, dim = tui.RGB{0x90, 0x8c, 0xaa},
		red = tui.RGB{0xeb, 0x6f, 0x92}, green = tui.RGB{0x9c, 0xcf, 0xd8}, yellow = tui.RGB{0xf6, 0xc1, 0x77},
		orange = tui.RGB{0xea, 0x9a, 0x97}, blue = tui.RGB{0x3e, 0x8f, 0xb0}, magenta = tui.RGB{0xc4, 0xa7, 0xe7},
		cyan = tui.RGB{0x3e, 0x8f, 0xb0},
	},
	{
		name = "rose-pine-dawn", dark = false,
		fg = tui.RGB{0x46, 0x42, 0x61}, bg = tui.RGB{0xfa, 0xf4, 0xed}, selection = tui.RGB{0xdf, 0xda, 0xd9},
		accent = tui.RGB{0x90, 0x7a, 0xa9}, dim = tui.RGB{0x79, 0x75, 0x93},
		red = tui.RGB{0xb4, 0x63, 0x7a}, green = tui.RGB{0x56, 0x94, 0x9f}, yellow = tui.RGB{0xea, 0x9d, 0x34},
		orange = tui.RGB{0xd7, 0x82, 0x7e}, blue = tui.RGB{0x28, 0x69, 0x83}, magenta = tui.RGB{0x90, 0x7a, 0xa9},
		cyan = tui.RGB{0x28, 0x69, 0x83},
	},
	// ── Kanagawa (https://github.com/rebelot/kanagawa.nvim, "wave")
	{
		name = "kanagawa", dark = true,
		fg = tui.RGB{0xdc, 0xd7, 0xba}, bg = tui.RGB{0x1f, 0x1f, 0x28}, selection = tui.RGB{0x2d, 0x4f, 0x67},
		accent = tui.RGB{0x7e, 0x9c, 0xd8}, dim = tui.RGB{0x72, 0x71, 0x69},
		red = tui.RGB{0xe4, 0x68, 0x76}, green = tui.RGB{0x98, 0xbb, 0x6c}, yellow = tui.RGB{0xe6, 0xc3, 0x84},
		orange = tui.RGB{0xff, 0xa0, 0x66}, blue = tui.RGB{0x7e, 0x9c, 0xd8}, magenta = tui.RGB{0x95, 0x7f, 0xb8},
		cyan = tui.RGB{0x7a, 0xa8, 0x9f},
	},
	// ── Everforest (https://github.com/sainnhe/everforest, medium contrast)
	{
		name = "everforest-dark", dark = true,
		fg = tui.RGB{0xd3, 0xc6, 0xaa}, bg = tui.RGB{0x2d, 0x35, 0x3b}, selection = tui.RGB{0x47, 0x52, 0x58},
		accent = tui.RGB{0xa7, 0xc0, 0x80}, dim = tui.RGB{0x85, 0x92, 0x89},
		red = tui.RGB{0xe6, 0x7e, 0x80}, green = tui.RGB{0xa7, 0xc0, 0x80}, yellow = tui.RGB{0xdb, 0xbc, 0x7f},
		orange = tui.RGB{0xe6, 0x98, 0x75}, blue = tui.RGB{0x7f, 0xbb, 0xb3}, magenta = tui.RGB{0xd6, 0x99, 0xb6},
		cyan = tui.RGB{0x83, 0xc0, 0x92},
	},
	{
		name = "everforest-light", dark = false,
		fg = tui.RGB{0x5c, 0x6a, 0x72}, bg = tui.RGB{0xfd, 0xf6, 0xe3}, selection = tui.RGB{0xe6, 0xe2, 0xcc},
		accent = tui.RGB{0x8d, 0xa1, 0x01}, dim = tui.RGB{0x93, 0x9f, 0x91},
		red = tui.RGB{0xf8, 0x55, 0x52}, green = tui.RGB{0x8d, 0xa1, 0x01}, yellow = tui.RGB{0xdf, 0xa0, 0x00},
		orange = tui.RGB{0xf5, 0x7d, 0x26}, blue = tui.RGB{0x3a, 0x94, 0xc5}, magenta = tui.RGB{0xdf, 0x69, 0xba},
		cyan = tui.RGB{0x35, 0xa7, 0x7c},
	},
}
