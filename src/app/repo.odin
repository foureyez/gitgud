package app

import "core:fmt"
import "core:os"
import "core:strings"

// What to show when the repository cannot be opened. Without this the lists
// would say "Loading…" forever and the reason would only appear, cut off, in the
// status bar.

// repo_failed records why the repository could not be opened.
repo_failed :: proc(state: ^App_State, err: string) {
	delete(state.cwd)
	if dir, derr := os.get_working_directory(context.allocator); derr == nil { state.cwd = dir } else { state.cwd = "" }
	state.repo_no_git = strings.contains(err, "failed to run git")
	delete(state.repo_error)
	state.repo_error = strings.clone(err)
}

// repo_failure_lines is the explanation for the Status pane: a headline, the
// folder, and the keys that help. Temp-allocated.
repo_failure_lines :: proc(state: ^App_State) -> []string {
	lines := make([dynamic]string, context.temp_allocator)
	retry := key_display_first(state, .Refresh)
	quit := key_display_first(state, .Quit)
	switch {
	case state.repo_no_git:
		append(&lines, "git was not found")
		append(&lines, "gitgud runs the git program: install it and make sure it is on your PATH,")
		append(&lines, fmt.tprintf("then press %s to try again.", retry))
	case strings.contains(state.repo_error, "not a git repository"):
		append(&lines, "Not a git repository")
		append(&lines, state.cwd)
		append(&lines, fmt.tprintf("%s  create one here (git init)", key_display_first(state, .Init)))
		append(&lines, fmt.tprintf("%s  look again   %s  quit", retry, quit))
	case:
		append(&lines, "Cannot open the repository")
		append(&lines, state.repo_error)
		append(&lines, fmt.tprintf("%s  try again   %s  quit", retry, quit))
	}
	return lines[:]
}

// key_display_first is the first key bound to an action, as the help shows it.
@(private = "file")
key_display_first :: proc(state: ^App_State, a: Action) -> string {
	if len(state.keymap.keys[a]) == 0 { return "(unbound)" }
	return key_display(state.keymap.keys[a][0])
}

// init_here asks before creating a repository in the folder gitgud was started in.
init_here :: proc(state: ^App_State) {
	if state.repo != .Failed || state.repo_no_git { return }
	body := fmt.tprintf("Create a git repository in:\n\n%s", state.cwd)
	modal_confirm(state, " Create repository ", body, Job{kind = .Init})
}
