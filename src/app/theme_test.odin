package app

import "core:math"
import "core:strings"
import "core:testing"

import "../tui"

// WCAG relative luminance and contrast ratio of two RGB colours.
@(private = "file")
luminance :: proc(c: tui.RGB) -> f64 {
	lin :: proc(v: u8) -> f64 {
		x := f64(v) / 255
		return x / 12.92 if x <= 0.03928 else math.pow((x + 0.055) / 1.055, 2.4)
	}
	return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
}

@(private = "file")
contrast :: proc(a, b: tui.RGB) -> f64 {
	la, lb := luminance(a), luminance(b)
	return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
}

@(test)
test_theme_table :: proc(t: ^testing.T) {
	testing.expect_value(t, THEMES[0].name, "default")
	testing.expect(t, len(THEMES) >= 15, "a useful number of themes is built in")
	for theme, i in THEMES {
		// Names are lower-case dashes, unique, and found again.
		testing.expect(t, theme.name != "" && theme.name == strings.to_lower(theme.name, context.temp_allocator), theme.name)
		testing.expect(t, !strings.contains(theme.name, " ") && !strings.contains(theme.name, "_"), theme.name)
		for other, j in THEMES { if i != j { testing.expect(t, theme.name != other.name, theme.name) } }
		found, ok := theme_find(theme.name)
		testing.expect(t, ok && found == i, theme.name)
	}
	free_all(context.temp_allocator)
}

@(test)
test_theme_find :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for c in ([]struct{ name, want: string }{
		{"Catppuccin_Mocha", "catppuccin-mocha"},
		{"  DRACULA ", "dracula"},
		{"tokyo night", "tokyo-night"},
		{"catppuccin", "catppuccin-mocha"}, // short aliases
		{"gruvbox", "gruvbox-dark"},
		{"solarized", "solarized-dark"},
		{"tokyonight", "tokyo-night"},
		{"onedark", "one-dark"},
		{"rosepine-dawn", "rose-pine-dawn"},
		{"plain", "default"},
	}) {
		i, ok := theme_find(c.name)
		testing.expect(t, ok, c.name)
		testing.expect_value(t, THEMES[i].name, c.want)
	}
	for bad in ([]string{"", "solarised", "nope", "catppuccin-mocha2"}) {
		_, ok := theme_find(bad)
		testing.expect(t, !ok, bad)
	}
	names := theme_names()
	testing.expect(t, strings.has_prefix(names, "default, catppuccin-mocha"))
	testing.expect(t, strings.contains(names, "gruvbox-light"))
}

@(test)
test_theme_palettes_are_sane :: proc(t: ^testing.T) {
	for theme in THEMES[1:] { // "default" has no RGB palette
		name := theme.name
		colors := [?]struct{ label: string, c: tui.Color, min_contrast: f64 }{
			{"fg", theme.fg, 4.0}, // Solarized Light's published text colour is 4.1:1 by design
			{"dim", theme.dim, 2.0},
			{"accent", theme.accent, 2.5},
			{"red", theme.red, 2.5}, {"green", theme.green, 2.0}, {"yellow", theme.yellow, 2.0},
			{"orange", theme.orange, 2.0}, {"blue", theme.blue, 2.0}, {"magenta", theme.magenta, 2.5},
			{"cyan", theme.cyan, 2.0},
		}
		bg, bg_ok := theme.bg.(tui.RGB)
		testing.expect(t, bg_ok, name)
		sel, sel_ok := theme.selection.(tui.RGB)
		testing.expect(t, sel_ok, name)

		// Every role is a real RGB colour that stands out from the background
		// (catches a mistyped hex value or a copied slot).
		for entry in colors {
			value, ok := entry.c.(tui.RGB)
			testing.expectf(t, ok, "%s: %s is not RGB", name, entry.label)
			if ok { testing.expectf(t, contrast(value, bg) >= entry.min_contrast, "%s: %s contrast %.2f too low", name, entry.label, contrast(value, bg)) }
		}
		// The selected row is visibly different from the background, but the text stays readable on it.
		testing.expectf(t, contrast(sel, bg) >= 1.1, "%s: selection invisible", name)
		fg, _ := theme.fg.(tui.RGB)
		testing.expectf(t, contrast(fg, sel) >= 3.0, "%s: text unreadable on the selection (%.2f)", name, contrast(fg, sel))
		// `dark` matches the actual background.
		testing.expectf(t, (luminance(bg) < 0.3) == theme.dark, "%s: dark flag disagrees with the background", name)
	}
}

@(test)
test_theme_styles_follow_the_palette :: proc(t: ^testing.T) {
	mocha := THEMES[0]
	i, _ := theme_find("catppuccin-mocha")
	mocha = THEMES[i]
	s := theme_styles(&mocha)
	testing.expect_value(t, s.diff_add.fg, mocha.green)
	testing.expect_value(t, s.diff_rem.fg, mocha.red)
	testing.expect_value(t, s.staged.fg, mocha.green)
	testing.expect_value(t, s.changed.fg, mocha.orange)
	testing.expect_value(t, s.untracked.fg, mocha.red)
	testing.expect_value(t, s.title.fg, mocha.accent)
	testing.expect_value(t, s.accent, mocha.accent)
	testing.expect_value(t, s.border.fg, mocha.dim)
	testing.expect_value(t, s.remote.fg, mocha.magenta)
	testing.expect_value(t, s.selection.bg, mocha.selection)
	testing.expect(t, .Reverse not_in s.selection.mods) // a themed selection is a colour, not reverse video
	testing.expect_value(t, s.header.fg, mocha.fg)
	testing.expect_value(t, theme_base(&mocha), tui.Style{fg = mocha.fg, bg = mocha.bg})

	// The default theme keeps the terminal's colours: ANSI only, reverse-video selection, no base.
	plain := THEMES[0]
	d := theme_styles(&plain)
	testing.expect_value(t, d.selection, tui.Style{mods = {.Reverse}})
	testing.expect_value(t, d.header.fg, tui.Color(.Bright_White))
	testing.expect_value(t, d.title.fg, tui.Color(.Cyan))
	testing.expect_value(t, d.diff_add.fg, tui.Color(.Green))
	testing.expect_value(t, theme_base(&plain), tui.Style{})
	// ... and is what the running app starts with.
	testing.expect_value(t, S.diff_add, d.diff_add)
}

@(test)
test_theme_config :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cfg := config_parse("theme = Catppuccin_Mocha\ncolors = 256\n", {})
	defer config_destroy(&cfg)
	testing.expect_value(t, THEMES[cfg.theme].name, "catppuccin-mocha")
	testing.expect_value(t, cfg.colors, Color_Mode.Ansi256)
	testing.expect_value(t, len(cfg.warnings), 0)

	for c in ([]struct{ text: string, want: Color_Mode }{
		{"colors = auto", .Auto}, {"colors = truecolor", .True_Color}, {"colors = 24bit", .True_Color},
		{"colors = 16", .Ansi16}, {"colors = 256", .Ansi256},
	}) {
		got := config_parse(c.text, {colors = .Ansi16 if c.want != .Ansi16 else .Auto})
		testing.expect_value(t, got.colors, c.want)
		config_destroy(&got)
	}

	// Unknown values warn (listing what is available) and keep the previous setting.
	bad := config_parse("theme = solarised\ncolors = 8\n", {theme = 3, colors = .Ansi16})
	defer config_destroy(&bad)
	testing.expect_value(t, bad.theme, 3)
	testing.expect_value(t, bad.colors, Color_Mode.Ansi16)
	testing.expect_value(t, len(bad.warnings), 2)
	testing.expect(t, strings.contains(bad.warnings[0], "catppuccin-mocha"))

	// The generated default config documents both settings and every theme.
	text := default_config_text()
	testing.expect(t, strings.contains(text, "\ntheme = default\n"))
	testing.expect(t, strings.contains(text, "\ncolors = auto\n"))
	for theme in THEMES { testing.expect(t, strings.contains(text, theme.name), theme.name) }
	reparsed := config_parse(text, {})
	defer config_destroy(&reparsed)
	testing.expect_value(t, reparsed.theme, 0)
	testing.expect_value(t, len(reparsed.warnings), 0)
}
