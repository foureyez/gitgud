// Package git talks to the `git` executable. It is a thin runner plus pure
// parsers for git's machine-readable output (porcelain v2, -z formats), so
// the parsers are unit-testable without a repository and nothing here touches
// the UI. Every proc blocks on a child process: call them from a worker
// thread (see tui.run_task), never from the UI thread.
package git

import "core:os"
import "core:strings"

// init makes child git processes deterministic and non-interactive. Call once
// at startup, before any worker thread runs.
init :: proc() {
	os.set_env("GIT_OPTIONAL_LOCKS", "0") // status must not take index.lock and race with stage ops
	os.set_env("GIT_TERMINAL_PROMPT", "0") // never wait for a password on a TTY we own
	os.set_env("LC_ALL", "C") // stable, English messages

	// ssh would ask for a passphrase on the controlling terminal, which the TUI
	// owns. Make it fail instead, unless the user configured their own ssh command.
	_, has_cmd := os.lookup_env("GIT_SSH_COMMAND", context.temp_allocator)
	_, has_ssh := os.lookup_env("GIT_SSH", context.temp_allocator)
	if !has_cmd && !has_ssh {
		res := run({"config", "--get", "core.sshCommand"})
		defer run_result_free(&res)
		if strings.trim_space(res.stdout) == "" { os.set_env("GIT_SSH_COMMAND", "ssh -o BatchMode=yes") }
	}
}

// Run_Result is the outcome of one git invocation. stdout/stderr are owned
// by the caller (free with run_result_free).
Run_Result :: struct {
	ok:        bool, // process started and exited 0
	exit_code: int,
	stdout:    string,
	stderr:    string,
}

// run executes `git --literal-pathspecs <args...>` in `dir` ("" = current
// directory). Failure to start git is reported as exit_code -1 with the error in stderr.
run :: proc(args: []string, dir := "", allocator := context.allocator) -> (res: Run_Result) {
	// Heap, not temp: callers keep their own temp allocations alive across run().
	// --literal-pathspecs: every path we pass is a file name, never a pattern, so a file called
	// "a*.txt" or "[x].txt" cannot select (or stage, or unstage) other files.
	command := make([]string, len(args) + 2)
	defer delete(command)
	command[0] = "git"
	command[1] = "--literal-pathspecs"
	copy(command[2:], args)

	state, out, errout, err := os.process_exec(os.Process_Desc{command = command, working_dir = dir}, allocator)
	if err != nil {
		res.exit_code = -1
		res.stderr = strings.clone("failed to run git (is it installed and on PATH?)", allocator)
		return
	}
	res.ok = state.success && state.exit_code == 0
	res.exit_code = state.exit_code
	res.stdout = string(out)
	res.stderr = string(errout)
	return
}

run_result_free :: proc(r: ^Run_Result, allocator := context.allocator) {
	delete(r.stdout, allocator)
	delete(r.stderr, allocator)
	r^ = {}
}

// repo_root returns the top-level directory of the repository containing
// `dir` ("" = current directory). All other commands should then run with
// that directory as their working directory, because porcelain paths are
// relative to the repository root.
repo_root :: proc(dir := "", allocator := context.allocator) -> (root: string, err: string) {
	res := run({"rev-parse", "--show-toplevel"}, dir, allocator)
	defer delete(res.stdout, allocator)
	defer delete(res.stderr, allocator)
	if !res.ok { return "", strings.clone(strings.trim_space(res.stderr), allocator) }
	return strings.clone(strings.trim_space(res.stdout), allocator), ""
}

// repo_paths returns the repository's top-level directory and its absolute git
// directory (".git", or the real one for worktrees and submodules) in one call.
repo_paths :: proc(dir := "", allocator := context.allocator) -> (root, git_dir: string, err: string) {
	res := run({"rev-parse", "--show-toplevel", "--absolute-git-dir"}, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok {
		// git older than 2.13 has no --absolute-git-dir: the top level is enough to go on.
		r, rerr := repo_root(dir, allocator)
		if rerr != "" { return "", "", rerr }
		return r, strings.concatenate({r, "/.git"}, allocator), ""
	}
	lines := strings.split_lines(strings.trim_space(res.stdout), context.temp_allocator)
	if len(lines) < 2 { return "", "", strings.clone("unexpected output from git rev-parse", allocator) }
	return strings.clone(strings.trim_space(lines[0]), allocator), strings.clone(strings.trim_space(lines[1]), allocator), ""
}

// init_repo runs `git init` in `dir` ("" = the current directory).
init_repo :: proc(dir := "", allocator := context.allocator) -> (err: string) {
	res := run({"init", "-q"}, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return strings.clone(strings.trim_space(res.stderr), allocator) }
	return ""
}
