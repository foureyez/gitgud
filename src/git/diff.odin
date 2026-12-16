package git

import "core:strings"

// Diff_Source says what a diff view should show.
Diff_Source :: enum {
	Worktree_Vs_Head, // staged + unstaged changes of a tracked file
	Untracked, // a new file shown as all-added
	Commit, // `git show` of a commit
	Stash, // `git stash show -p`
}

NULL_DEVICE :: "/dev/null" // git understands this spelling on Windows too

// diff_load returns the raw text of a diff (colour-free, no pager). `path`
// and `orig_path` select files for Worktree_Vs_Head/Untracked; `ref` is the
// commit hash or stash ref for Commit/Stash. Result is owned by the caller.
diff_load :: proc(
	source: Diff_Source,
	path, orig_path, ref: string,
	dir := "",
	allocator := context.allocator,
) -> (
	text: string,
	err: string,
) {
	common := []string{"--no-color", "--no-ext-diff"}
	args := make([dynamic]string)
	defer delete(args)
	switch source {
	case .Worktree_Vs_Head:
		append(&args, "diff", "HEAD")
		append(&args, ..common)
		append(&args, "-M", "--", path)
		if orig_path != "" { append(&args, orig_path) }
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

	if !res.ok && source == .Worktree_Vs_Head && strings.contains(res.stderr, "HEAD") {
		// No commits yet: there is no HEAD to diff against; show index + worktree.
		delete(res.stdout, allocator)
		return diff_without_head(path, dir, allocator)
	}
	if !res.ok {
		delete(res.stdout, allocator)
		return "", strings.clone(strings.trim_space(res.stderr), allocator)
	}
	return res.stdout, ""
}

@(private)
diff_without_head :: proc(path, dir: string, allocator := context.allocator) -> (text: string, err: string) {
	staged := run({"diff", "--cached", "--no-color", "--no-ext-diff", "--", path}, dir, allocator)
	unstaged := run({"diff", "--no-color", "--no-ext-diff", "--", path}, dir, allocator)
	defer {
		run_result_free(&staged, allocator)
		run_result_free(&unstaged, allocator)
	}
	return strings.concatenate({staged.stdout, unstaged.stdout}, allocator), ""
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
