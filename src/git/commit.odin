package git

import "core:strings"

// commit commits the staged changes. `body` (may be empty) becomes a second
// paragraph. Returns the short hash of the new commit, or git's error text
// (hook output, "nothing to commit", missing identity ...).
commit :: proc(subject, body: string, dir := "", allocator := context.allocator) -> (hash: string, err: string) {
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "commit", "-q", "-m", subject)
	if strings.trim_space(body) != "" { append(&args, "-m", body) }
	res := run(args[:], dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return "", error_text(res, allocator) }

	head := run({"rev-parse", "--short", "HEAD"}, dir, allocator)
	defer run_result_free(&head, allocator)
	return strings.clone(strings.trim_space(head.stdout), allocator), ""
}

// error_text prefers stderr but falls back to stdout: some failures (a
// commit with nothing staged) are reported there.
@(private)
error_text :: proc(res: Run_Result, allocator := context.allocator) -> string {
	msg := strings.trim_space(res.stderr)
	if msg == "" { msg = strings.trim_space(res.stdout) }
	if msg == "" { msg = "git failed" }
	return strings.clone(msg, allocator)
}
