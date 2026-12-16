package git

import "core:strings"

// Pull_Strategy is how `pull` integrates remote changes.
Pull_Strategy :: enum {
	FF_Only, // fast-forward or fail: never creates a merge or rewrites history
	Merge, // merge, without opening an editor
	Rebase,
}

// current_branch returns the checked-out branch name, "" when HEAD is detached.
current_branch :: proc(dir := "", allocator := context.allocator) -> string {
	res := run({"symbolic-ref", "--short", "-q", "HEAD"}, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return "" }
	return strings.clone(strings.trim_space(res.stdout), allocator)
}

@(private)
has_upstream :: proc(dir: string) -> bool {
	res := run({"rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"}, dir)
	defer run_result_free(&res)
	return res.ok
}

// choose_remote picks the remote to publish a branch without an upstream to:
// "origin" when it exists, otherwise the only configured remote. With several
// remotes and none called origin there is no safe default (the first one could
// be the wrong server), so it returns an error naming them instead.
@(private)
choose_remote :: proc(dir, branch: string, allocator := context.allocator) -> (remote: string, err: string) {
	res := run({"remote"}, dir)
	defer run_result_free(&res)
	names := make([dynamic]string, context.temp_allocator)
	rest := res.stdout
	for line in strings.split_lines_iterator(&rest) {
		name := strings.trim_space(line)
		if name == "" { continue }
		if name == "origin" { return strings.clone(name, allocator), "" }
		append(&names, name)
	}
	switch len(names) {
	case 0: return "", strings.clone("No remote configured", allocator)
	case 1: return strings.clone(names[0], allocator), ""
	}
	return "", strings.concatenate(
		{
			"Several remotes (", strings.join(names[:], ", ", context.temp_allocator), ") and none is called 'origin'. ",
			"Choose one and set the upstream yourself, e.g. `git push --set-upstream ", names[0], " ", branch, "`",
		},
		allocator,
	)
}

// push_current pushes every local commit of the checked-out branch. A branch
// without an upstream is published to `origin` (or the only remote) and set to
// track it; see choose_remote for what happens when that is ambiguous.
// Returns a one-line summary, or git's error text.
push_current :: proc(dir := "", allocator := context.allocator) -> (text: string, err: string) {
	branch := current_branch(dir, context.temp_allocator)
	if branch == "" { return "", strings.clone("HEAD is detached: check out a branch to push", allocator) }

	res: Run_Result
	summary: string
	if has_upstream(dir) {
		res = run({"push"}, dir, allocator)
		summary = strings.concatenate({"Pushed '", branch, "'"}, allocator)
	} else {
		remote, rerr := choose_remote(dir, branch, context.temp_allocator)
		if rerr != "" { return "", strings.clone(rerr, allocator) }
		res = run({"push", "--set-upstream", remote, branch}, dir, allocator)
		summary = strings.concatenate({"Pushed '", branch, "' to ", remote, " (now tracking)"}, allocator)
	}
	defer run_result_free(&res, allocator)
	if !res.ok {
		delete(summary, allocator)
		return "", error_text(res, allocator)
	}
	return summary, ""
}

// pull_current updates the checked-out branch from its upstream.
pull_current :: proc(strategy: Pull_Strategy, dir := "", allocator := context.allocator) -> (text: string, err: string) {
	args: []string
	switch strategy {
	case .FF_Only: args = {"pull", "--ff-only"}
	case .Merge: args = {"pull", "--no-rebase", "--no-edit"}
	case .Rebase: args = {"pull", "--rebase"}
	}
	res := run(args, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return "", error_text(res, allocator) }
	if strings.contains(res.stdout, "Already up to date") { return strings.clone("Already up to date", allocator), "" }
	return strings.clone("Pulled the latest changes", allocator), ""
}

pull_strategy_parse :: proc(s: string) -> (Pull_Strategy, bool) {
	switch {
	case strings.equal_fold(s, "ff-only"), strings.equal_fold(s, "ff_only"): return .FF_Only, true
	case strings.equal_fold(s, "merge"): return .Merge, true
	case strings.equal_fold(s, "rebase"): return .Rebase, true
	}
	return {}, false
}

// fetch_all downloads new commits from every remote and forgets remote branches
// that were deleted there (--prune). Local branches and the working tree are not
// touched. Returns git's error text.
fetch_all :: proc(dir := "", allocator := context.allocator) -> (err: string) {
	res := run({"fetch", "--all", "--prune", "--quiet"}, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return error_text(res, allocator) }
	return ""
}
