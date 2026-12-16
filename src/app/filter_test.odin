package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(private = "file")
filter_state :: proc(tree: bool) -> App_State {
	state := app_init()
	state.repo = .Ready
	state.views[.Status].tree = tree
	view_set_source(&state.views[.Status], git.status_parse(strings.clone(strings.concatenate({
		"1 .M N... 100644 100644 100644 a b src/app/State.odin\x00",
		"1 .M N... 100644 100644 100644 a b src/app/tasks.odin\x00",
		"1 .M N... 100644 100644 100644 a b src/tui/style.odin\x00",
		"1 .M N... 100644 100644 100644 a b docs/README.md\x00",
		"? notes.txt\x00",
	}, context.temp_allocator))))
	view_set_source(&state.views[.Commits], git.log_parse(strings.clone(
		"aaa1111\x1fAda Lovelace\x1f1700000000\x1fHEAD -> main\x1fFix the parser\x00" +
		"bbb2222\x1fGrace Hopper\x1f1700000000\x1f\x1fAdd a compiler\x00" +
		"ccc3333\x1fAda Lovelace\x1f1700000000\x1f\x1fTweak the engine\x00",
	)))
	view_set_source(&state.views[.Local], git.refs_parse(strings.clone(
		"refs/heads/main\x1fmain\x1fa\x1f*\x1f\x1f\x1f2\x1fs\n" + "refs/heads/feature/login\x1ffeature/login\x1fb\x1f \x1f\x1f\x1f1\x1fs\n",
	)))
	view_set_source(&state.views[.Stashes], git.stash_parse(strings.clone(
		"stash@{0}\x1f1700000000\x1fWIP on main: experiment\x1faa\x00stash@{1}\x1f1600000000\x1fOn main: scrollbar\x1fbb\x00",
	)))
	return state
}

@(private = "file")
texts :: proc(v: ^View) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	for item in v.items { append(&out, strings.trim_space(item.text)) }
	return out[:]
}

@(test)
test_filter_rows_flat :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := filter_state(false)
	defer app_destroy(&state)
	v := &state.views[.Status]
	testing.expect_value(t, len(v.items), 5)

	// Matching is case-insensitive substring, on the whole path.
	view_set_filter(v, "STATE")
	testing.expect_value(t, len(v.items), 1)
	testing.expect(t, strings.contains(v.items[0].text, "src/app/State.odin"))
	view_set_filter(v, "app/")
	testing.expect_value(t, len(v.items), 2) // a directory name in the path matches
	view_set_filter(v, "odin")
	testing.expect_value(t, len(v.items), 3)

	// Rows still map to the right source entries (so staging / diffs act on the right file).
	for row in 0 ..< len(v.items) {
		s := v.source.(git.Status)
		testing.expect(t, strings.contains(s.entries[view_src(v, row)].path, "odin"))
		testing.expect(t, strings.contains(v.items[row].text, s.entries[view_src(v, row)].path))
	}

	// No match: an empty list that says why. Clearing brings everything back.
	view_set_filter(v, "zzz")
	testing.expect_value(t, len(v.items), 0)
	view_set_filter(v, "")
	testing.expect_value(t, len(v.items), 5)
	testing.expect_value(t, v.filter, "")
}

@(test)
test_filter_status_tree :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := filter_state(true)
	defer app_destroy(&state)
	v := &state.views[.Status]

	// A fold hides rows ... until a filter looks for something inside it.
	view_toggle_folder(v, "src")
	all_rows := len(v.items)
	testing.expect(t, all_rows < 9, "src is folded")
	view_set_filter(v, "style")
	rows := texts(v)
	testing.expect_value(t, len(rows), 3) // src/, tui/, style.odin: the match and the folders above it, shown open
	testing.expect(t, strings.contains(rows[0], "src/") && strings.contains(rows[1], "tui/") && strings.contains(rows[2], "style.odin"), strings.join(rows, " | ", context.temp_allocator))
	testing.expect(t, v.folders[0] == "src" && v.folders[1] == "src/tui" && v.folders[2] == "")
	testing.expect_value(t, view_src(v, 0), -1) // folder rows have no source entry
	testing.expect(t, view_src(v, 2) >= 0)

	// Folders without a match disappear; with the filter gone the fold is back.
	view_set_filter(v, "readme")
	rows = texts(v)
	testing.expect_value(t, len(rows), 2) // docs/ and README.md
	view_set_filter(v, "")
	testing.expect_value(t, len(v.items), all_rows)
}

@(test)
test_filter_other_lists :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := filter_state(false)
	defer app_destroy(&state)

	commits := &state.views[.Commits]
	view_set_filter(commits, "ada") // the author counts
	testing.expect_value(t, len(commits.items), 2)
	view_set_filter(commits, "bbb22") // so does the hash
	testing.expect_value(t, len(commits.items), 1)
	view_set_filter(commits, "main") // and the branch names shown next to it
	testing.expect_value(t, len(commits.items), 1)
	view_set_filter(commits, "compiler")
	testing.expect_value(t, view_key(commits, 0), "bbb2222")

	refs := &state.views[.Local]
	view_set_filter(refs, "login")
	testing.expect_value(t, len(refs.items), 1)
	testing.expect_value(t, view_key(refs, 0), "refs/heads/feature/login")

	stashes := &state.views[.Stashes]
	view_set_filter(stashes, "scroll")
	testing.expect_value(t, len(stashes.items), 1)
	testing.expect_value(t, view_key(stashes, 0), "stash@{1}")

	// The filter survives a reload of the list.
	view_set_source(stashes, git.stash_parse(strings.clone("stash@{0}\x1f1\x1fOn main: scrollbar again\x1fcc\x00stash@{1}\x1f1\x1fother\x1fdd\x00")))
	testing.expect_value(t, len(stashes.items), 1)
}

@(test)
test_filter_keyboard_flow :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := filter_state(false)
	defer app_destroy(&state)
	set_focus(&state, .Status)
	v := &state.views[.Status]

	// / opens the prompt on the focused list; typing narrows it live.
	handle_key(&state, tui.Key_Event{key = .Char, char = '/'})
	testing.expect(t, state.filtering)
	testing.expect_value(t, state.filter_view, View_Id.Status)
	for r in "tasks" { handle_key(&state, tui.Key_Event{key = .Char, char = r}) }
	testing.expect_value(t, len(v.items), 1)
	testing.expect_value(t, v.filter, "tasks")
	// Keys that would act while typing are text instead: 'q' does not quit, 'j' does not move.
	quit := handle_key(&state, tui.Key_Event{key = .Char, char = 'q'})
	testing.expect(t, !quit)
	testing.expect_value(t, v.filter, "tasksq")
	handle_key(&state, tui.Key_Event{key = .Backspace})
	testing.expect_value(t, v.filter, "tasks")

	// The prompt and a marker in the title are drawn.
	buf := tui.buffer_new(tui.Rect{0, 0, 100, 30})
	defer tui.buffer_free(&buf)
	render(&state, &buf)
	text := screen_text(&buf)
	testing.expect(t, strings.contains(text, "/tasks"), "the prompt shows what is typed")
	testing.expect(t, strings.contains(text, "1 Status · /tasks"), "the title marks the filtered list")

	// Enter keeps the filter and returns to normal keys; Esc then clears it before it moves focus.
	handle_key(&state, tui.Key_Event{key = .Enter})
	testing.expect(t, !state.filtering)
	testing.expect_value(t, len(v.items), 1)
	testing.expect(t, action_available(&state, .Focus_Out), "Esc has something to do: clear the filter")
	handle_key(&state, tui.Key_Event{key = .Escape})
	testing.expect_value(t, v.filter, "")
	testing.expect_value(t, len(v.items), 5)
	testing.expect_value(t, state.focus, Panel.Status) // focus did not move

	// Esc inside the prompt clears the filter and closes it.
	handle_key(&state, tui.Key_Event{key = .Char, char = '/'})
	handle_key(&state, tui.Key_Event{key = .Char, char = 'x'})
	handle_key(&state, tui.Key_Event{key = .Escape})
	testing.expect(t, !state.filtering)
	testing.expect_value(t, v.filter, "")

	// Re-opening edits the current filter; Ctrl+C still quits.
	view_set_filter(v, "odin")
	handle_key(&state, tui.Key_Event{key = .Char, char = '/'})
	testing.expect_value(t, tui.text_edit_string(&state.filter_edit, context.temp_allocator), "odin")
	testing.expect(t, handle_key(&state, tui.Key_Event{key = .Char, char = 'c', mods = {.Ctrl}}))
}

@(test)
test_filter_scope :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := filter_state(false)
	defer app_destroy(&state)

	// Each list has its own filter; / acts on the list you are in.
	set_focus(&state, .Stash)
	apply_action(&state, .Filter)
	testing.expect_value(t, state.filter_view, View_Id.Stashes)
	handle_key(&state, tui.Key_Event{key = .Char, char = 'w'})
	handle_key(&state, tui.Key_Event{key = .Enter})
	testing.expect_value(t, len(state.views[.Stashes].items), 1)
	testing.expect_value(t, len(state.views[.Status].items), 5) // untouched
	set_focus(&state, .Status)
	testing.expect_value(t, focused_list_filter(&state), "")
	set_focus(&state, .Stash)
	testing.expect_value(t, focused_list_filter(&state), "w")

	// The Branches pane filters whichever tab it shows.
	set_focus(&state, .Branches)
	apply_action(&state, .Filter)
	testing.expect_value(t, state.filter_view, View_Id.Local)
	handle_key(&state, tui.Key_Event{key = .Escape})

	// While reading a file's diff the filter still belongs to the list that diff came from.
	set_focus(&state, .Status)
	apply_action(&state, .Focus_In)
	testing.expect(t, action_available(&state, .Filter))
	apply_action(&state, .Filter)
	testing.expect_value(t, state.filter_view, View_Id.Status)
	handle_key(&state, tui.Key_Event{key = .Escape})

	// Filtering the commits must not page the whole history in because few rows are listed.
	commits := &state.views[.Commits]
	commits.limit, commits.exhausted = COMMITS_PAGE, false
	testing.expect(t, commits_want_more(commits), "an unfiltered short list near its end wants more")
	view_set_filter(commits, "ada")
	testing.expect(t, !commits_want_more(commits))
}
