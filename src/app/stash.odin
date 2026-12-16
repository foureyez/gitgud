package app

import "core:fmt"

import "../git"

// delete_selected is the `d` key: it deletes the selected item of the list you
// are looking at, always after asking. What "delete" means follows the pane,
// like Space does.
delete_selected :: proc(state: ^App_State) {
	#partial switch context_pane(state) {
	case .Status: discard_selected(state)
	case .Stash: stash_selected(state, .Drop)
	case .Branches: branch_delete_selected(state)
	}
}

// stash_selected applies, pops or drops the selected stash. Dropping asks first
// (strictly: only `y`), popping asks, applying just happens (it only adds
// changes to the working tree and can be undone). The stash is identified by its
// commit hash, not its position, so a list that changed in another terminal
// cannot make this act on a different stash.
stash_selected :: proc(state: ^App_State, op: git.Stash_Op) {
	if state.repo != .Ready { return }
	v := &state.views[.Stashes]
	l, ok := v.source.(git.Stash_List)
	sel := view_selected_src(v)
	if !ok || sel < 0 || sel >= len(l.stashes) { return }
	st := l.stashes[sel]
	job := Job{kind = .Stash, view = .Stashes, dir = state.repo_dir, ref = st.hash, key = fmt.tprintf("%s: %s", st.ref, st.message), stash_op = op}

	switch op {
	case .Apply:
		run_job(state, job)
	case .Pop:
		body := fmt.tprintf("Apply %s and then delete it?\n\n%s\n\nIf applying causes conflicts the stash is kept.", st.ref, st.message)
		modal_confirm(state, " Pop stash ", body, job)
	case .Drop:
		body := fmt.tprintf(
			"Drop %s?\n\n%s\n\nThe stash is deleted. Git keeps its commit for a while: `git stash store %s` brings it back until git cleans up.",
			st.ref,
			st.message,
			st.hash[:min(len(st.hash), 12)],
		)
		modal_confirm(state, " Drop stash ", body, job, strict = true)
	}
}
