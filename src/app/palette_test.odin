package app

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

import "../git"
import "../tui"

// A state whose settings are saved to a temporary config file, never the user's.
@(private = "file")
Palette_Fixture :: struct {
	state: App_State,
	dir:   string,
	path:  string,
}

@(private = "file")
fixture_make :: proc() -> Palette_Fixture {
	f: Palette_Fixture
	f.state = app_init()
	f.dir, _ = os.make_directory_temp("", "gitgud-palette-*", context.allocator)
	f.path = fmt.aprintf("%s/config", f.dir)
	f.state.config_path = f.path
	f.state.left_width = 38
	f.state.log_enabled, f.state.log_level = true, .Info
	return f
}

@(private = "file")
fixture_destroy :: proc(f: ^Palette_Fixture) {
	app_destroy(&f.state)
	os.remove_all(f.dir)
	delete(f.dir)
	delete(f.path)
}

@(private = "file")
saved :: proc(f: ^Palette_Fixture) -> string {
	data, _ := os.read_entire_file(f.path, context.temp_allocator)
	return string(data)
}

// press feeds keys to the palette: a string of characters, or a named key.
@(private = "file")
type_text :: proc(s: ^App_State, text: string) {
	for r in text { handle_palette_key(s, tui.Key_Event{key = .Char, char = r}) }
}

@(private = "file")
press :: proc(s: ^App_State, key: tui.Key, mods: tui.Modifier_Keys = {}) -> bool {
	return handle_palette_key(s, tui.Key_Event{key = key, mods = mods})
}

// open_page starts the palette and walks to a settings page by typing its name.
@(private = "file")
open_page :: proc(s: ^App_State, name: string) {
	apply_action(s, .Palette)
	type_text(s, name)
	press(s, .Enter)
}

screen_text :: proc(buf: ^tui.Buffer) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for y in buf.area.y ..< tui.rect_bottom(buf.area) {
		for x in buf.area.x ..< tui.rect_right(buf.area) {
			c := tui.buffer_get(buf, x, y)
			if c.char != tui.WIDE_CONTINUATION { strings.write_rune(&sb, c.char) }
		}
		strings.write_byte(&sb, '\n')
	}
	return strings.to_string(sb)
}

// select_entry highlights the row whose entry is for `a` (typing a query narrows the list, but
// the best match is not always the one meant).
@(private = "file")
select_action_row :: proc(p: ^Palette, a: Action) -> bool {
	for idx, row in p.shown {
		if p.entries[idx].action == a && p.entries[idx].kind == .Pick_Shortcut {
			p.list.selected = row
			return true
		}
	}
	return false
}

@(private = "file")
shown_labels :: proc(p: ^Palette) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	for idx in p.shown { append(&out, p.entries[idx].label) }
	return out[:]
}

@(private = "file")
selected_label :: proc(p: ^Palette) -> string {
	if p.list.selected < 0 || p.list.selected >= len(p.shown) { return "" }
	return p.entries[p.shown[p.list.selected]].label
}

@(test)
test_palette_fuzzy_match :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect(t, palette_matches("", "anything"))
	testing.expect(t, palette_matches("thm", "Settings: Theme"))
	testing.expect(t, palette_matches("SET th", "settings: theme")) // case-insensitive, spaces ignored at the ends only
	testing.expect(t, palette_matches("git push", "Git: Push the current branch"))
	testing.expect(t, !palette_matches("tehm", "Settings: Theme")) // order matters
	testing.expect(t, !palette_matches("xyz", "Settings: Theme"))
	testing.expect(t, palette_matches("é", "Café")) // multi-byte characters work
}

@(test)
test_palette_open_filter_and_run :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := fixture_make()
	defer fixture_destroy(&f)
	s := &f.state

	// Ctrl+P opens it, with the settings and the commands listed.
	named, named_ok := action_by_name("palette")
	testing.expect(t, named_ok && named == .Palette, "palette is a configurable action")
	handle_key(s, tui.Key_Event{key = .Char, char = 'p', mods = {.Ctrl}})
	testing.expect_value(t, s.modal.kind, Modal_Kind.Palette)
	labels := shown_labels(&s.palette)
	testing.expect(t, len(labels) > 20)
	testing.expect_value(t, labels[0], "Settings: Theme")
	has :: proc(labels: []string, want: string) -> bool {
		for l in labels { if strings.contains(l, want) { return true } }
		return false
	}
	testing.expect(t, has(labels, "Git: Commit"))
	testing.expect(t, has(labels, "Settings: Keyboard shortcuts"))
	testing.expect(t, !has(labels, "Move up"), "navigation keys are not commands")

	// Matches that contain what was typed come before ones that only contain its letters in order.
	type_text(s, "theme")
	labels = shown_labels(&s.palette)
	testing.expect_value(t, labels[0], "Settings: Theme")
	testing.expect(t, len(labels) > 1, "loose matches are still offered after it")
	press(s, .Escape)

	// Among matches, the one that starts earlier in the label comes first.
	type_text(s, "commit")
	testing.expect_value(t, shown_labels(&s.palette)[0], "Git: Commit staged changes…")
	press(s, .Escape)

	// Typing narrows the list; Esc clears the query first, then goes back / closes.
	type_text(s, "push")
	labels = shown_labels(&s.palette)
	testing.expect(t, has(labels, "Git: Push") && !has(labels, "Settings: Theme"))
	press(s, .Escape)
	testing.expect_value(t, len(s.palette.query.text), 0)
	testing.expect(t, len(shown_labels(&s.palette)) > 20)
	press(s, .Escape)
	testing.expect_value(t, s.modal.kind, Modal_Kind.None)

	// Choosing a command closes the palette and runs it.
	apply_action(s, .Palette)
	type_text(s, "full-screen")
	testing.expect_value(t, selected_label(&s.palette), "View: Toggle the full-screen diff")
	testing.expect(t, !press(s, .Enter))
	testing.expect_value(t, s.modal.kind, Modal_Kind.None)
	testing.expect(t, s.zoom)

	// The Quit command quits the app.
	apply_action(s, .Palette)
	type_text(s, "quit")
	testing.expect(t, press(s, .Enter), "Quit must end the program")

	// Arrow keys wrap around; Ctrl+C closes the overlay instead of quitting; the shortcut toggles it.
	apply_action(s, .Palette)
	press(s, .Up)
	testing.expect_value(t, s.palette.list.selected, len(s.palette.shown) - 1)
	press(s, .Down)
	testing.expect_value(t, s.palette.list.selected, 0)
	testing.expect(t, !handle_palette_key(s, tui.Key_Event{key = .Char, char = 'c', mods = {.Ctrl}}))
	testing.expect_value(t, s.modal.kind, Modal_Kind.None)
	apply_action(s, .Palette)
	handle_key(s, tui.Key_Event{key = .Char, char = 'p', mods = {.Ctrl}})
	testing.expect_value(t, s.modal.kind, Modal_Kind.None)

	// It does not open on top of another dialog.
	modal_confirm(s, " x ", "y", Job{})
	apply_action(s, .Palette)
	testing.expect_value(t, s.modal.kind, Modal_Kind.Confirm)
}

@(test)
test_palette_theme_preview_and_save :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := fixture_make()
	defer fixture_destroy(&f)
	s := &f.state
	nord, _ := theme_find("nord")
	mocha, _ := theme_find("catppuccin-mocha")

	// The theme page starts on the theme in use, and moving through it previews each one.
	open_page(s, "settings: theme")
	testing.expect_value(t, s.palette.page, Palette_Page.Theme)
	testing.expect_value(t, selected_label(&s.palette), "default")
	press(s, .Down)
	testing.expect_value(t, s.theme, 1)
	testing.expect(t, s.theme_dirty, "a preview asks the main loop to restyle")

	// Esc goes back to the theme that was in use.
	press(s, .Escape) // from the theme page back to the root page
	testing.expect_value(t, s.palette.page, Palette_Page.Root)
	testing.expect_value(t, s.theme, 0)
	testing.expect(t, !os.exists(f.path), "a preview is never saved")

	// Typing a name and pressing Enter applies and saves it, and closes the palette.
	open_page(s, "settings: theme")
	type_text(s, "nord")
	testing.expect_value(t, selected_label(&s.palette), "nord")
	testing.expect_value(t, s.theme, nord) // the filtered selection is previewed
	press(s, .Enter)
	testing.expect_value(t, s.modal.kind, Modal_Kind.None)
	testing.expect_value(t, s.theme, nord)
	testing.expect_value(t, s.status, "Theme: nord")
	testing.expect(t, strings.contains(saved(&f), "\ntheme = nord\n"), saved(&f))

	// Closing the palette on a preview (Ctrl+C) restores what was saved.
	open_page(s, "settings: theme")
	type_text(s, "mocha")
	testing.expect_value(t, s.theme, mocha)
	handle_palette_key(s, tui.Key_Event{key = .Char, char = 'c', mods = {.Ctrl}})
	testing.expect_value(t, s.theme, nord)
	testing.expect(t, strings.contains(saved(&f), "\ntheme = nord\n"), "the preview was not saved")
	testing.expect(t, !strings.contains(saved(&f), "\ntheme = catppuccin-mocha"))

	// What was saved is what a restart reads back.
	cfg := config_parse(saved(&f), {})
	defer config_destroy(&cfg)
	testing.expect_value(t, THEMES[cfg.theme].name, "nord")
}

@(test)
test_palette_other_settings :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := fixture_make()
	defer fixture_destroy(&f)
	s := &f.state
	s.views[.Status].tree = true

	// Status view: choosing "flat" applies at once and is saved.
	open_page(s, "status view")
	testing.expect_value(t, selected_label(&s.palette), "Tree: grouped by folder") // the current value
	type_text(s, "flat")
	press(s, .Enter)
	testing.expect(t, !s.views[.Status].tree)
	testing.expect(t, strings.contains(saved(&f), "status_view = flat"))
	open_page(s, "status view")
	testing.expect_value(t, selected_label(&s.palette), "Flat: one row per file")
	press(s, .Escape)
	press(s, .Escape)

	// Colours.
	open_page(s, "colours")
	type_text(s, "256")
	press(s, .Enter)
	testing.expect_value(t, s.colors, Color_Mode.Ansi256)
	testing.expect(t, s.term_dirty)
	testing.expect(t, strings.contains(saved(&f), "colors = 256"))

	// Left column width previews while moving and is saved on Enter.
	open_page(s, "left column")
	testing.expect_value(t, selected_label(&s.palette), "38% of the screen")
	press(s, .Down)
	testing.expect_value(t, s.left_width, 42)
	press(s, .Down)
	press(s, .Down)
	testing.expect_value(t, s.left_width, 50)
	press(s, .Enter)
	testing.expect_value(t, s.left_width, 50)
	testing.expect(t, strings.contains(saved(&f), "left_width = 50"))
	// ... and an odd width in use is offered and kept in the list.
	s.left_width = 40
	open_page(s, "left column")
	testing.expect_value(t, selected_label(&s.palette), "40% of the screen")
	press(s, .Escape) // cancelling restores the width in use
	press(s, .Escape)
	testing.expect_value(t, s.left_width, 40)

	// Pull strategy and log level.
	open_page(s, "pull strategy")
	type_text(s, "rebase")
	press(s, .Enter)
	testing.expect_value(t, s.pull_strategy, git.Pull_Strategy.Rebase)
	testing.expect(t, strings.contains(saved(&f), "pull_strategy = rebase"))
	open_page(s, "log level")
	type_text(s, "debug")
	press(s, .Enter)
	testing.expect(t, strings.contains(saved(&f), "log_level = debug"))
	testing.expect(t, strings.contains(s.status, "next start"), s.status)

	// Every saved value reads back through the real parser without a warning.
	cfg := config_parse(saved(&f), {left_width = 38})
	defer config_destroy(&cfg)
	testing.expect_value(t, len(cfg.warnings), 0)
	testing.expect(t, !cfg.status_tree)
	testing.expect_value(t, cfg.colors, Color_Mode.Ansi256)
	testing.expect_value(t, cfg.left_width, 50)
	testing.expect_value(t, cfg.pull_strategy, git.Pull_Strategy.Rebase)
}

@(test)
test_palette_shortcut_editor :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := fixture_make()
	defer fixture_destroy(&f)
	s := &f.state

	keys_of :: proc(s: ^App_State, a: Action) -> string {
		return key_list_spec(s.keymap.keys[a])
	}
	testing.expect_value(t, keys_of(s, .Commit), "c")

	// Pick "Commit", choose "Change the shortcut", press Ctrl+K.
	apply_action(s, .Palette)
	type_text(s, "shortcuts")
	press(s, .Enter)
	testing.expect_value(t, s.palette.page, Palette_Page.Shortcuts)
	type_text(s, "commit")
	testing.expect(t, select_action_row(&s.palette, .Commit))
	press(s, .Enter)
	testing.expect_value(t, s.palette.page, Palette_Page.Shortcut)
	testing.expect_value(t, s.palette.target, Action.Commit)
	press(s, .Enter) // "Change the shortcut…"
	testing.expect_value(t, s.palette.capture, Capture.Replace)
	handle_palette_key(s, tui.Key_Event{key = .Char, char = 'k', mods = {.Ctrl}})
	testing.expect_value(t, s.palette.capture, Capture.None)
	testing.expect_value(t, keys_of(s, .Commit), "ctrl+k") // the old key is gone, the new one works
	bound, found := tui.binding_find(s.keymap.bindings, tui.Key_Event{key = .Char, char = 'k', mods = {.Ctrl}})
	testing.expect(t, found && bound == .Commit)
	_, still := tui.binding_find(s.keymap.bindings, tui.Key_Event{key = .Char, char = 'c'})
	testing.expect(t, !still, "the old key no longer commits")
	testing.expect(t, strings.contains(saved(&f), "key.commit = ctrl+k"), saved(&f))
	testing.expect(t, strings.contains(s.palette.notice, "ctrl+k") || strings.contains(s.palette.notice, "Ctrl+k"), s.palette.notice)

	// "Add another": the action keeps its key and gains one.
	press(s, .Down) // -> "Add another shortcut…"
	press(s, .Enter)
	testing.expect_value(t, s.palette.capture, Capture.Add)
	handle_palette_key(s, tui.Key_Event{key = .F5})
	testing.expect_value(t, keys_of(s, .Commit), "ctrl+k, f5")

	// Esc while waiting cancels without changing anything.
	s.palette.list.selected = 0 // "Change the shortcut…"
	press(s, .Enter)
	testing.expect_value(t, s.palette.capture, Capture.Replace)
	press(s, .Escape)
	testing.expect_value(t, s.palette.capture, Capture.None)
	testing.expect_value(t, keys_of(s, .Commit), "ctrl+k, f5")

	// Taking a key another action uses moves it: P belongs to push by default.
	s.palette.list.selected = 0
	press(s, .Enter)
	handle_palette_key(s, tui.Key_Event{key = .Char, char = 'P'})
	testing.expect_value(t, keys_of(s, .Commit), "P")
	testing.expect_value(t, keys_of(s, .Push), "none") // push lost its only key
	testing.expect(t, strings.contains(s.palette.notice, "taken from 'push'"), s.palette.notice)
	testing.expect(t, strings.contains(saved(&f), "key.push = none"))
	testing.expect_value(t, len(s.keymap.warnings), 0) // no conflicts are left behind for the next start

	// A restart reads the same keymap.
	cfg := config_parse(saved(&f), {})
	defer config_destroy(&cfg)
	testing.expect_value(t, len(cfg.warnings), 0)
	km := keymap_build(cfg.keys, cfg.key_set)
	defer keymap_destroy(&km)
	testing.expect_value(t, len(km.warnings), 0)
	testing.expect_value(t, key_list_spec(km.keys[.Commit]), "P")
	testing.expect_value(t, len(km.keys[.Push]), 0)

	// Reset to the default removes the override (the user-set line goes, the default returns).
	s.palette.list.selected = 2 // "Reset to the default"
	press(s, .Enter)
	testing.expect(t, !strings.contains(saved(&f), "\nkey.commit = "), "the override line is removed") // (the commented default stays)
	testing.expect(t, strings.contains(s.palette.notice, "back to the default"), s.palette.notice)
	testing.expect_value(t, keys_of(s, .Commit), "c")

	// Unbind removes every key.
	s.palette.list.selected = 3 // "Remove all shortcuts"
	press(s, .Enter)
	testing.expect_value(t, keys_of(s, .Commit), "none")
	testing.expect(t, strings.contains(saved(&f), "key.commit = none"))
}

@(test)
test_palette_cannot_lock_you_out :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := fixture_make()
	defer fixture_destroy(&f)
	s := &f.state

	ctrl_c := tui.Key_Event{key = .Char, char = 'c', mods = {.Ctrl}}
	q := tui.Key_Event{key = .Char, char = 'q'}
	// quit has two keys: taking one of them is fine ...
	msg, ok := shortcut_assign(s, .Commit, q, false)
	testing.expect(t, ok, msg)
	testing.expect_value(t, key_list_spec(s.keymap.keys[.Quit]), "ctrl+c")
	// ... but not the last one: that would leave no way to quit.
	msg, ok = shortcut_assign(s, .Push, ctrl_c, false)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(msg, "only shortcut for 'quit'"), msg)
	testing.expect_value(t, key_list_spec(s.keymap.keys[.Quit]), "ctrl+c")
	testing.expect_value(t, key_list_spec(s.keymap.keys[.Push]), "P") // nothing changed

	// Quit and the palette can be moved but never unbound.
	for a in ([]Action{.Quit, .Palette}) {
		msg, ok = shortcut_unbind(s, a)
		testing.expect(t, !ok, KEY_INFO[a].name)
		testing.expect(t, len(s.keymap.keys[a]) > 0)
	}
	_, ok = shortcut_assign(s, .Palette, tui.Key_Event{key = .F2}, false)
	testing.expect(t, ok)
	testing.expect_value(t, key_list_spec(s.keymap.keys[.Palette]), "f2")

	// "Remove all shortcuts" is not even offered for them.
	apply_action(s, .Palette)
	s.palette.page, s.palette.target = .Shortcut, .Quit
	palette_rebuild(s)
	for e in s.palette.entries { testing.expect(t, e.kind != .Shortcut_Unbind) }

	// A failed save changes nothing in the running app either.
	s.config_path = fmt.tprintf("%s/missing-dir/config", f.dir)
	before := key_list_spec(s.keymap.keys[.Commit])
	msg, ok = shortcut_assign(s, .Commit, tui.Key_Event{key = .F9}, false)
	testing.expect(t, !ok)
	testing.expect_value(t, key_list_spec(s.keymap.keys[.Commit]), before)
}

@(test)
test_palette_paints :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	f := fixture_make()
	defer fixture_destroy(&f)
	s := &f.state
	apply_action(s, .Palette)

	// Every page paints, at several sizes (including ones too small to hold it), without crashing.
	for size in ([][2]u16{{100, 30}, {80, 24}, {60, 14}, {30, 9}, {24, 8}, {10, 4}}) {
		buf := tui.buffer_new(tui.Rect{0, 0, size.x, size.y})
		defer tui.buffer_free(&buf)
		for page in Palette_Page {
			s.palette.page = page
			if page == .Shortcut { s.palette.target = .Commit }
			palette_rebuild(s)
			render(s, &buf)
		}
		s.palette.page = .Root
		palette_rebuild(s)
	}

	// The root page shows its title, the query prompt, entries with their values, and the hint line.
	buf := tui.buffer_new(tui.Rect{0, 0, 100, 30})
	defer tui.buffer_free(&buf)
	render(s, &buf)
	text := screen_text(&buf)
	testing.expect(t, strings.contains(text, "Command Palette"))
	testing.expect(t, strings.contains(text, "Settings: Theme"))
	testing.expect(t, strings.contains(text, "default"), "the current theme is shown next to its entry")
	testing.expect(t, strings.contains(text, "Git: Commit staged changes"))
	testing.expect(t, strings.contains(text, "Ctrl+p close"))

	// While a key is being captured, the list gives way to the prompt.
	s.palette.page, s.palette.target, s.palette.capture = .Shortcut, .Commit, .Replace
	render(s, &buf)
	capture_text := screen_text(&buf)
	testing.expect(t, strings.contains(capture_text, "Press the new shortcut"))
	testing.expect(t, strings.contains(capture_text, "Esc cancels"))
}

@(test)
test_help_popup_fits_its_content :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	state.show_help = true

	// On a wide terminal no description is cut off.
	buf := tui.buffer_new(tui.Rect{0, 0, 150, 50})
	defer tui.buffer_free(&buf)
	render(&state, &buf)
	text := screen_text(&buf)
	for info in KEY_INFO {
		if info.name == "" { continue }
		testing.expectf(t, strings.contains(text, info.desc), "help truncates the description of %s: %q", info.name, info.desc)
	}
	// On a narrow one it shrinks to fit instead of overflowing.
	narrow := tui.buffer_new(tui.Rect{0, 0, 60, 40})
	defer tui.buffer_free(&narrow)
	render(&state, &narrow)
	testing.expect(t, strings.contains(screen_text(&narrow), "Keybindings"))
}
