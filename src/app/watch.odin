package app

import "core:os"
import "core:path/filepath"
import "core:time"

// Noticing changes made outside gitgud.
//
//  * When the terminal window regains focus (terminals that report focus) every
//    list is reloaded: that catches files edited in an editor, which git itself
//    gives no signal for.
//  * Every WATCH_INTERVAL_MS the modification times of a few files in the .git
//    directory are compared with the last look: commits, checkouts, staging,
//    stashes and fetches done in another terminal all touch one of them.
//
// Neither needs a thread or a platform file-watching API: a handful of stat
// calls per second is invisible, and `r` always forces a reload.

WATCH_INTERVAL_MS :: 1000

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
	if !state.cfg.auto_refresh || state.repo != .Ready || state.git_dir == "" { return false }
	now := watch_stamp(state.git_dir)
	if now == state.watch { return false }
	if state.mutating != .None { return false } // our own change is under way; its result re-baselines
	state.watch = now
	reload_all(state)
	return true
}

// focus_gained reloads everything when the window comes back to the front.
focus_gained :: proc(state: ^App_State) {
	if !state.cfg.auto_refresh || state.repo != .Ready { return }
	state.watch = watch_stamp(state.git_dir)
	reload_all(state)
}
