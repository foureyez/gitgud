package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(private = "file")
branch_state :: proc() -> App_State {
	state := app_init()
	state.repo = .Ready
	state.repo_dir = strings.clone("/nonexistent-gitgud-test")
	view_set_source(&state.views[.Local], git.refs_parse(strings.clone(
		"refs/heads/main\x1fmain\x1fa1\x1f*\x1forigin/main\x1f\x1f2\x1fs\n" +
		"refs/heads/topic\x1ftopic\x1fb2\x1f \x1f\x1f\x1f1\x1fs\n",
	)))
	view_set_source(&state.views[.Remote], git.refs_parse(strings.clone("refs/remotes/origin/feature/x\x1forigin/feature/x\x1fc3\x1f \x1f\x1f\x1f1\x1fs\n")))
	view_set_source(&state.views[.Tags], git.refs_parse(strings.clone("refs/tags/v1.0\x1fv1.0\x1fd4\x1f \x1f\x1f\x1f1\x1fs\n")))
	set_focus(&state, .Branches)
	return state
}

@(private = "file")
type_into :: proc(state: ^App_State, text: string) {
	for r in text { handle_key(state, tui.Key_Event{key = .Char, char = r}) }
}

@(test)
test_new_branch_dialog :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := branch_state()
	defer app_destroy(&state)
	state.views[.Local].list_state.selected = 1 // topic

	// With the Branches pane focused, n starts from the selected branch and says so.
	handle_key(&state, tui.Key_Event{key = .Char, char = 'n'})
	testing.expect_value(t, state.modal.kind, Modal_Kind.Input)
	testing.expect(t, strings.contains(state.modal.body, "'topic'"), state.modal.body)
	testing.expect_value(t, state.modal.job.ref, "topic")
	testing.expect_value(t, state.modal.job.branch_mode, Branch_Mode.Create)

	// An empty name is refused before git is asked.
	handle_key(&state, tui.Key_Event{key = .Enter})
	testing.expect_value(t, state.modal.kind, Modal_Kind.Input)
	testing.expect(t, strings.contains(state.modal.input_error, "name"), state.modal.input_error)
	testing.expect_value(t, len(state.activity), 0)

	// Typing edits the name and clears the message; while another change runs, Enter keeps the text and says why.
	type_into(&state, "my-feature")
	testing.expect_value(t, state.modal.input_error, "")
	state.mutating = .Push
	handle_key(&state, tui.Key_Event{key = .Enter})
	testing.expect_value(t, state.modal.kind, Modal_Kind.Input)
	testing.expect(t, !state.modal.input_busy)
	testing.expect(t, strings.contains(state.modal.input_error, "still running"), state.modal.input_error)
	testing.expect_value(t, tui.text_edit_string(&state.modal.input, context.temp_allocator), "my-feature")
	state.mutating = .None

	// Esc cancels without creating anything.
	handle_key(&state, tui.Key_Event{key = .Escape})
	testing.expect_value(t, state.modal.kind, Modal_Kind.None)
	testing.expect_value(t, len(state.activity), 0)

	// From another pane the branch starts at HEAD.
	set_focus(&state, .Status)
	handle_key(&state, tui.Key_Event{key = .Char, char = 'n'})
	testing.expect_value(t, state.modal.job.ref, "")
	testing.expect(t, strings.contains(state.modal.body, "HEAD"), state.modal.body)
	modal_close(&state)

	// A failure from git (name already exists ...) keeps the dialog and the typed name.
	set_focus(&state, .Branches)
	apply_action(&state, .Branch_New)
	type_into(&state, "topic")
	state.modal.input_busy = true
	res := new(Result)
	res.kind, res.branch_mode, res.err = .Branch, .Create, strings.clone("fatal: a branch named 'topic' already exists")
	state.mutating = .Branch
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Branch), res})
	testing.expect_value(t, state.modal.kind, Modal_Kind.Input)
	testing.expect(t, !state.modal.input_busy)
	testing.expect(t, strings.contains(state.modal.input_error, "already exists"))
	testing.expect_value(t, tui.text_edit_string(&state.modal.input, context.temp_allocator), "topic")
}

@(test)
test_delete_branch_tag_and_remote_branch :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := branch_state()
	defer app_destroy(&state)
	local := &state.views[.Local]

	// The checked-out branch cannot be deleted.
	local.list_state.selected = 0
	handle_key(&state, tui.Key_Event{key = .Char, char = 'd'})
	testing.expect_value(t, state.modal.kind, Modal_Kind.None)
	testing.expect(t, strings.contains(state.status, "checked-out"), state.status)

	// Another local branch: a normal question; Enter confirms (git itself refuses unmerged ones).
	local.list_state.selected = 1
	handle_key(&state, tui.Key_Event{key = .Char, char = 'd'})
	testing.expect_value(t, state.modal.kind, Modal_Kind.Confirm)
	testing.expect(t, !state.modal.strict)
	testing.expect_value(t, state.modal.job.branch_mode, Branch_Mode.Delete)
	testing.expect_value(t, state.modal.job.path, "topic")
	modal_close(&state)

	// A tag.
	state.refs_tab = .Tags
	handle_key(&state, tui.Key_Event{key = .Char, char = 'd'})
	testing.expect_value(t, state.modal.job.branch_mode, Branch_Mode.Delete_Tag)
	testing.expect_value(t, state.modal.job.path, "v1.0")
	modal_close(&state)

	// A branch on the server: strict, split into remote and branch name.
	state.refs_tab = .Remote
	handle_key(&state, tui.Key_Event{key = .Char, char = 'd'})
	testing.expect(t, state.modal.strict)
	testing.expect_value(t, state.modal.job.branch_mode, Branch_Mode.Delete_Remote)
	testing.expect_value(t, state.modal.job.ref, "origin")
	testing.expect_value(t, state.modal.job.path, "feature/x")
	testing.expect(t, strings.contains(state.modal.body, "on the remote 'origin'"), state.modal.body)
	modal_close(&state)

	// Not available from the other panes.
	set_focus(&state, .Commits)
	testing.expect(t, !action_available(&state, .Branch_Delete))
	apply_action(&state, .Branch_Delete)
	testing.expect_value(t, state.modal.kind, Modal_Kind.None)
}

@(test)
test_unmerged_branch_asks_again_before_forcing :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := branch_state()
	defer app_destroy(&state)
	state.mutating = .Branch
	res := new(Result)
	res.kind, res.branch_mode = .Branch, .Delete
	res.key = strings.clone("topic")
	res.err = strings.clone("error: the branch 'topic' is not fully merged.\nIf you are sure you want to delete it, run 'git branch -D topic'.")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Branch), res})

	// A strict second question, whose job forces the delete.
	testing.expect_value(t, state.modal.kind, Modal_Kind.Confirm)
	testing.expect(t, state.modal.strict)
	testing.expect_value(t, state.modal.job.branch_mode, Branch_Mode.Force_Delete)
	testing.expect_value(t, state.modal.job.path, "topic")
	testing.expect(t, strings.contains(state.modal.body, "would be lost"), state.modal.body)
	modal_close(&state)

	// Any other failure is just reported.
	state.mutating = .Branch
	other := new(Result)
	other.kind, other.branch_mode, other.err = .Branch, .Delete_Remote, strings.clone("error: failed to push some refs")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Branch), other})
	testing.expect_value(t, state.modal.kind, Modal_Kind.Message)
	testing.expect(t, strings.contains(state.modal.body, "failed to push"))
}

@(test)
test_branch_hints_follow_the_pane :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := branch_state()
	defer app_destroy(&state)
	has_hint :: proc(state: ^App_State, desc: string) -> bool {
		for h in hint_bindings(state) { if h.desc == desc { return true } }
		return false
	}
	testing.expect(t, has_hint(&state, "new branch"), "n is offered while Branches is focused")
	testing.expect(t, has_hint(&state, "delete"))
	set_focus(&state, .Commits)
	testing.expect(t, !has_hint(&state, "new branch"))
	set_focus(&state, .Status)
	testing.expect(t, has_hint(&state, "discard") && !has_hint(&state, "delete"))
	set_focus(&state, .Stash)
	testing.expect(t, has_hint(&state, "drop"))
}

@(test)
test_fetch :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := branch_state()
	defer app_destroy(&state)

	// f is global (works from any pane) and is a repository change like the others: one at a time.
	state.mutating = .Pull
	for focus in ([]Panel{.Status, .Branches, .Commits, .Stash}) {
		set_focus(&state, focus)
		testing.expect(t, action_available(&state, .Fetch))
		delete(state.status)
		state.status = ""
		handle_key(&state, tui.Key_Event{key = .Char, char = 'f'})
		testing.expectf(t, strings.contains(state.status, "Busy: still pulling"), "focus %v: %q", focus, state.status)
	}
	// Results: success is a status message; failure a dialog with git's words. (A state with no
	// loaded lists, so handling the result does not start real reloads.)
	app_destroy(&state)
	state = app_init()
	state.mutating = .Fetch
	append(&state.activity, Activity{.Fetch, .Status})
	res := new(Result)
	res.kind, res.text = .Fetch, strings.clone("Fetched all remotes")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Fetch), res})
	testing.expect_value(t, state.status, "Fetched all remotes")
	testing.expect_value(t, state.mutating, Task_Kind.None)

	state.mutating = .Fetch
	bad := new(Result)
	bad.kind, bad.err = .Fetch, strings.clone("fatal: unable to access 'https://example.invalid/': Could not resolve host")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Fetch), bad})
	testing.expect_value(t, state.modal.title, " Fetch failed ")
	testing.expect(t, strings.contains(state.modal.body, "Could not resolve host"))
}
