package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(private = "file")
stash_state :: proc() -> App_State {
	state := new_test_state()
	state.repo = .Ready
	state.repo_dir = strings.clone("/nonexistent-gitgud-test")
	view_set_source(&state.views[.Stashes], git.stash_parse(strings.clone(
		"stash@{0}\x1f1700000000\x1fWIP on main: abc1234 newest\x1faaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\x00" +
		"stash@{1}\x1f1600000000\x1fOn main: older one\x1fbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\x00",
	)))
	set_focus(&state, .Stash)
	return state
}

@(test)
test_stash_drop_and_pop_ask_first :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := stash_state()
	defer app_destroy(&state)
	state.views[.Stashes].list_state.selected = 1 // the older stash

	// d drops; it is a strict question that names the stash and says how to get it back.
	handle_key(&state, tui.Key_Event{key = .Char, char = 'd'})
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.Confirm)
	testing.expect(t, state.confirm_modal.strict)
	testing.expect_value(t, state.confirm_modal.job.kind, Task_Kind.Stash)
	testing.expect_value(t, state.confirm_modal.job.stash_op, git.Stash_Op.Drop)
	// The job carries the stash's commit hash, not its position.
	testing.expect_value(t, state.confirm_modal.job.ref, "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
	testing.expect(t, strings.contains(state.confirm_modal.body, "stash@{1}") && strings.contains(state.confirm_modal.body, "older one"), state.confirm_modal.body)
	testing.expect(t, strings.contains(state.confirm_modal.body, "git stash store bbbbbbbbbbbb"), state.confirm_modal.body)
	testing.expect_value(t, len(state.activity), 0)
	handle_key(&state, tui.Key_Event{key = .Enter}) // Enter does not confirm a drop
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.Confirm)
	handle_key(&state, tui.Key_Event{key = .Char, char = 'n'})
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.None)

	// u pops: a normal question (Enter confirms), because it only adds changes and keeps the stash on conflict.
	handle_key(&state, tui.Key_Event{key = .Char, char = 'u'})
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.Confirm)
	testing.expect(t, !state.confirm_modal.strict)
	testing.expect_value(t, state.confirm_modal.job.stash_op, git.Stash_Op.Pop)
	testing.expect(t, strings.contains(state.confirm_modal.body, "conflicts the stash is kept"))
	modal_close(&state)
}

@(test)
test_stash_apply_runs_at_once :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := stash_state()
	defer app_destroy(&state)
	state.mutating = .Push // so nothing really starts: the busy guard answers instead

	// Space applies the selected stash without a question (it can be undone).
	handle_key(&state, tui.Key_Event{key = .Char, char = ' '})
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.None)
	testing.expect(t, strings.contains(state.status, "Busy"), state.status) // it tried to run
	// The explicit commands exist for the palette too.
	delete(state.status)
	state.status = ""
	apply_action(&state, .Stash_Apply)
	testing.expect(t, strings.contains(state.status, "Busy"))
}

@(test)
test_stash_keys_only_in_the_stash_pane :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := stash_state()
	defer app_destroy(&state)
	for focus in ([]Panel{.Status, .Branches, .Commits}) {
		set_focus(&state, focus)
		for a in ([]Action{.Stash_Apply, .Stash_Pop, .Stash_Drop}) { testing.expectf(t, !action_available(&state, a), "%v available in %v", a, focus) }
		apply_action(&state, .Stash_Drop)
		testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.None)
	}
	set_focus(&state, .Stash)
	for a in ([]Action{.Stash_Apply, .Stash_Pop, .Stash_Drop, .Delete}) { testing.expectf(t, action_available(&state, a), "%v unavailable in the Stash pane", a) }
	// Reading the stash's diff keeps it the Stash pane.
	apply_action(&state, .Focus_In)
	testing.expect(t, action_available(&state, .Stash_Drop))

	// With no stashes nothing happens.
	empty := new_test_state()
	defer app_destroy(&empty)
	empty.repo = .Ready
	set_focus(&empty, .Stash)
	apply_action(&empty, .Stash_Drop)
	testing.expect_value(t, empty.confirm_modal.kind, Modal_Kind.None)
}

@(test)
test_stash_result_handling :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := new_test_state()
	defer app_destroy(&state)
	state.mutating = .Stash
	append(&state.activity, Activity{.Stash, .Stashes})
	res := new(Result)
	res.kind, res.stash_op, res.err = .Stash, .Pop, strings.clone("CONFLICT (content): Merge conflict in a.txt\nThe stash entry is kept in case you need it again.")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Stash), res})
	testing.expect_value(t, state.mutating, Task_Kind.None)
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.Message)
	testing.expect_value(t, state.confirm_modal.title, " Stash: popping failed ")
	testing.expect(t, strings.contains(state.confirm_modal.body, "kept"))
}
