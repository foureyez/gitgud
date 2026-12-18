package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(test)
test_amend_opens_a_prefilled_form :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := new_test_state()
	defer app_destroy(&state)
	state.repo = .Ready

	// A (shift+a) reads the last commit's message in the background ...
	state.mutating = .None
	handle_key(&state, tui.Key_Event{key = .Char, char = 'A'})
	testing.expect_value(t, len(state.activity), 1)
	testing.expect_value(t, state.activity[0].kind, Task_Kind.Last_Message)
	testing.expect_value(t, state.mutating, Task_Kind.None) // reading is not a repository change
	shutdown_tasks(&state) // it really started: wait for the worker and free its result before going on

	// ... and when it arrives, opens the commit form with subject and body filled in.
	res := new(Result)
	res.kind, res.text = .Last_Message, strings.clone("Fix the thing\n\nIt was broken because\nof two reasons.")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Last_Message), res})
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.Commit)
	testing.expect_value(t, state.confirm_modal.title, " Amend last commit ")
	form := &state.confirm_modal.form
	testing.expect(t, form.amend)
	testing.expect_value(t, tui.text_edit_string(&form.subject, context.temp_allocator), "Fix the thing")
	testing.expect_value(t, tui.text_edit_string(&form.body, context.temp_allocator), "It was broken because\nof two reasons.")
	testing.expect_value(t, form.note, "") // no upstream known: nothing to warn about

	// The form says it amends.
	buf := tui.buffer_new(tui.Rect{0, 0, 100, 30})
	defer tui.buffer_free(&buf)
	app_render(&state, &buf)
	text := screen_text(&buf)
	testing.expect(t, strings.contains(text, "Amend last commit") && strings.contains(text, "Enter amend"), text)
	// The bottom bar agrees ("Enter amend", not "Enter commit").
	hints := hint_bindings(&state)
	testing.expect_value(t, hints[0].desc, "amend")

	// Submitting runs a Commit job that carries the amend flag (here refused by the busy guard, so nothing spawns).
	state.mutating = .Push
	handle_key(&state, tui.Key_Event{key = .Enter})
	testing.expect(t, strings.contains(form.error, "pushing"), form.error)
	testing.expect_value(t, tui.text_edit_string(&form.subject, context.temp_allocator), "Fix the thing") // text kept
	state.mutating = .None
	modal_close(&state)

	// An error reading the message is a status line, not a dialog (a fresh repository has nothing to amend).
	bad := new(Result)
	bad.kind, bad.err = .Last_Message, strings.clone("There is no commit to amend yet")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Last_Message), bad})
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.None)
	testing.expect_value(t, state.status, "There is no commit to amend yet")

	// The message arriving while another dialog is open must not replace it.
	modal_confirm(&state, " x ", "y", Job{})
	late := new(Result)
	late.kind, late.text = .Last_Message, strings.clone("late")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Last_Message), late})
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.Confirm)
}

@(test)
test_amend_warns_when_the_commit_is_pushed :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := new_test_state()
	defer app_destroy(&state)
	state.repo = .Ready

	// In sync with its upstream (ahead 0): the commit is on the remote.
	view_set_source(&state.views[.Status], git.status_parse(strings.clone("# branch.head main\x00# branch.upstream origin/main\x00# branch.ab +0 -0\x00")))
	open_amend_form(&state, "subject")
	testing.expect(t, strings.contains(state.confirm_modal.form.note, "origin/main") && strings.contains(state.confirm_modal.form.note, "force-push"), state.confirm_modal.form.note)
	modal_close(&state)

	// Ahead of its upstream: the commit is local, amending is free.
	view_set_source(&state.views[.Status], git.status_parse(strings.clone("# branch.head main\x00# branch.upstream origin/main\x00# branch.ab +2 -0\x00")))
	open_amend_form(&state, "subject")
	testing.expect_value(t, state.confirm_modal.form.note, "")
	modal_close(&state)

	// No upstream at all: nothing to warn about.
	view_set_source(&state.views[.Status], git.status_parse(strings.clone("# branch.head main\x00")))
	open_amend_form(&state, "subject")
	testing.expect_value(t, state.confirm_modal.form.note, "")
	modal_close(&state)

	// A normal commit result says "Committed", an amend "Amended". (A state with no loaded lists, so
	// handling the result does not start real reloads.)
	app_destroy(&state)
	state = new_test_state()
	for c in ([]struct{ amend: bool, want: string }{{false, "Committed abc1234"}, {true, "Amended abc1234"}}) {
		res := new(Result)
		res.kind, res.text, res.amend = .Commit, strings.clone("abc1234"), c.amend
		state.mutating = .Commit
		handle_custom(&state, tui.Custom_Event{int(Task_Kind.Commit), res})
		testing.expect_value(t, state.status, c.want)
	}
}
