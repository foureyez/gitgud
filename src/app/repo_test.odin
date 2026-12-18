package app

import "core:strings"
import "core:testing"

import "../tui"

@(private = "file")
failed_state :: proc(err: string) -> App_State {
	state := new_test_state()
	res := new(Result)
	res.kind, res.err = .Root, strings.clone(err)
	append(&state.activity, Activity{.Root, .Status})
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Root), res})
	return state
}

@(test)
test_not_a_repository_is_explained :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := failed_state("fatal: not a git repository (or any of the parent directories): .git")
	defer app_destroy(&state)
	testing.expect_value(t, state.repo, Repo_State.Failed)
	testing.expect(t, !state.repo_no_git)

	// The Status pane says what is wrong and which keys help; it no longer claims to be loading.
	buf := tui.buffer_new(tui.Rect{0, 0, 100, 30})
	defer tui.buffer_free(&buf)
	app_render(&state, &buf)
	text := screen_text(&buf)
	testing.expect(t, strings.contains(text, "Not a git repository"), text)
	testing.expect(t, strings.contains(text, "create one here (git init)"))
	testing.expect(t, strings.contains(text, "look again"))
	testing.expect(t, strings.contains(text, "No repository"), "the other lists say so too")
	testing.expect(t, !strings.contains(text, "Loading"))
	testing.expect(t, strings.contains(text, "git init"), "the hint bar offers it")

	// `i` asks first, then creates the repository and looks again.
	testing.expect(t, action_available(&state, .Init))
	apply_action(&state, .Init)
	testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.Confirm)
	testing.expect_value(t, state.confirm_modal.job.kind, Task_Kind.Init)
	testing.expect(t, strings.contains(state.confirm_modal.body, state.cwd))
	modal_close(&state)

	// A successful init sends the app back to resolving the repository.
	res := new(Result)
	res.kind = .Init
	state.mutating = .Init
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Init), res})
	testing.expect_value(t, state.repo, Repo_State.Unresolved)
	testing.expect_value(t, state.mutating, Task_Kind.None)

	// ... and a failed one explains why.
	res = new(Result)
	res.kind, res.err = .Init, strings.clone("fatal: cannot mkdir .git: Permission denied")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Init), res})
	testing.expect_value(t, state.confirm_modal.title, " git init failed ")
}

@(test)
test_missing_git_is_explained :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := failed_state("failed to run git (is it installed and on PATH?)")
	defer app_destroy(&state)
	testing.expect(t, state.repo_no_git)
	testing.expect(t, !action_available(&state, .Init), "git init is pointless without git")

	buf := tui.buffer_new(tui.Rect{0, 0, 110, 30})
	defer tui.buffer_free(&buf)
	app_render(&state, &buf)
	text := screen_text(&buf)
	testing.expect(t, strings.contains(text, "git was not found"), text)
	testing.expect(t, strings.contains(text, "PATH"))
	testing.expect(t, !strings.contains(text, "git init")) // not offered

	// Any other failure shows git's own words.
	other := failed_state("fatal: detected dubious ownership in repository at '/x'")
	defer app_destroy(&other)
	app_render(&other, &buf)
	text = screen_text(&buf)
	testing.expect(t, strings.contains(text, "Cannot open the repository"))
	testing.expect(t, strings.contains(text, "dubious ownership"))
}

@(test)
test_init_is_only_offered_without_a_repository :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := new_test_state()
	defer app_destroy(&state)
	for repo in ([]Repo_State{.Unresolved, .Resolving, .Ready}) {
		state.repo = repo
		testing.expectf(t, !action_available(&state, .Init), "init offered in state %v", repo)
		apply_action(&state, .Init)
		testing.expect_value(t, state.confirm_modal.kind, Modal_Kind.None)
	}
	// Refresh retries the lookup after a failure.
	state.repo = .Failed
	refresh(&state)
	testing.expect_value(t, state.repo, Repo_State.Unresolved)
}
