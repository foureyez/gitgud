package app

import "core:fmt"
import "core:os"
import "core:strings"

import "../tui"

// Task_Kind tags Custom_Events posted by background workers. Add one per
// kind of async job; the handler in handle_custom switches on it.
Task_Kind :: enum int {
	None,
	Git_Status,
}

// Git_Result is the outcome of a background git command. The UI thread owns
// it after receiving the event and must call git_result_free.
Git_Result :: struct {
	kind:      Task_Kind,
	ok:        bool, // process ran and exited 0
	exit_code: int,
	stdout:    string,
	stderr:    string,
}

@(private = "file")
Git_Job :: struct {
	kind: Task_Kind,
	args: []string, // owned copy
	dir:  string,
}

// git_spawn runs `git <args...>` on a background thread; the UI never blocks.
// The result arrives as tui.Custom_Event{kind, ^Git_Result}.
git_spawn :: proc(kind: Task_Kind, args: ..string) {
	job := new(Git_Job)
	job.kind = kind
	job.args = make([]string, len(args))
	for a, i in args { job.args[i] = strings.clone(a) }
	tui.run_task(int(kind), job, git_worker)
}

@(private = "file")
git_worker :: proc(data: rawptr) -> rawptr {
	job := cast(^Git_Job)data
	defer {
		for a in job.args { delete(a) }
		delete(job.args)
		free(job)
	}

	command := make([]string, len(job.args) + 1, context.temp_allocator)
	command[0] = "git"
	copy(command[1:], job.args)
	defer free_all(context.temp_allocator)

	res := new(Git_Result)
	res.kind = job.kind
	state, out, errout, err := os.process_exec(os.Process_Desc{command = command}, context.allocator)
	if err != nil {
		res.stderr = fmt.aprintf("failed to run git: %v", err)
		res.exit_code = -1
		return res
	}
	res.ok = state.success
	res.exit_code = state.exit_code
	res.stdout = string(out)
	res.stderr = string(errout)
	return res
}

git_result_free :: proc(r: ^Git_Result) {
	delete(r.stdout)
	delete(r.stderr)
	free(r)
}
