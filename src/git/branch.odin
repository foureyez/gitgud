package git

import "core:strings"

// Creating and deleting branches and tags. All return git's error text ("" on
// success) and leave the repository untouched on failure.

// branch_create makes local branch `name` at `start` ("" = HEAD) and switches to
// it. Starting from a remote-tracking branch ("origin/x") makes it track that one.
branch_create :: proc(name, start: string, dir := "", allocator := context.allocator) -> string {
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "checkout", "-q", "-b", name)
	if start != "" { append(&args, start) }
	return run_err(args[:], dir, allocator)
}

// branch_delete removes a local branch. Without `force` git refuses a branch
// whose commits are not all merged elsewhere (the error says "not fully merged").
branch_delete :: proc(name: string, force: bool, dir := "", allocator := context.allocator) -> string {
	return run_err({"branch", "-D" if force else "-d", "--", name}, dir, allocator)
}

// tag_delete removes a local tag.
tag_delete :: proc(name: string, dir := "", allocator := context.allocator) -> string {
	return run_err({"tag", "-d", name}, dir, allocator)
}

// remote_branch_delete deletes `branch` on `remote` (git push <remote> --delete).
remote_branch_delete :: proc(remote, branch: string, dir := "", allocator := context.allocator) -> string {
	return run_err({"push", remote, "--delete", branch}, dir, allocator)
}

// remote_branch_split splits "origin/feature/x" into ("origin", "feature/x").
remote_branch_split :: proc(name: string) -> (remote, branch: string) {
	i := strings.index_byte(name, '/')
	if i < 0 { return "", name }
	return name[:i], name[i + 1:]
}

// is_not_merged recognises git's refusal to delete an unmerged branch.
is_not_merged :: proc(err: string) -> bool {
	return strings.contains(err, "not fully merged")
}
