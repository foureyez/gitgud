package app

import "core:fmt"
import "core:strings"

import "../git"

// selected_ref is the ref highlighted in the Branches pane (on whichever tab).
selected_ref :: proc(state: ^App_State) -> (r: git.Ref, ok: bool) {
	v := &state.views[ref_view_id(state)]
	refs, has := v.source.(git.Ref_List)
	sel := view_selected_src(v)
	if !has || sel < 0 || sel >= len(refs.refs) { return }
	return refs.refs[sel], true
}

// branch_new asks for a name and creates the branch. It starts from the ref
// selected in the Branches pane when that pane is focused, otherwise from HEAD;
// the dialog says which.
branch_new :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	start, from := "", "the current commit (HEAD)"
	if context_pane(state) == .Branches {
		if r, ok := selected_ref(state); ok {
			start = r.name
			from = fmt.tprintf("'%s'", r.name)
		}
	}
	body := fmt.tprintf("New branch from %s.\n", from)
	open_input(state, " New branch ", body, " Name ", Job{kind = .Branch, view = .Local, dir = state.repo_dir, branch_mode = .Create, ref = start})
}

// branch_delete_selected asks before deleting the selected ref: a local branch
// (git refuses one that is not fully merged, and then asks again before forcing),
// a tag, or a branch on the remote (strictly: it changes the server).
branch_delete_selected :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	r, ok := selected_ref(state)
	if !ok { return }
	job := Job{kind = .Branch, view = .Local, dir = state.repo_dir, path = r.name, key = r.name}

	#partial switch ref_view_id(state) {
	case .Remote:
		remote, branch := git.remote_branch_split(r.name)
		if remote == "" { return }
		job.branch_mode, job.path, job.ref = .Delete_Remote, branch, remote
		body := fmt.tprintf("Delete branch '%s' on the remote '%s'?\n\nThis removes it from the server for everyone. Local copies are not touched.", branch, remote)
		modal_confirm(state, " Delete remote branch ", body, job, strict = true)
	case .Tags:
		job.branch_mode = .Delete_Tag
		modal_confirm(state, " Delete tag ", fmt.tprintf("Delete the local tag '%s'?\n\nRemotes are not touched.", r.name), job)
	case:
		if r.current {
			state_set_status(state, "Cannot delete '%s': it is the checked-out branch", r.name)
			return
		}
		job.branch_mode = .Delete
		body := fmt.tprintf("Delete the local branch '%s'?\n\nA branch that is not fully merged is refused; you are asked again before forcing it.", r.name)
		modal_confirm(state, " Delete branch ", body, job)
	}
}

// handle_branch_result finishes a Branch job: closes the name dialog, offers to
// force a refused delete, or reports the failure.
handle_branch_result :: proc(state: ^App_State, res: ^Result) {
	if res.err == "" {
		if state.confirm_modal.kind == .Input { modal_close(state) }
		state_set_status(state, "%s", res.text)
		reload_all(state)
		return
	}
	switch {
	case res.branch_mode == .Create && state.confirm_modal.kind == .Input:
		state.confirm_modal.input_busy = false // keep the dialog and the typed name; show why it failed
		delete(state.confirm_modal.input_error)
		state.confirm_modal.input_error = strings.clone(res.err)
	case res.branch_mode == .Delete && git.is_not_merged(res.err):
		job := Job{kind = .Branch, view = .Local, dir = state.repo_dir, path = res.key, key = res.key, branch_mode = .Force_Delete}
		body := fmt.tprintf("'%s' is not fully merged: commits that exist only on this branch would be lost.\n\nDelete it anyway?", res.key)
		modal_confirm(state, " Delete unmerged branch ", body, job, strict = true)
	case:
		modal_message(state, " Branch operation failed ", res.err)
	}
}
