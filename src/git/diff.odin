package git

import "core:strings"

// Diff_Source says what a diff view should show.
Diff_Source :: enum {
	Staged, // what is staged for the next commit (index against HEAD)
	Unstaged, // what is not staged yet (working tree against the index)
	Both, // a file with both: the staged part, then the unstaged part, each under a heading
	Untracked, // a new file shown as all-added
	Commit, // `git show` of a commit
	Stash, // `git stash show -p`
}

NULL_DEVICE :: "/dev/null" // git understands this spelling on Windows too

// The headings of a Both diff. They start with DIFF_HEADING so they can be coloured.
DIFF_HEADING :: "── "
STAGED_HEADING :: "── Staged: will be committed ──"
UNSTAGED_HEADING :: "── Unstaged: not staged yet ──"

// diff_source_for picks what to show for a changed file: only its staged part,
// only its unstaged part, or both when it has both.
diff_source_for :: proc(e: Entry) -> Diff_Source {
	switch {
	case e.kind == .Untracked: return .Untracked
	case e.kind == .Unmerged: return .Unstaged // git's combined conflict diff
	case e.x != ' ' && e.y != ' ': return .Both
	case e.x != ' ': return .Staged
	}
	return .Unstaged
}

// diff_load returns the raw text of a diff (colour-free, no pager). `path`
// and `orig_path` select files for the file sources; `ref` is the commit hash
// or stash ref for Commit / Stash. Result is owned by the caller.
diff_load :: proc(
	source: Diff_Source,
	path, orig_path, ref: string,
	dir := "",
	allocator := context.allocator,
) -> (
	text: string,
	err: string,
) {
	if source == .Both {
		staged, serr := diff_load(.Staged, path, orig_path, ref, dir, context.temp_allocator)
		if serr != "" { return "", strings.clone(serr, allocator) }
		unstaged, uerr := diff_load(.Unstaged, path, orig_path, ref, dir, context.temp_allocator)
		if uerr != "" { return "", strings.clone(uerr, allocator) }
		return strings.concatenate({STAGED_HEADING, "\n", staged, "\n", UNSTAGED_HEADING, "\n", unstaged}, allocator), ""
	}

	common := []string{"--no-color", "--no-ext-diff"}
	args := make([dynamic]string, context.temp_allocator)
	switch source {
	case .Both: // handled above
	case .Staged:
		append(&args, "diff", "--cached")
		append(&args, ..common)
		append(&args, "-M", "--", path)
		if orig_path != "" { append(&args, orig_path) } // a staged rename is two paths
	case .Unstaged:
		append(&args, "diff")
		append(&args, ..common)
		append(&args, "--", path)
	case .Untracked:
		append(&args, "diff", "--no-index")
		append(&args, ..common)
		append(&args, "--", NULL_DEVICE, path)
	case .Commit:
		append(&args, "show", "--stat", "--patch")
		append(&args, ..common)
		append(&args, ref)
	case .Stash:
		append(&args, "stash", "show", "--patch", "--include-untracked")
		append(&args, ..common)
		append(&args, ref)
	}

	res := run(args[:], dir, allocator)
	defer delete(res.stderr, allocator)
	// `diff --no-index` exits 1 when the files differ: that is the normal case.
	if source == .Untracked && res.exit_code == 1 { res.ok = true }
	if !res.ok {
		delete(res.stdout, allocator)
		return "", strings.clone(strings.trim_space(res.stderr), allocator)
	}
	return res.stdout, ""
}

// stage_path stages (or, when `unstage`, unstages) one path.
stage_path :: proc(path: string, unstage: bool, dir := "", allocator := context.allocator) -> (err: string) {
	return stage_paths({path}, unstage, dir, allocator)
}

// stage_paths stages (or unstages) several paths in one git call. A renamed
// file needs both its new and its old path to be unstaged completely.
stage_paths :: proc(paths: []string, unstage: bool, dir := "", allocator := context.allocator) -> (err: string) {
	args := make([dynamic]string, context.temp_allocator)
	if unstage {
		append(&args, "reset", "-q", "--") // works before the first commit too
	} else {
		append(&args, "add", "--")
	}
	append(&args, ..paths)
	res := run(args[:], dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return strings.clone(strings.trim_space(res.stderr), allocator) }
	return ""
}
