package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(test)
test_key_parse :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := []struct {
		spec: string,
		want: tui.Key_Event,
	} {
		{"j", {key = .Char, char = 'j'}},
		{"G", {key = .Char, char = 'G'}},
		{"?", {key = .Char, char = '?'}},
		{" space ", {key = .Char, char = ' '}},
		{"comma", {key = .Char, char = ','}},
		{"plus", {key = .Char, char = '+'}},
		{"enter", {key = .Enter}},
		{"ESC", {key = .Escape}},
		{"pgdn", {key = .Page_Down}},
		{"f5", {key = .F5}},
		{"ctrl+z", {key = .Char, char = 'z', mods = {.Ctrl}}},
		{"Ctrl+C", {key = .Char, char = 'c', mods = {.Ctrl}}}, // case-insensitive
		{"alt+x", {key = .Char, char = 'x', mods = {.Alt}}},
		{"shift+g", {key = .Char, char = 'G'}}, // shift on a letter is the capital
		{"shift+tab", {key = .Back_Tab, mods = {.Shift}}},
		{"backtab", {key = .Back_Tab, mods = {.Shift}}}, // matches what terminals send (CSI Z)
		{"shift+up", {key = .Up, mods = {.Shift}}},
		{"ctrl+alt+up", {key = .Up, mods = {.Ctrl, .Alt}}},
	}
	for c in cases {
		ke, ok := key_parse(c.spec)
		testing.expect(t, ok, c.spec)
		testing.expect_value(t, ke, c.want)
	}
	for bad in ([]string{"", "ctrl+", "+", "hyper+x", "ab", "shift+1", "f13"}) {
		_, ok := key_parse(bad)
		testing.expect(t, !ok, bad)
	}
}

@(test)
test_keys_parse_list :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	keys, ok := keys_parse_list("j, down ,ctrl+n", context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, len(keys), 3)
	none, ok2 := keys_parse_list("none", context.temp_allocator)
	testing.expect(t, ok2 && len(none) == 0)
	_, ok3 := keys_parse_list("j, wat", context.temp_allocator)
	testing.expect(t, !ok3)
}

@(test)
test_key_display :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect_value(t, key_display({key = .Char, char = ' '}), "Space")
	testing.expect_value(t, key_display({key = .Char, char = 'z', mods = {.Ctrl}}), "Ctrl+z")
	testing.expect_value(t, key_display({key = .Down}), "↓")
	testing.expect_value(t, key_display({key = .F7}), "F7")
	testing.expect_value(t, key_display({key = .Back_Tab, mods = {.Shift}}), "S-Tab")
	// Every default spec round-trips through the parser.
	for info in KEY_INFO {
		if info.name == "" { continue }
		keys, ok := keys_parse_list(info.keys, context.temp_allocator)
		testing.expect(t, ok && len(keys) > 0, info.name)
	}
}

@(test)
test_keymap_defaults :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	km := keymap_build({}, {})
	defer keymap_destroy(&km)
	testing.expect_value(t, len(km.warnings), 0) // the shipped defaults do not clash

	a, ok := tui.binding_find(km.bindings, {key = .Char, char = 'P'})
	testing.expect(t, ok && a == .Push)
	a, ok = tui.binding_find(km.bindings, {key = .Char, char = 'p'})
	testing.expect(t, ok && a == .Pull)
	a, ok = tui.binding_find(km.bindings, {key = .Char, char = 'c'})
	testing.expect(t, ok && a == .Commit)
	a, ok = tui.binding_find(km.bindings, {key = .Char, char = 'c', mods = {.Ctrl}})
	testing.expect(t, ok && a == .Quit)
	a, ok = tui.binding_find(km.bindings, {key = .Down})
	testing.expect(t, ok && a == .Down)

	// Navigation model: 1 / 2 pick the tab, Tab / Shift+Tab cycle the panes,
	// Enter / Esc move focus in / out, Space acts.
	for c in ([]struct{ key: tui.Key_Event, want: Action }{
		{{key = .Tab}, .Pane_Next}, {{key = .Back_Tab, mods = {.Shift}}, .Pane_Prev},
		{{key = .Char, char = '1'}, .Tab_1}, {{key = .Char, char = '2'}, .Tab_2},
		{{key = .Enter}, .Focus_In}, {{key = .Escape}, .Focus_Out},
		{{key = .Char, char = ' '}, .Activate},
		{{key = .Left}, .Fold}, {{key = .Right}, .Unfold},
		{{key = .Char, char = 'a'}, .Stage_All},
	}) {
		got, found := tui.binding_find(km.bindings, c.key)
		testing.expect(t, found && got == c.want, key_display(c.key))
	}

	// Hints: first keys joined per group, e.g. "j/k" and "1-2".
	labels := make([dynamic]string, context.temp_allocator)
	for h in km.hints { append(&labels, strings.concatenate({h.label, " ", h.desc}, context.temp_allocator)) }
	testing.expect(t, strings.contains(strings.join(labels[:], "|", context.temp_allocator), "j/k move"))
	testing.expect(t, strings.contains(strings.join(labels[:], "|", context.temp_allocator), "1-2 tab"))
}

@(test)
test_keymap_overrides :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cfg := config_parse(
		"key.down = n, ctrl+n\nkey.up = e\nkey.commit = p\nkey.refresh = none\nkey.quit = wat wat\nkey.bogus = x\npull_strategy = rebase\n",
		{},
	)
	defer config_destroy(&cfg)
	testing.expect_value(t, cfg.pull_strategy, .Rebase)

	km := keymap_build(cfg.keys, cfg.key_set)
	defer keymap_destroy(&km)

	// Overrides replace the defaults of that action.
	a, ok := tui.binding_find(km.bindings, {key = .Char, char = 'n'})
	testing.expect(t, ok && a == .Down)
	a, ok = tui.binding_find(km.bindings, {key = .Char, char = 'n', mods = {.Ctrl}})
	testing.expect(t, ok && a == .Down)
	_, ok = tui.binding_find(km.bindings, {key = .Char, char = 'j'})
	testing.expect(t, !ok) // the old default is gone
	a, ok = tui.binding_find(km.bindings, {key = .Char, char = 'e'})
	testing.expect(t, ok && a == .Up)

	// 'p' now means commit: the user's choice wins over pull's default, which
	// is skipped with a warning (pull ends up unbound). "none" unbinds refresh.
	a, ok = tui.binding_find(km.bindings, {key = .Char, char = 'p'})
	testing.expect(t, ok && a == .Commit)
	testing.expect_value(t, len(km.keys[.Pull]), 0)
	testing.expect_value(t, len(km.keys[.Refresh]), 0)
	_, ok = tui.binding_find(km.bindings, {key = .Char, char = 'r'})
	testing.expect(t, !ok)

	// An invalid list falls back to the default; an unknown action is only a warning.
	a, ok = tui.binding_find(km.bindings, {key = .Char, char = 'q'})
	testing.expect(t, ok && a == .Quit)
	testing.expect(t, len(cfg.warnings) >= 1)
	has_unknown := false
	for w in cfg.warnings { has_unknown ||= strings.contains(w, "key.bogus") }
	testing.expect(t, has_unknown)
	testing.expect_value(t, len(km.warnings), 2) // the p clash and the invalid key.quit list
}

@(test)
test_default_config_text :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	text := default_config_text()
	testing.expect(t, strings.contains(text, "# key.quit = q, ctrl+c"))
	testing.expect(t, strings.contains(text, "# key.push = P"))
	testing.expect(t, strings.contains(text, "status_view = tree"))

	// The generated file parses to the built-in defaults, with no warnings.
	cfg := config_parse(text, {status_tree = false})
	defer config_destroy(&cfg)
	testing.expect(t, cfg.status_tree)
	testing.expect_value(t, len(cfg.warnings), 0)
	for set in cfg.key_set { testing.expect(t, !set) } // all key lines are commented out

	// Uncommenting every generated key line yields exactly the defaults.
	uncommented, _ := strings.replace_all(text, "# key.", "key.", context.temp_allocator)
	all := config_parse(uncommented, {})
	defer config_destroy(&all)
	testing.expect_value(t, len(all.warnings), 0)
	km_default := keymap_build({}, {})
	defer keymap_destroy(&km_default)
	km_all := keymap_build(all.keys, all.key_set)
	defer keymap_destroy(&km_all)
	testing.expect_value(t, len(km_all.warnings), 0)
	testing.expect_value(t, len(km_all.bindings), len(km_default.bindings))
}

@(test)
test_commit_form_keys :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	state.modal = Modal{kind = .Commit, title = " Commit "}
	state.modal.form.body.multiline = true
	form := &state.modal.form

	type :: proc(state: ^App_State, s: string) {
		for r in s { handle_key(state, tui.Key_Event{key = .Char, char = r}) }
	}
	str :: proc(e: ^tui.Text_Edit) -> string { return tui.text_edit_string(e, context.temp_allocator) }

	type(&state, "fix: thing")
	testing.expect_value(t, str(&form.subject), "fix: thing")

	// Enter on an empty subject is refused (nothing is spawned).
	handle_key(&state, tui.Key_Event{key = .Escape}) // cancels the form...
	testing.expect_value(t, state.modal.kind, Modal_Kind.None)
	state.modal = Modal{kind = .Commit, title = " Commit "}
	state.modal.form.body.multiline = true
	form = &state.modal.form
	handle_key(&state, tui.Key_Event{key = .Enter})
	testing.expect(t, form.error != "")
	testing.expect(t, !form.busy)
	testing.expect_value(t, len(state.activity), 0)

	// Typing clears the error; Tab moves to the description; Alt+Enter adds a line.
	type(&state, "subject")
	testing.expect_value(t, form.error, "")
	handle_key(&state, tui.Key_Event{key = .Tab})
	testing.expect_value(t, form.field, Commit_Field.Body)
	type(&state, "line one")
	handle_key(&state, tui.Key_Event{key = .Enter, mods = {.Alt}})
	type(&state, "line two")
	testing.expect_value(t, str(&form.body), "line one\nline two")
	testing.expect_value(t, str(&form.subject), "subject")

	// Up from the first line returns to the subject; Down goes back.
	handle_key(&state, tui.Key_Event{key = .Up})
	testing.expect_value(t, form.field, Commit_Field.Body) // second line: stays in the description
	handle_key(&state, tui.Key_Event{key = .Up})
	handle_key(&state, tui.Key_Event{key = .Up})
	testing.expect_value(t, form.field, Commit_Field.Subject)
	handle_key(&state, tui.Key_Event{key = .Down})
	testing.expect_value(t, form.field, Commit_Field.Body)

	// While git runs, input is ignored; Ctrl+C still quits.
	form.busy = true
	type(&state, "zzz")
	testing.expect_value(t, str(&form.body), "line one\nline two")
	testing.expect(t, handle_key(&state, tui.Key_Event{key = .Char, char = 'c', mods = {.Ctrl}}))
}

@(private = "file")
sample_refs :: proc() -> git.Ref_List {
	return git.refs_parse(strings.clone("refs/heads/main\x1fmain\x1fa\x1f*\x1f\x1f\x1f2\x1fs\nrefs/heads/dev\x1fdev\x1fb\x1f \x1f\x1f\x1f1\x1fs\n"))
}

@(test)
test_tab_and_pane_keys :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	testing.expect_value(t, active_tab(&state), Tab.Status)
	apply_action(&state, .Tab_2)
	testing.expect_value(t, active_tab(&state), Tab.Branches)
	apply_action(&state, .Tab_2) // already there
	testing.expect_value(t, active_tab(&state), Tab.Branches)
	apply_action(&state, .Tab_1)
	testing.expect_value(t, active_tab(&state), Tab.Status)

	// Switching tabs always lands on the upper list.
	state.focus = .Detail
	apply_action(&state, .Tab_2)
	testing.expect_value(t, state.focus, Panel.List)
	testing.expect(t, !state.stash_focus)
}

@(test)
test_pane_cycling :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// Status: Tab toggles changes <-> stashes and never lands on the diff.
	testing.expect_value(t, state.focus, Panel.List)
	apply_action(&state, .Pane_Next)
	testing.expect_value(t, state.focus, Panel.Lower)
	testing.expect_value(t, detail_view_id(&state), View_Id.Stashes) // the diff follows the stash list
	apply_action(&state, .Pane_Next)
	testing.expect_value(t, state.focus, Panel.List)
	testing.expect_value(t, detail_view_id(&state), View_Id.Status)
	apply_action(&state, .Pane_Prev) // Shift+Tab does the same with two lists
	testing.expect_value(t, state.focus, Panel.Lower)
	apply_action(&state, .Pane_Prev)
	testing.expect_value(t, state.focus, Panel.List)

	// The diff is reached with Enter, and Tab from it returns to the upper list.
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Detail)
	apply_action(&state, .Pane_Next)
	testing.expect_value(t, state.focus, Panel.List)

	// Branches: refs <-> commits.
	select_tab(&state, .Branches)
	apply_action(&state, .Pane_Next)
	testing.expect_value(t, state.focus, Panel.Lower)
	testing.expect_value(t, detail_view_id(&state), View_Id.Commits)
	apply_action(&state, .Pane_Next)
	testing.expect_value(t, state.focus, Panel.List)
	for _ in 0 ..< 5 { // however often it is pressed, focus stays on the left
		apply_action(&state, .Pane_Next)
		testing.expect(t, state.focus != .Detail)
	}
}

@(test)
test_focus_in_out :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// Status / Stash: list -> diff -> back.
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Detail)
	apply_action(&state, .Focus_In) // already innermost
	testing.expect_value(t, state.focus, Panel.Detail)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.List)
	apply_action(&state, .Focus_Out) // already outermost
	testing.expect_value(t, state.focus, Panel.List)

	// Branches: refs -> commits (starting at the latest) -> diff, and back out the same way.
	select_tab(&state, .Branches)
	apply_action(&state, .Focus_In) // nothing loaded: nothing to focus
	testing.expect_value(t, state.focus, Panel.List)
	view_set_source(&state.views[.Branches], sample_refs())
	cv := &state.views[.Commits]
	cv.list_state.selected = 7
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Lower)
	testing.expect_value(t, cv.list_state.selected, 0)
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Detail)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.Lower)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.List)
}

@(test)
test_fold_unfold_keys :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	status := &state.views[.Status]
	status.tree = true
	view_set_source(status, tree_status())
	total := len(status.items)

	status.list_state.selected = 0 // the src/ folder
	apply_action(&state, .Fold)
	testing.expect(t, len(status.items) < total)
	apply_action(&state, .Fold) // already folded: no-op
	folded := len(status.items)
	apply_action(&state, .Unfold)
	testing.expect_value(t, len(status.items), total)
	apply_action(&state, .Unfold) // already open: no-op
	testing.expect_value(t, len(status.items), total)
	testing.expect(t, folded < total)

	// On a file row, fold keys do nothing.
	status.list_state.selected = 2
	apply_action(&state, .Fold)
	testing.expect_value(t, len(status.items), total)
}

@(test)
test_stage_all_decision :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	mixed := tree_status() // unstaged and untracked changes present
	defer git.status_free(&mixed)
	testing.expect(t, !stage_all_unstages(mixed))

	staged_only := git.status_parse(strings.clone("1 M. N... 1 1 1 a b a.txt\x001 A. N... 1 1 1 a b b.txt\x00"))
	defer git.status_free(&staged_only)
	testing.expect(t, stage_all_unstages(staged_only)) // all staged: the key now unstages

	clean := git.status_parse(strings.clone("# branch.head main\x00"))
	defer git.status_free(&clean)
	testing.expect(t, !stage_all_unstages(clean)) // nothing to do either way (the action returns early)

	// A partially staged file still counts as stageable.
	partial := git.status_parse(strings.clone("1 MM N... 1 1 1 a b a.txt\x00"))
	defer git.status_free(&partial)
	testing.expect(t, !stage_all_unstages(partial))
}

@(test)
test_status_two_lists :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// Status tab: changes feed the diff until the stash list is focused.
	testing.expect_value(t, detail_view_id(&state), View_Id.Status)
	testing.expect_value(t, lower_view_id(&state), View_Id.Stashes)
	apply_action(&state, .Sub_Next) // [ / ] switch between the two lists
	testing.expect_value(t, state.focus, Panel.Lower)
	testing.expect_value(t, detail_view_id(&state), View_Id.Stashes)
	testing.expect(t, focused_view(&state) == &state.views[.Stashes])

	// Enter goes to the diff, which keeps showing the stash; Esc returns to the stash list.
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Detail)
	testing.expect_value(t, detail_view_id(&state), View_Id.Stashes)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.Lower)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.List)
	testing.expect_value(t, detail_view_id(&state), View_Id.Status)

	// Back to the changes with the same key; from the diff of a change, Esc returns to the changes.
	apply_action(&state, .Sub_Prev)
	testing.expect_value(t, state.focus, Panel.Lower)
	apply_action(&state, .Sub_Prev)
	testing.expect_value(t, state.focus, Panel.List)
	apply_action(&state, .Focus_In)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.List)

	// The primary action stages from the changes pane only; fold keys ignore the stash pane.
	apply_action(&state, .Sub_Next)
	testing.expect_value(t, state.focus, Panel.Lower)
	apply_action(&state, .Activate)
	testing.expect_value(t, len(state.activity), 0) // nothing was started

	// On Branches the same keys flip refs / tags instead of changing focus.
	select_tab(&state, .Branches)
	testing.expect_value(t, list_view_id(&state), View_Id.Branches)
	apply_action(&state, .Sub_Next)
	testing.expect_value(t, list_view_id(&state), View_Id.Tags)
	testing.expect_value(t, state.focus, Panel.List)
	apply_action(&state, .Sub_Prev)
	testing.expect_value(t, list_view_id(&state), View_Id.Branches)
}
