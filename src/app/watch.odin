package app

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import "../tui"

// Noticing changes made outside gitgud.
//
//  * When the terminal window regains focus (terminals that report focus) every
//    list is reloaded: that catches files edited in an editor, which git itself
//    gives no signal for.
//  * While the window is in front, the kernel tells us when something in the
//    .git directory changes (inotify on Linux, kqueue on macOS and the BSDs).
//    The notification only wakes the loop: what changed is decided by comparing
//    the modification times of a few files (watch_stamp) with the last look, so
//    noise such as lock files never causes a reload.
//  * Without a file watcher (Windows, or if it could not be set up) the same
//    comparison runs every WATCH_INTERVAL_MS instead.
//
// While the window is not focused nothing wakes the app at all: an idle gitgud
// uses no CPU, and coming back to it reloads everything. `r` always forces a reload.

WATCH_INTERVAL_MS :: 1000

// watch_timeout is how long the main loop may sleep: forever when something else
// wakes it (an unfocused window reloads on return, a file watcher notifies), else
// one poll interval.
watch_timeout :: proc(state: ^App_State) -> int {
	if state.unfocused || state.fs_watch.fd > 0 { return -1 }
	return WATCH_INTERVAL_MS
}

// watch_start (re)creates the file watcher for the repository's git directory.
watch_start :: proc(state: ^App_State) {
	watch_stop(state)
	if !state.cfg.auto_refresh || state.git_dir == "" { return }
	state.fs_watch = fs_watch_open(state.git_dir)
	tui.set_wait_fd(state.fs_watch.fd if state.fs_watch.fd > 0 else -1)
}

watch_stop :: proc(state: ^App_State) {
	tui.set_wait_fd(-1)
	fs_watch_close(&state.fs_watch)
}

// watch_dirs are the directories the file watcher listens to: the git directory
// (index, HEAD, packed-refs, FETCH_HEAD and MERGE_HEAD are created or replaced
// in it), the reflogs, and the ref directories with one level below them (remote
// names, branch name prefixes like feature/).
watch_dirs :: proc(git_dir: string) -> []cstring {
	out := make([dynamic]cstring, context.temp_allocator)
	add :: proc(out: ^[dynamic]cstring, git_dir, rel: string) {
		path, _ := filepath.join({git_dir, rel}, context.temp_allocator)
		if os.is_directory(path) { append(out, strings.clone_to_cstring(path, context.temp_allocator)) }
	}
	add(&out, git_dir, "")
	add(&out, git_dir, "logs")
	for base in ([]string{"refs", "refs/heads", "refs/tags", "refs/remotes"}) {
		add(&out, git_dir, base)
		if base == "refs" || base == "refs/tags" { continue }
		dir, _ := filepath.join({git_dir, base}, context.temp_allocator)
		entries, err := os.read_all_directory_by_path(dir, context.temp_allocator)
		if err != nil { continue }
		for e in entries {
			if e.type == .Directory {
				rel, _ := filepath.join({base, e.name}, context.temp_allocator)
				add(&out, git_dir, rel)
			}
		}
	}
	return out[:]
}

// watch_files are single files whose contents git changes in place (a directory
// watch would not report that on every platform).
watch_files :: proc(git_dir: string) -> []cstring {
	out := make([dynamic]cstring, context.temp_allocator)
	for name in ([]string{"logs/HEAD", "FETCH_HEAD"}) {
		path, _ := filepath.join({git_dir, name}, context.temp_allocator)
		if os.exists(path) { append(&out, strings.clone_to_cstring(path, context.temp_allocator)) }
	}
	return out[:]
}

// What is stat-ed in the git directory (index: staging; HEAD and logs/HEAD:
// checkout, commit, reset, pull; packed-refs and the refs directories: branches
// and tags created or deleted; FETCH_HEAD: fetch; refs/stash: stash push / pop).
@(private = "file")
WATCHED := [?]string{"index", "HEAD", "logs/HEAD", "packed-refs", "FETCH_HEAD", "refs/stash", "refs/heads", "refs/tags", "refs/remotes", "MERGE_HEAD"}

Watch_Stamp :: [len(WATCHED)]i64

// watch_stamp is the modification time (ns since the epoch, 0 when the file does not exist) of each watched file.
watch_stamp :: proc(git_dir: string) -> (stamp: Watch_Stamp) {
	if git_dir == "" { return }
	for name, i in WATCHED {
		path, _ := filepath.join({git_dir, name}, context.temp_allocator)
		if fi, err := os.stat(path, context.temp_allocator); err == nil { stamp[i] = time.to_unix_nanoseconds(fi.modification_time) }
	}
	return
}

// watch_poll looks for changes made outside the app and reloads when it finds
// some. It reports whether anything happened, so the main loop knows to repaint.
watch_poll :: proc(state: ^App_State) -> bool {
	fs_watch_drain(&state.fs_watch) // always: an undrained descriptor would wake the loop again at once
	if state.unfocused || !state.cfg.auto_refresh || state.repo != .Ready || state.git_dir == "" { return false }
	now := watch_stamp(state.git_dir)
	if now == state.watch { return false }
	if state.mutating != .None { return false } // our own change is under way; its result re-baselines
	state.watch = now
	reload_all(state)
	return true
}

// focus_gained reloads everything when the window comes back to the front.
focus_gained :: proc(state: ^App_State) {
	state.unfocused = false
	if !state.cfg.auto_refresh || state.repo != .Ready { return }
	state.watch = watch_stamp(state.git_dir)
	reload_all(state)
}
