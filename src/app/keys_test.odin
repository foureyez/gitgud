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
		testing.expect(t, ok, info.name)
		// Commands reached through another key (or only from the palette) have no default key.
		if info.keys != "" { testing.expect(t, len(keys) > 0, info.name) }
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

	// Navigation model: 1-4 jump to a pane, Tab / Shift+Tab cycle the panes,
	// Enter / Esc move focus in / out, Space acts, z zooms the diff.
	for c in ([]struct{ key: tui.Key_Event, want: Action }{
		{{key = .Tab}, .Pane_Next}, {{key = .Back_Tab, mods = {.Shift}}, .Pane_Prev},
		{{key = .Char, char = '1'}, .Pane_1}, {{key = .Char, char = '4'}, .Pane_4},
		{{key = .Char, char = 'z'}, .Zoom}, {{key = .Char, char = '.'}, .Maximize},
		{{key = .Enter}, .Focus_In}, {{key = .Escape}, .Focus_Out},
		{{key = .Char, char = ' '}, .Activate},
		{{key = .Left}, .Fold}, {{key = .Right}, .Unfold},
		{{key = .Char, char = 'a'}, .Stage_All},
		{{key = .Char, char = 's'}, .Stage}, {{key = .Char, char = 'o'}, .Checkout},
	}) {
		got, found := tui.binding_find(km.bindings, c.key)
		testing.expect(t, found && got == c.want, key_display(c.key))
	}

	// Hints: first keys joined per group, e.g. "j/k" and "1-4".
	labels := make([dynamic]string, context.temp_allocator)
	for h in km.hints { append(&labels, strings.concatenate({h.label, " ", h.desc}, context.temp_allocator)) }
	testing.expect(t, strings.contains(strings.join(labels[:], "|", context.temp_allocator), "j/k move"))
	testing.expect(t, strings.contains(strings.join(labels[:], "|", context.temp_allocator), "1-4 pane"))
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
	// Three notes: the p clash (pull), the n clash (the user's `down` takes branch_new's default), and the invalid key.quit list.
	testing.expect_value(t, len(km.warnings), 3)
	testing.expect_value(t, len(km.keys[.Branch_New]), 0)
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
test_jump_to_panes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	testing.expect_value(t, state.focus, Panel.Status)
	for c in ([]struct{ a: Action, want: Panel }{
		{.Pane_2, .Branches}, {.Pane_3, .Commits}, {.Pane_4, .Stash}, {.Pane_1, .Status},
	}) {
		apply_action(&state, c.a)
		testing.expect_value(t, state.focus, c.want)
	}
	testing.expect_value(t, state.detail_from, Panel.Status)

	// The diff follows the focused list: a branch previews its tip commit.
	apply_action(&state, .Pane_2)
	testing.expect_value(t, detail_view_id(&state), View_Id.Commits)
	apply_action(&state, .Pane_4)
	testing.expect_value(t, detail_view_id(&state), View_Id.Stashes)
	apply_action(&state, .Pane_1)
	testing.expect_value(t, detail_view_id(&state), View_Id.Status)
}

@(test)
test_pane_cycling :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// Tab walks the four lists top to bottom and wraps; it never lands on the diff.
	want := []Panel{.Branches, .Commits, .Stash, .Status, .Branches}
	for p in want {
		apply_action(&state, .Pane_Next)
		testing.expect_value(t, state.focus, p)
	}
	// Shift+Tab walks back up.
	apply_action(&state, .Pane_Prev)
	testing.expect_value(t, state.focus, Panel.Status)
	apply_action(&state, .Pane_Prev)
	testing.expect_value(t, state.focus, Panel.Stash)

	// From the diff, Tab continues after the list the diff belongs to.
	apply_action(&state, .Pane_1)
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Detail)
	apply_action(&state, .Pane_Next)
	testing.expect_value(t, state.focus, Panel.Branches)
}

@(test)
test_focus_in_out :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// Status / Stash / Commits: Enter goes to the diff, Esc returns.
	for p in ([]Panel{.Status, .Stash, .Commits}) {
		set_focus(&state, p)
		apply_action(&state, .Focus_In)
		testing.expect_value(t, state.focus, Panel.Detail)
		apply_action(&state, .Focus_In) // already innermost
		testing.expect_value(t, state.focus, Panel.Detail)
		apply_action(&state, .Focus_Out)
		testing.expect_value(t, state.focus, p)
	}
	set_focus(&state, .Status)
	apply_action(&state, .Focus_Out) // nothing to go back to
	testing.expect_value(t, state.focus, Panel.Status)

	// Branches: Enter drills into that ref's commits (latest first), then the diff.
	set_focus(&state, .Branches)
	apply_action(&state, .Focus_In) // nothing loaded: nothing to enter
	testing.expect_value(t, state.focus, Panel.Branches)
	view_set_source(&state.views[.Local], sample_refs())
	cv := &state.views[.Commits]
	cv.list_state.selected = 7
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Commits)
	testing.expect_value(t, cv.list_state.selected, 0)
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Detail)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.Commits)
	apply_action(&state, .Focus_Out)
	testing.expect_value(t, state.focus, Panel.Branches)
}

@(test)
test_zoom :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	set_focus(&state, .Stash)
	apply_action(&state, .Zoom)
	testing.expect(t, state.zoom)
	testing.expect_value(t, state.focus, Panel.Detail)
	testing.expect_value(t, detail_view_id(&state), View_Id.Stashes) // still the stash's patch

	apply_action(&state, .Zoom) // toggles back to the list we came from
	testing.expect(t, !state.zoom)
	testing.expect_value(t, state.focus, Panel.Stash)

	// Moving to any list pane also leaves zoom.
	apply_action(&state, .Zoom)
	apply_action(&state, .Pane_2)
	testing.expect(t, !state.zoom)
	testing.expect_value(t, state.focus, Panel.Branches)
	apply_action(&state, .Zoom)
	apply_action(&state, .Focus_Out) // Esc
	testing.expect(t, !state.zoom)
	testing.expect_value(t, state.focus, Panel.Branches)
}

@(test)
test_global_actions :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	state.views[.Status].tree = true

	// These work from every pane (and from the diff): nothing about them depends on focus.
	global := []Action{.Commit, .Stage_All, .Push, .Pull, .Sub_Prev, .Sub_Next, .Stage, .Checkout, .Fold, .Unfold, .Refresh, .Zoom, .Maximize, .Help, .Quit}
	for focus in ([]Panel{.Status, .Branches, .Commits, .Stash, .Detail}) {
		set_focus(&state, focus)
		for a in global {
			testing.expectf(t, action_available(&state, a), "%v unavailable with focus on %v", a, focus)
		}
	}

	// Fold keys need a tree to act on.
	state.views[.Status].tree = false
	testing.expect(t, !action_available(&state, .Fold) && !action_available(&state, .Unfold))
	state.views[.Status].tree = true

	// Only "the selection here" and focus movement depend on where focus is.
	set_focus(&state, .Status)
	testing.expect(t, action_available(&state, .Activate)) // Space stages in the Status pane
	set_focus(&state, .Branches)
	testing.expect(t, action_available(&state, .Activate)) // ... and checks out in Branches
	set_focus(&state, .Commits)
	testing.expect(t, !action_available(&state, .Activate)) // commits have no primary action yet
	testing.expect(t, action_available(&state, .Focus_Out))
	set_focus(&state, .Stash)
	testing.expect(t, action_available(&state, .Activate)) // Space applies the selected stash
	testing.expect(t, !action_available(&state, .Focus_Out))
	apply_action(&state, .Focus_In)
	testing.expect_value(t, context_pane(&state), Panel.Stash)
	testing.expect(t, !action_available(&state, .Focus_In)) // already in the diff
	set_focus(&state, .Status)
	apply_action(&state, .Focus_In)
	testing.expect(t, action_available(&state, .Activate)) // Space still stages while reading a change's diff
}

@(test)
test_refs_tabs_from_any_pane :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// [ and ] switch the Branches pane's tab without moving focus there.
	set_focus(&state, .Status)
	testing.expect_value(t, ref_view_id(&state), View_Id.Local)
	apply_action(&state, .Sub_Next)
	testing.expect_value(t, ref_view_id(&state), View_Id.Remote)
	testing.expect_value(t, state.focus, Panel.Status)
	set_focus(&state, .Stash)
	apply_action(&state, .Sub_Next)
	testing.expect_value(t, ref_view_id(&state), View_Id.Tags)
	apply_action(&state, .Sub_Next) // wraps
	testing.expect_value(t, ref_view_id(&state), View_Id.Local)
	apply_action(&state, .Sub_Prev) // wraps backwards
	testing.expect_value(t, ref_view_id(&state), View_Id.Tags)
	set_focus(&state, .Commits)
	apply_action(&state, .Sub_Prev)
	testing.expect_value(t, ref_view_id(&state), View_Id.Remote)
	testing.expect_value(t, state.focus, Panel.Commits)
	// The pane shows the new tab whether or not it has focus.
	testing.expect_value(t, pane_view_id(&state, .Branches), View_Id.Remote)

	// Before a repository is open the git actions are harmless no-ops from any pane.
	for focus in ([]Panel{.Status, .Branches, .Commits, .Stash, .Detail}) {
		set_focus(&state, focus)
		for a in ([]Action{.Commit, .Stage_All, .Push, .Pull, .Stage, .Checkout, .Activate}) { apply_action(&state, a) }
		testing.expect_value(t, len(state.activity), 0)
		testing.expect_value(t, state.modal.kind, Modal_Kind.None)
	}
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

	// On a file row, fold keys do nothing; from another pane they act on the Status tree.
	status.list_state.selected = 2
	apply_action(&state, .Fold)
	testing.expect_value(t, len(status.items), total)
	status.list_state.selected = 0
	set_focus(&state, .Branches)
	apply_action(&state, .Fold)
	testing.expect(t, len(status.items) < total)
	set_focus(&state, .Stash)
	apply_action(&state, .Unfold)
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
test_pane_constraints :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// Status, Branches and Commits are always equal shares; only Stash differs.
	for focus in ([]Panel{.Status, .Branches, .Commits}) {
		set_focus(&state, focus)
		cs := pane_constraints(&state, 40)
		for p in ([]Panel{.Status, .Branches, .Commits}) {
			f, is_fill := cs[int(p)].(tui.Fill)
			testing.expect(t, is_fill && f == 1, PANE_NAMES[p])
		}
		stash, is_len := cs[int(Panel.Stash)].(tui.Length)
		testing.expect(t, is_len && int(stash) == STASH_COLLAPSED) // one line + borders
	}

	// Focusing Stash expands it (a third of the column, others keep >= 4 rows each).
	set_focus(&state, .Stash)
	big, _ := pane_constraints(&state, 40)[int(Panel.Stash)].(tui.Length)
	testing.expect_value(t, int(big), 13)
	short, _ := pane_constraints(&state, 20)[int(Panel.Stash)].(tui.Length)
	testing.expect(t, int(short) >= STASH_COLLAPSED && int(short) <= 20 - 3 * 4)
	// ... and so does the diff while it belongs to the stash list.
	apply_action(&state, .Focus_In)
	testing.expect_value(t, state.focus, Panel.Detail)
	again, _ := pane_constraints(&state, 40)[int(Panel.Stash)].(tui.Length)
	testing.expect_value(t, int(again), 13)
}

@(test)
test_layout_config :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cfg := config_parse("left_width = 50\n", {left_width = 38})
	defer config_destroy(&cfg)
	testing.expect_value(t, cfg.left_width, 50)
	testing.expect_value(t, len(cfg.warnings), 0)

	bad := config_parse("left_width = 5\nleft_width = lots\nleft_width = 90\n", {left_width = 38})
	defer config_destroy(&bad)
	testing.expect_value(t, bad.left_width, 38) // out-of-range values keep the default
	testing.expect_value(t, len(bad.warnings), 3)
}

@(test)
test_layout_geometry :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	buf := tui.buffer_new(tui.Rect{0, 0, 100, 40})
	defer tui.buffer_free(&buf)
	lists := []Panel{.Status, .Branches, .Commits, .Stash}

	// Four lists stack top to bottom with no gaps; the diff fills the right.
	render(&state, &buf)
	f := &state.frame
	for p in lists { testing.expect(t, f.rects[p].width == f.rects[.Status].width) }
	testing.expect_value(t, f.rects[.Branches].y, f.rects[.Status].y + f.rects[.Status].height)
	testing.expect_value(t, f.rects[.Commits].y, f.rects[.Branches].y + f.rects[.Branches].height)
	testing.expect_value(t, f.rects[.Stash].y, f.rects[.Commits].y + f.rects[.Commits].height)
	testing.expect_value(t, f.rects[.Detail].x, f.rects[.Status].x + f.rects[.Status].width)
	testing.expect(t, f.rects[.Status].width >= 36 && f.rects[.Status].width <= 40) // 38% of the 98 inner columns

	// Focus never changes the size of Status, Branches or Commits; Stash is one line.
	set_focus(&state, .Status)
	render(&state, &buf)
	heights: [Panel]u16
	for p in lists { heights[p] = f.rects[p].height }
	testing.expect_value(t, int(heights[.Stash]), STASH_COLLAPSED)
	testing.expect_value(t, f.inners[.Stash].height, 1)
	for focus in ([]Panel{.Branches, .Commits, .Detail}) {
		set_focus(&state, focus if focus != .Detail else .Commits)
		if focus == .Detail { apply_action(&state, .Focus_In) }
		render(&state, &buf)
		for p in lists { testing.expect_value(t, f.rects[p].height, heights[p]) }
	}

	// Focusing Stash expands it and the other three give the rows back; nothing else changes.
	set_focus(&state, .Stash)
	render(&state, &buf)
	testing.expect(t, f.rects[.Stash].height > STASH_COLLAPSED)
	total := 0
	for p in lists { total += int(f.rects[p].height) }
	testing.expect_value(t, total, int(f.rects[.Detail].height))
	for p in ([]Panel{.Status, .Branches, .Commits}) { testing.expect(t, f.rects[p].height >= 4, PANE_NAMES[p]) }
	// The three upper lists stay equal to each other (within a row of rounding).
	testing.expect(t, abs(int(f.rects[.Status].height) - int(f.rects[.Commits].height)) <= 1)

	// left_width is honoured.
	set_focus(&state, .Status)
	state.left_width = 60
	render(&state, &buf)
	testing.expect(t, f.rects[.Status].width >= 58 && f.rects[.Status].width <= 60)
	state.left_width = 38

	// Zoom hands the whole content area to the diff.
	apply_action(&state, .Zoom)
	render(&state, &buf)
	testing.expect(t, tui.rect_is_empty(f.rects[.Status]) && tui.rect_is_empty(f.rects[.Stash]))
	testing.expect_value(t, f.rects[.Detail].width, 98)
	apply_action(&state, .Zoom)

	// A tiny terminal still lays out without panicking.
	small := tui.buffer_new(tui.Rect{0, 0, 40, 12})
	defer tui.buffer_free(&small)
	render(&state, &small)
	testing.expect(t, f.rects[.Status].height >= 1)
}

@(test)
test_maximize :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	buf := tui.buffer_new(tui.Rect{0, 0, 100, 40})
	defer tui.buffer_free(&buf)
	lists := []Panel{.Status, .Branches, .Commits, .Stash}

	render(&state, &buf)
	normal_width := state.frame.rects[.Status].width
	column_height := int(state.frame.rects[.Detail].height)

	// "." gives the focused list the whole left column; the others disappear.
	set_focus(&state, .Branches)
	apply_action(&state, .Maximize)
	testing.expect(t, state.maximized)
	render(&state, &buf)
	f := &state.frame
	testing.expect_value(t, int(f.rects[.Branches].height), column_height)
	testing.expect_value(t, f.rects[.Branches].width, normal_width)
	for p in ([]Panel{.Status, .Commits, .Stash}) { testing.expect(t, tui.rect_is_empty(f.rects[p]), PANE_NAMES[p]) }
	testing.expect(t, f.inners[.Branches].height > 20)
	testing.expect_value(t, f.rects[.Detail].x, f.rects[.Branches].x + f.rects[.Branches].width) // the diff stays on the right

	// Tab and the number keys switch which list is maximized; the mode stays on.
	for want in ([]Panel{.Commits, .Stash, .Status, .Branches}) {
		apply_action(&state, .Pane_Next)
		render(&state, &buf)
		testing.expect(t, state.maximized)
		testing.expect_value(t, int(f.rects[want].height), column_height)
		for p in lists { if p != want { testing.expect(t, tui.rect_is_empty(f.rects[p])) } }
	}
	apply_action(&state, .Pane_Prev)
	apply_action(&state, .Pane_3)
	render(&state, &buf)
	testing.expect_value(t, state.focus, Panel.Commits)
	testing.expect_value(t, int(f.rects[.Commits].height), column_height)
	apply_action(&state, .Pane_4)
	render(&state, &buf)
	testing.expect_value(t, int(f.rects[.Stash].height), column_height) // a maximized Stash shows all of its rows

	// The diff keeps showing the maximized list's selection, also while it has focus.
	apply_action(&state, .Focus_In)
	render(&state, &buf)
	testing.expect_value(t, state.focus, Panel.Detail)
	testing.expect_value(t, int(f.rects[.Stash].height), column_height)
	apply_action(&state, .Focus_Out) // back to the list; still maximized
	testing.expect(t, state.maximized)

	// Esc on a list leaves maximize mode, and "." toggles it as well.
	apply_action(&state, .Focus_Out)
	testing.expect(t, !state.maximized)
	render(&state, &buf)
	testing.expect(t, f.rects[.Stash].height > STASH_COLLAPSED) // Stash is still focused, so it is expanded
	set_focus(&state, .Status)
	render(&state, &buf)
	testing.expect_value(t, int(f.rects[.Stash].height), STASH_COLLAPSED)
	apply_action(&state, .Maximize)
	apply_action(&state, .Maximize)
	testing.expect(t, !state.maximized)

	// Zoom and maximize are independent: leaving zoom returns to the maximized layout.
	apply_action(&state, .Maximize)
	apply_action(&state, .Zoom)
	render(&state, &buf)
	testing.expect(t, tui.rect_is_empty(f.rects[.Stash]))
	apply_action(&state, .Zoom)
	render(&state, &buf)
	testing.expect(t, state.maximized)
	testing.expect_value(t, int(f.rects[state.focus].height), column_height)
}

@(test)
test_key_spec_round_trips :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Every default binding, written out and read back, is the same key.
	for info in KEY_INFO {
		if info.name == "" { continue }
		keys, ok := keys_parse_list(info.keys, context.temp_allocator)
		testing.expect(t, ok, info.name)
		for ke in keys {
			spec := key_spec(ke)
			back, ok2 := key_parse(spec)
			testing.expectf(t, ok2 && back == ke, "%s: %v -> %q -> %v", info.name, ke, spec, back)
		}
	}
	// Plus keys a user might press: modifiers, punctuation that is special in the file, function and navigation keys.
	pressed := []tui.Key_Event{
		{key = .Char, char = 'k', mods = {.Ctrl}}, {key = .Char, char = 'x', mods = {.Alt}}, {key = .Char, char = 'G'},
		{key = .Char, char = ' '}, {key = .Char, char = ','}, {key = .Char, char = '+'}, {key = .Char, char = '#'},
		{key = .Char, char = '.'}, {key = .Char, char = '?'}, {key = .Char, char = 'é'}, {key = .Char, char = ',', mods = {.Ctrl}},
		{key = .Enter, mods = {.Alt}}, {key = .Up, mods = {.Shift}}, {key = .Left, mods = {.Ctrl}}, {key = .Page_Down},
		{key = .Home}, {key = .End, mods = {.Ctrl}}, {key = .Delete}, {key = .Insert}, {key = .Backspace}, {key = .Tab},
		{key = .Back_Tab, mods = {.Shift}}, {key = .F1}, {key = .F7}, {key = .F12, mods = {.Ctrl}}, {key = .Escape},
	}
	for ke in pressed {
		spec := key_spec(ke)
		back, ok := key_parse(spec)
		testing.expectf(t, ok && back == ke, "%v -> %q -> %v", ke, spec, back)
	}
	testing.expect_value(t, key_spec({key = .Char, char = 'k', mods = {.Ctrl}}), "ctrl+k")
	testing.expect_value(t, key_spec({key = .Char, char = ' '}), "space")
	testing.expect_value(t, key_spec({key = .Back_Tab, mods = {.Shift}}), "backtab")
	testing.expect_value(t, key_spec({key = .Char, char = 'G', mods = {.Shift}}), "G") // terminals sometimes add Shift to capitals
	testing.expect_value(t, key_list_spec({}), "none")
	testing.expect_value(t, key_list_spec({{key = .Char, char = 'j'}, {key = .Down}}), "j, down")
}
