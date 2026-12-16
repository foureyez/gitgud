package git

import "core:strings"

// commit commits the staged changes. `body` (may be empty) becomes a second
// paragraph. Returns the short hash of the new commit, or git's error text
// (hook output, "nothing to commit", missing identity ...).
commit :: proc(subject, body: string, dir := "", allocator := context.allocator, amend := false) -> (hash: string, err: string) {
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "commit", "-q")
	if amend { append(&args, "--amend") } // replace the last commit: new message, plus whatever is staged
	append(&args, "-m", subject)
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

// last_message returns the full message of HEAD (subject, blank line, body),
// trimmed. It fails on a branch with no commits yet.
last_message :: proc(dir := "", allocator := context.allocator) -> (message: string, err: string) {
	res := run({"log", "-1", "--format=%B"}, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok {
		if strings.contains(res.stderr, "does not have any commits") { return "", strings.clone("There is no commit to amend yet", allocator) }
		return "", error_text(res, allocator)
	}
	return strings.clone(strings.trim_space(res.stdout), allocator), ""
}

// message_split cuts a commit message into its subject (first line) and body
// (what follows the blank line).
message_split :: proc(message: string) -> (subject, body: string) {
	m := strings.trim_space(message)
	i := strings.index_byte(m, '\n')
	if i < 0 { return m, "" }
	return strings.trim_space(m[:i]), strings.trim_space(m[i + 1:])
}
