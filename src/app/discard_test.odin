package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(private = "file")
discard_status :: proc() -> git.Status {
	return git.status_parse(strings.clone(strings.concatenate({
		"1 .M N... 100644 100644 100644 a b src/mod.odin\x00",
		"1 M. N... 100644 100644 100644 a b src/staged.odin\x00",
		"1 A. N... 000000 100644 100644 a b src/new.odin\x00",
		"? src/loose.odin\x00",
		"1 .M N... 100644 100644 100644 a b docs/guide.md\x00",
		"u UU N... 100644 100644 100644 100644 a b c docs/conflict.md\x00",
	}, context.temp_allocator)))
}

@(private = "file")
discard_state :: proc(tree: bool) -> App_State {
	state := app_init()
	state.repo = .Ready
	state.repo_dir = strings.clone("/nonexistent-gitgud-test")
	state.views[.Status].tree = tree
	view_set_source(&state.views[.Status], discard_status())
	return state
}

@(private = "file")
select_row_with :: proc(v: ^View, folder, text: string) -> bool {
	for item, i in v.items {
		if folder != "" && view_folder(v, i) == folder { v.list_state.selected = i; return true }
		if folder == "" && strings.contains(item.text, text) { v.list_state.selected = i; return true }
	}
	return false
}

@(test)
test_discard_asks_before_doing_anything :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := discard_state(false)
	defer app_destroy(&state)
	testing.expect(t, select_row_with(&state.views[.Status], "", "mod.odin"))

	apply_action(&state, .Discard)
	testing.expect_value(t, state.modal.kind, Modal_Kind.Confirm)
	testing.expect(t, state.modal.strict, "a destructive question is strict")
	testing.expect_value(t, state.modal.job.kind, Task_Kind.Discard)
	testing.expect(t, strings.contains(state.modal.body, "src/mod.odin"))
	testing.expect(t, strings.contains(state.modal.body, "cannot be undone"))
	testing.expect_value(t, len(state.modal.job.plan.restore), 1)
	testing.expect_value(t, state.modal.job.plan.restore[0], "src/mod.odin")
	testing.expect_value(t, len(state.activity), 0) // nothing runs before the answer

	// Enter does not confirm it (too easy to press by habit) ...
	handle_key(&state, tui.Key_Event{key = .Enter})
	testing.expect_value(t, state.modal.kind, Modal_Kind.Confirm)
	testing.expect_value(t, len(state.activity), 0)
	// ... n, Esc and q refuse it ...
	for refuse in ([]tui.Key_Event{{key = .Char, char = 'n'}, {key = .Escape}, {key = .Char, char = 'q'}}) {
		handle_key(&state, refuse)
		testing.expect_value(t, state.modal.kind, Modal_Kind.None)
		testing.expect_value(t, len(state.activity), 0)
		apply_action(&state, .Discard)
		testing.expect_value(t, state.modal.kind, Modal_Kind.Confirm)
	}
	// ... and `y` accepts: here another change is in flight, so the answer is "busy" (and the dialog still closes).
	state.mutating = .Push
	handle_key(&state, tui.Key_Event{key = .Char, char = 'y'})
	testing.expect_value(t, state.modal.kind, Modal_Kind.None)
	testing.expect_value(t, len(state.activity), 0)
	testing.expect(t, strings.contains(state.status, "Busy"), state.status)
}

@(test)
test_discard_what_is_selected :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := discard_state(false)
	defer app_destroy(&state)
	v := &state.views[.Status]

	// A new file (added to the index) is removed; an untracked one deleted; both say so.
	testing.expect(t, select_row_with(v, "", "new.odin"))
	apply_action(&state, .Discard)
	testing.expect_value(t, len(state.modal.job.plan.remove), 1)
	testing.expect(t, strings.contains(state.modal.body, "Remove the new file"), state.modal.body)
	modal_close(&state)

	testing.expect(t, select_row_with(v, "", "loose.odin"))
	apply_action(&state, .Discard)
	testing.expect_value(t, len(state.modal.job.plan.clean), 1)
	testing.expect(t, strings.contains(state.modal.body, "Delete the untracked file \"src/loose.odin\""), state.modal.body)
	modal_close(&state)

	// A staged file goes back to the last commit, staged changes included.
	testing.expect(t, select_row_with(v, "", "staged.odin"))
	apply_action(&state, .Discard)
	testing.expect(t, strings.contains(state.modal.body, "staged changes are discarded too"), state.modal.body)
	modal_close(&state)

	// A conflicted file is never discarded from here.
	testing.expect(t, select_row_with(v, "", "conflict.md"))
	apply_action(&state, .Discard)
	testing.expect_value(t, state.modal.kind, Modal_Kind.None)
	testing.expect(t, strings.contains(state.status, "resolve the conflict"), state.status)
}

@(test)
test_discard_a_folder :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := discard_state(true)
	defer app_destroy(&state)
	v := &state.views[.Status]

	testing.expect(t, select_row_with(v, "src", ""))
	apply_action(&state, .Discard)
	testing.expect_value(t, state.modal.kind, Modal_Kind.Confirm)
	plan := state.modal.job.plan
	// Everything under src/ and nothing else: 2 restored, 1 new file removed, 1 untracked deleted.
	testing.expect_value(t, len(plan.restore), 2)
	testing.expect_value(t, len(plan.remove), 1)
	testing.expect_value(t, len(plan.clean), 1)
	for list in ([][]string{plan.restore, plan.remove, plan.clean}) {
		for path in list { testing.expectf(t, strings.has_prefix(path, "src/"), "%s is outside the folder", path) }
	}
	body := state.modal.body
	testing.expect(t, strings.has_prefix(body, "Discard all changes in \"src/\"?"), body)
	testing.expect(t, strings.contains(body, "2 files go back to the last commit"), body)
	testing.expect(t, strings.contains(body, "1 new file is removed"), body)
	testing.expect(t, strings.contains(body, "1 untracked file is deleted"), body)
	modal_close(&state)

	// docs/ has one ordinary change and one conflict: the conflict is reported, not touched.
	testing.expect(t, select_row_with(v, "docs", ""))
	apply_action(&state, .Discard)
	testing.expect_value(t, len(state.modal.job.plan.restore), 1)
	testing.expect_value(t, state.modal.job.plan.skipped, 1)
	testing.expect(t, strings.contains(state.modal.body, "1 conflicted file is left alone"), state.modal.body)
}

@(test)
test_discard_messages :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	rename := discard_message("new.txt", false, git.Discard_Plan{restore = []string{"old.txt"}, remove = []string{"new.txt"}})
	testing.expect(t, strings.contains(rename, "Undo the rename of \"old.txt\" → \"new.txt\""), rename)
	one := discard_message("x", true, git.Discard_Plan{restore = []string{"a", "b", "c"}})
	testing.expect(t, strings.contains(one, "3 files go back"), one)
	single := discard_message("x", true, git.Discard_Plan{clean = []string{"a"}})
	testing.expect(t, strings.contains(single, "1 untracked file is deleted") && !strings.contains(single, "go back"), single)
}

@(test)
test_discard_only_in_the_status_pane :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := discard_state(false)
	defer app_destroy(&state)
	testing.expect(t, select_row_with(&state.views[.Status], "", "mod.odin"))

	// A destructive key must not act on a list you are not looking at.
	for focus in ([]Panel{.Branches, .Commits, .Stash}) {
		set_focus(&state, focus)
		testing.expectf(t, !action_available(&state, .Discard), "discard available with focus on %v", focus)
		apply_action(&state, .Discard)
		testing.expect_value(t, state.modal.kind, Modal_Kind.None)
	}
	set_focus(&state, .Status)
	testing.expect(t, action_available(&state, .Discard))
	// Reading the file's diff (focus on the detail) is still "the Status pane".
	apply_action(&state, .Focus_In)
	testing.expect(t, action_available(&state, .Discard))
	modal_close(&state)

	// The default key is d (the contextual "delete", which means discard here).
	keys, _ := keys_parse_list(KEY_INFO[.Delete].keys, context.temp_allocator)
	testing.expect_value(t, len(keys), 1)
	testing.expect(t, keys[0] == tui.Key_Event{key = .Char, char = 'd'})
	apply_action(&state, .Delete) // ... and it asks, like the explicit command
	testing.expect_value(t, state.modal.kind, Modal_Kind.Confirm)
	testing.expect_value(t, state.modal.job.kind, Task_Kind.Discard)
}

@(test)
test_discard_failure_is_reported :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	state.mutating = .Discard
	append(&state.activity, Activity{.Discard, .Status})
	res := new(Result)
	res.kind, res.err = .Discard, strings.clone("error: pathspec 'x' did not match any file(s) known to git")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Discard), res})
	testing.expect_value(t, state.mutating, Task_Kind.None)
	testing.expect_value(t, state.modal.kind, Modal_Kind.Message)
	testing.expect_value(t, state.modal.title, " Discard failed ")
	testing.expect(t, strings.contains(state.modal.body, "did not match"))
	testing.expect_value(t, len(state.activity), 0)
}
