package app

import "core:fmt"
import "core:os"
import "core:testing"
import "core:time"

import "../tui"

@(private = "file")
touch :: proc(path: string, text := "x") {
	_ = os.write_entire_file_from_string(path, text)
}

// set_mtime moves a file's modification time a few seconds forward, so the test does not depend on clock resolution.
@(private = "file")
bump :: proc(path: string, seconds: int) {
	t := time.time_add(time.now(), time.Duration(seconds) * time.Second)
	_ = os.change_times(path, t, t)
}

@(test)
test_watch_stamp_notices_git_files :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir, derr := os.make_directory_temp("", "gitgud-watch-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	touch(fmt.tprintf("%s/index", dir))
	touch(fmt.tprintf("%s/HEAD", dir))
	base := watch_stamp(dir)
	testing.expect(t, base == watch_stamp(dir), "nothing changed: same stamp")
	testing.expect(t, watch_stamp("") == Watch_Stamp{}, "no git directory: empty stamp")

	// Staging (index), a checkout (HEAD), a fetch (FETCH_HEAD) and a stash (refs/stash) each change the stamp.
	bump(fmt.tprintf("%s/index", dir), 5)
	s1 := watch_stamp(dir)
	testing.expect(t, s1 != base, "index changed")
	touch(fmt.tprintf("%s/FETCH_HEAD", dir))
	testing.expect(t, watch_stamp(dir) != s1, "a new FETCH_HEAD shows up")
	s2 := watch_stamp(dir)
	_ = os.make_directory_all(fmt.tprintf("%s/refs", dir))
	touch(fmt.tprintf("%s/refs/stash", dir))
	testing.expect(t, watch_stamp(dir) != s2, "a stash shows up")
	s3 := watch_stamp(dir)
	_ = os.remove(fmt.tprintf("%s/refs/stash", dir))
	testing.expect(t, watch_stamp(dir) != s3, "dropping the last stash shows up")
}

@(test)
test_watch_poll_reloads_on_outside_changes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir, derr := os.make_directory_temp("", "gitgud-watch-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	touch(fmt.tprintf("%s/index", dir))
	state := new_test_state()
	defer app_destroy(&state)
	state.repo, state.cfg.auto_refresh = .Ready, true
	state.git_dir = fmt.aprintf("%s", dir)
	state.watch = watch_stamp(dir)

	testing.expect(t, !watch_poll(&state), "nothing changed")
	bump(fmt.tprintf("%s/index", dir), 7) // someone staged a file in another terminal
	testing.expect(t, watch_poll(&state), "an outside change is noticed")
	testing.expect(t, !watch_poll(&state), "and only once")

	// While we are changing the repository ourselves the change is not "outside"; the result re-baselines.
	bump(fmt.tprintf("%s/index", dir), 9)
	state.mutating = .Stage
	testing.expect(t, !watch_poll(&state))
	state.mutating = .None
	testing.expect(t, watch_poll(&state), "it is picked up once nothing of ours is running")

	// Switched off, not ready, or no git directory: never.
	bump(fmt.tprintf("%s/index", dir), 11)
	state.cfg.auto_refresh = false
	testing.expect(t, !watch_poll(&state))
	state.cfg.auto_refresh, state.repo = true, .Failed
	testing.expect(t, !watch_poll(&state))
	state.repo = .Ready
	delete(state.git_dir)
	state.git_dir = ""
	testing.expect(t, !watch_poll(&state))
}

@(test)
test_focus_gained_resyncs :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir, derr := os.make_directory_temp("", "gitgud-watch-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	touch(fmt.tprintf("%s/index", dir))
	state := new_test_state()
	defer app_destroy(&state)
	state.repo, state.cfg.auto_refresh = .Ready, true
	state.git_dir = fmt.aprintf("%s", dir)

	// Focus in re-reads the stamp (so the poll does not reload a second time for the same change) ...
	bump(fmt.tprintf("%s/index", dir), 5)
	handle_event(&state, tui.Focus_Event{focused = true})
	testing.expect(t, state.watch == watch_stamp(dir))
	testing.expect(t, !watch_poll(&state), "the focus reload already covered it")
	// ... losing focus does nothing, and neither does it when auto refresh is off.
	bump(fmt.tprintf("%s/index", dir), 8)
	handle_event(&state, tui.Focus_Event{focused = false})
	testing.expect(t, state.watch != watch_stamp(dir))
	state.cfg.auto_refresh = false
	handle_event(&state, tui.Focus_Event{focused = true})
	testing.expect(t, state.watch != watch_stamp(dir))
}

@(test)
test_auto_refresh_setting :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for c in ([]struct {
			value: string,
			want:  bool,
		}{{"true", true}, {"On", true}, {"yes", true}, {"false", false}, {"off", false}, {"NO", false}}) {
		cfg := config_parse(fmt.tprintf("auto_refresh = %s\n", c.value), {auto_refresh = !c.want})
		testing.expectf(t, cfg.auto_refresh == c.want && len(cfg.warnings) == 0, "auto_refresh = %s", c.value)
		config_destroy(&cfg)
	}
	bad := config_parse("auto_refresh = sometimes\n", {auto_refresh = true})
	defer config_destroy(&bad)
	testing.expect(t, bad.auto_refresh, "a bad value keeps the default")
	testing.expect_value(t, len(bad.warnings), 1)
}

@(test)
test_fs_watch_reports_changes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	dir, derr := os.make_directory_temp("", "gitgud-fswatch-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	_ = os.make_directory_all(fmt.tprintf("%s/refs/heads", dir))
	_ = os.make_directory_all(fmt.tprintf("%s/logs", dir))
	touch(fmt.tprintf("%s/HEAD", dir))
	touch(fmt.tprintf("%s/logs/HEAD", dir))

	w := fs_watch_open(dir)
	defer fs_watch_close(&w)
	if w.fd <= 0 { return } // no watcher on this platform
	testing.expect(t, !fs_watch_drain(&w), "nothing happened yet")

	// waits up to a second for the kernel's notification
	changed_after :: proc(w: ^Fs_Watch) -> bool {
		for _ in 0 ..< 100 {
			if fs_watch_drain(w) { return true }
			time.sleep(10 * time.Millisecond)
		}
		return false
	}

	// What git does: write a lock file, rename it over the real one ...
	touch(fmt.tprintf("%s/index.lock", dir))
	_ = os.rename(fmt.tprintf("%s/index.lock", dir), fmt.tprintf("%s/index", dir))
	testing.expect(t, changed_after(&w), "a replaced index")
	// ... append to a reflog in place ...
	touch(fmt.tprintf("%s/logs/HEAD", dir), "more")
	testing.expect(t, changed_after(&w), "an appended reflog")
	// ... and create a branch (a new ref file).
	touch(fmt.tprintf("%s/refs/heads/topic", dir))
	testing.expect(t, changed_after(&w), "a new branch")
	// A change after a notification is still seen (watches were re-armed where needed).
	_ = os.remove(fmt.tprintf("%s/refs/heads/topic", dir))
	testing.expect(t, changed_after(&w), "a deleted branch")
	testing.expect(t, !fs_watch_drain(&w), "drained")
}

@(test)
test_unfocused_window_sleeps :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := new_test_state()
	defer app_destroy(&state)
	testing.expect_value(t, watch_timeout(&state), WATCH_INTERVAL_MS) // no file watcher: poll
	handle_event(&state, tui.Focus_Event{focused = false})
	testing.expect_value(t, watch_timeout(&state), -1) // nothing wakes an unfocused window
	testing.expect(t, !watch_poll(&state))
	handle_event(&state, tui.Focus_Event{focused = true})
	testing.expect(t, !state.unfocused)
	testing.expect_value(t, watch_timeout(&state), WATCH_INTERVAL_MS)
}
