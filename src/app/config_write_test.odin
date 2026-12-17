package app

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

import "../git"

@(test)
test_config_edit_in_place :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	text := "# my notes\ntheme = default\n\n# layout\nleft_width = 38\npull_strategy = ff-only\n"

	out := config_text_edit(text, {{name = "theme", value = "nord"}}, context.temp_allocator)
	testing.expect_value(t, out, "# my notes\ntheme = nord\n\n# layout\nleft_width = 38\npull_strategy = ff-only\n")

	// Several edits at once; comments, blank lines and untouched settings survive in place.
	out = config_text_edit(text, {{name = "left_width", value = "50"}, {name = "pull_strategy", value = "rebase"}}, context.temp_allocator)
	testing.expect_value(t, out, "# my notes\ntheme = default\n\n# layout\nleft_width = 50\npull_strategy = rebase\n")

	// Spacing around '=' in the old line does not matter.
	out = config_text_edit("theme=default\n", {{name = "theme", value = "dracula"}}, context.temp_allocator)
	testing.expect_value(t, out, "theme = dracula\n")
}

@(test)
test_config_edit_new_and_duplicate_settings :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	// A setting that is not in the file yet goes to the end ...
	out := config_text_edit("theme = default\n", {{name = "colors", value = "256"}}, context.temp_allocator)
	testing.expect_value(t, out, "theme = default\ncolors = 256\n")
	// ... also when the file lacks a final newline, or is empty.
	out = config_text_edit("theme = default", {{name = "colors", value = "16"}}, context.temp_allocator)
	testing.expect_value(t, out, "theme = default\ncolors = 16\n")
	out = config_text_edit("", {{name = "colors", value = "16"}}, context.temp_allocator)
	testing.expect_value(t, out, "colors = 16\n")

	// ... but a setting with a commented default (as in the generated file) is added right below it.
	text := "# Shortcuts\n# key.commit = c\n# key.push = P\n# key.pull = p\n"
	out = config_text_edit(text, {{name = "key.push", value = "ctrl+p"}}, context.temp_allocator)
	testing.expect_value(t, out, "# Shortcuts\n# key.commit = c\n# key.push = P\nkey.push = ctrl+p\n# key.pull = p\n")

	// Duplicate lines would let the last one win; only the first is kept (and rewritten).
	out = config_text_edit("theme = a\nleft_width = 40\ntheme = b\n", {{name = "theme", value = "nord"}}, context.temp_allocator)
	testing.expect_value(t, out, "theme = nord\nleft_width = 40\n")
	// A comment that merely mentions a setting is not mistaken for it.
	out = config_text_edit("# theme = old\ntheme = default\n", {{name = "theme", value = "nord"}}, context.temp_allocator)
	testing.expect_value(t, out, "# theme = old\ntheme = nord\n")
}

@(test)
test_config_edit_remove :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	text := "# keys\n# key.push = P\nkey.push = ctrl+p\nkey.push = alt+p\ntheme = nord\n"
	out := config_text_edit(text, {{name = "key.push", remove = true}}, context.temp_allocator)
	testing.expect_value(t, out, "# keys\n# key.push = P\ntheme = nord\n") // back to the default; the commented hint stays
	out = config_text_edit("theme = nord\n", {{name = "key.push", remove = true}}, context.temp_allocator)
	testing.expect_value(t, out, "theme = nord\n") // removing what is not there changes nothing
}

@(test)
test_config_edit_round_trips_through_the_parser :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Edit the real generated default config and read it back with the real parser.
	text := default_config_text()
	out := config_text_edit(
		text,
		{
			{name = "theme", value = "gruvbox-dark"},
			{name = "colors", value = "256"},
			{name = "status_view", value = "flat"},
			{name = "left_width", value = "45"},
			{name = "pull_strategy", value = "rebase"},
			{name = "key.commit", value = "ctrl+k"},
			{name = "key.pull", value = "none"},
		},
		context.temp_allocator,
	)
	cfg := config_parse(out, {left_width = 38})
	defer config_destroy(&cfg)
	testing.expect_value(t, len(cfg.warnings), 0)
	testing.expect_value(t, THEMES[cfg.theme].name, "gruvbox-dark")
	testing.expect_value(t, cfg.colors, Color_Mode.Ansi256)
	testing.expect(t, !cfg.status_tree)
	testing.expect_value(t, cfg.left_width, 45)
	testing.expect_value(t, cfg.pull_strategy, git.Pull_Strategy.Rebase)
	testing.expect_value(t, cfg.keys[.Commit], "ctrl+k")
	testing.expect_value(t, cfg.keys[.Pull], "none")
	testing.expect(t, strings.contains(out, "\n# key.commit = c\nkey.commit = ctrl+k\n"), "added under its commented default")
	testing.expect(t, strings.contains(out, "# Colour theme"), "the generated comments survive")
	// Editing again changes the same lines instead of adding more.
	again := config_text_edit(out, {{name = "theme", value = "nord"}, {name = "key.commit", value = "ctrl+j"}}, context.temp_allocator)
	testing.expect_value(t, strings.count(again, "\ntheme = "), 1)
	testing.expect_value(t, strings.count(again, "\nkey.commit = "), 1)
}

@(test)
test_config_edit_file :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir, derr := os.make_directory_temp("", "gitgud-cfg-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	path := fmt.tprintf("%s/config", dir)

	// A missing file is created from the default config, with the edit applied.
	testing.expect_value(t, config_edit_file(path, {{name = "theme", value = "dracula"}}), "")
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, rerr == nil)
	text := string(data)
	testing.expect(t, strings.contains(text, "\ntheme = dracula\n"))
	testing.expect(t, strings.contains(text, "# Keyboard shortcuts"), "created from the default config")

	// Hand edits and comments in an existing file are kept; no temp file is left behind.
	_ = os.write_entire_file_from_string(path, "# mine\nleft_width = 30\n")
	testing.expect_value(t, config_edit_file(path, {{name = "theme", value = "nord"}}), "")
	data, _ = os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, string(data), "# mine\nleft_width = 30\ntheme = nord\n")
	testing.expect(t, !os.exists(fmt.tprintf("%s/config.tmp", dir)))

	// An unwritable location reports an error instead of panicking.
	testing.expect(t, config_edit_file(fmt.tprintf("%s/missing-dir/config", dir), {{name = "theme", value = "nord"}}) != "")
}

@(test)
test_default_config_is_embedded_with_unix_line_endings :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	text := default_config_text()
	testing.expect(t, strings.has_prefix(text, "# gitgud configuration"), "the embedded head file is the start of the config")
	testing.expect(t, strings.contains(text, "\nauto_refresh = true\n"))
	testing.expect(t, strings.contains(text, "# Keyboard shortcuts: key.<action>"), "the embedded keys file follows")
	testing.expect(t, !strings.contains(text, "\r"), "a CRLF checkout must not leak into the written file")
}
