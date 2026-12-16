package git

import "core:strings"

// All three return git's error text ("" on success). They fail, without
// touching anything, when local changes would be overwritten.

// checkout_branch switches to an existing local branch.
checkout_branch :: proc(name: string, dir := "", allocator := context.allocator) -> string {
	return run_err({"checkout", name, "--"}, dir, allocator)
}

// checkout_detached checks out a tag or commit, leaving HEAD detached.
checkout_detached :: proc(ref: string, dir := "", allocator := context.allocator) -> string {
	return run_err({"checkout", "--detach", ref, "--"}, dir, allocator)
}

// checkout_track creates local branch `local` from `remote` ("origin/x"),
// sets it to track the remote branch, and switches to it.
checkout_track :: proc(local, remote: string, dir := "", allocator := context.allocator) -> string {
	return run_err({"checkout", "-b", local, "--track", remote}, dir, allocator)
}

@(private)
run_err :: proc(args: []string, dir: string, allocator := context.allocator) -> string {
	res := run(args, dir, allocator)
	defer run_result_free(&res, allocator)
	if res.ok { return "" }
	return strings.clone(strings.trim_space(res.stderr), allocator)
}
