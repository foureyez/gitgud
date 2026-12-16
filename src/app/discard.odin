package app

import "core:fmt"
import "core:strings"

import "../git"

// discard_selected asks before throwing away the changes of the selected Status
// row: one file, or every changed file under the selected folder. Nothing is
// touched until the question is answered with `y` (see Modal.strict); the
// question spells out exactly what the plan will do.
discard_selected :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	v := &state.views[.Status]
	s, ok := v.source.(git.Status)
	if !ok || len(s.entries) == 0 { return }

	chosen := make([dynamic]git.Entry, context.temp_allocator)
	subject := ""
	folder := view_selected_folder(v)
	if folder != "" {
		for e in s.entries { if path_under(e.path, folder) { append(&chosen, e) } }
		subject = fmt.tprintf("%s/", folder)
	} else {
		sel := view_selected_src(v)
		if sel < 0 || sel >= len(s.entries) { return }
		append(&chosen, s.entries[sel])
		subject = s.entries[sel].path
	}

	plan := git.discard_plan(chosen[:], context.temp_allocator)
	if git.discard_plan_len(plan) == 0 {
		if plan.skipped > 0 { state_set_status(state, "Nothing to discard: resolve the conflict first") }
		return
	}
	body := discard_message(subject, folder != "", plan)
	modal_confirm(state, " Discard changes ", body, Job{kind = .Discard, view = .Status, dir = state.repo_dir, plan = plan}, strict = true)
}

// discard_message is the question shown before anything is discarded.
discard_message :: proc(subject: string, is_folder: bool, plan: git.Discard_Plan) -> string {
	restore, remove, clean := len(plan.restore), len(plan.remove), len(plan.clean)
	sb := strings.builder_make(context.temp_allocator)

	if !is_folder {
		switch {
		case restore > 0 && remove > 0: // a staged rename: the new name goes, the old one comes back
			fmt.sbprintf(&sb, "Undo the rename of \"%s\" → \"%s\"?\n\nThe file goes back to its old name and its last committed content. This cannot be undone.", plan.restore[0], plan.remove[0])
		case restore > 0:
			fmt.sbprintf(&sb, "Discard all changes to \"%s\"?\n\nThe file goes back to the last commit; staged changes are discarded too. This cannot be undone.", subject)
		case remove > 0:
			fmt.sbprintf(&sb, "Remove the new file \"%s\"?\n\nIt is taken out of the index and deleted from disk. This cannot be undone.", subject)
		case:
			fmt.sbprintf(&sb, "Delete the untracked file \"%s\"?\n\nThis cannot be undone.", subject)
		}
		return strings.to_string(sb)
	}

	fmt.sbprintf(&sb, "Discard all changes in \"%s\"?\n\n", subject)
	if restore > 0 { fmt.sbprintf(&sb, "%d %s go back to the last commit\n", restore, "file" if restore == 1 else "files") }
	if remove > 0 { fmt.sbprintf(&sb, "%d new %s removed\n", remove, "file is" if remove == 1 else "files are") }
	if clean > 0 { fmt.sbprintf(&sb, "%d untracked %s deleted\n", clean, "file is" if clean == 1 else "files are") }
	if plan.skipped > 0 { fmt.sbprintf(&sb, "%d conflicted %s left alone\n", plan.skipped, "file is" if plan.skipped == 1 else "files are") }
	strings.write_string(&sb, "\nStaged changes are discarded too. This cannot be undone.")
	return strings.to_string(sb)
}
