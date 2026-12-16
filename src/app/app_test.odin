package app

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(test)
test_colorize_diff :: proc(t: ^testing.T) {
	text := "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+new\n ctx\ncommit abc\n"
	spans := colorize_diff(text)
	defer delete(spans)
	testing.expect_value(t, len(spans), 8)
	testing.expect_value(t, spans[0].style, S.diff_meta)
	testing.expect_value(t, spans[1].style, S.diff_hdr)
	testing.expect_value(t, spans[3].style, S.diff_hunk)
	testing.expect_value(t, spans[4].style, S.diff_rem)
	testing.expect_value(t, spans[5].style, S.diff_add)
	testing.expect_value(t, spans[6].style, tui.STYLE_DEFAULT)
	testing.expect_value(t, spans[7].style, S.commit)
	// The text is not copied and keeps its newlines.
	testing.expect_value(t, spans[5].text, "+new\n")
}

@(test)
test_age_string :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect_value(t, age_string(5), "now")
	testing.expect_value(t, age_string(300), "5m")
	testing.expect_value(t, age_string(3 * 3600), "3h")
	testing.expect_value(t, age_string(2 * 86400), "2d")
	testing.expect_value(t, age_string(14 * 86400), "2w")
	testing.expect_value(t, age_string(400 * 86400), "1y")
}

@(test)
test_view_keeps_selection_across_reload :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	v: View
	defer view_destroy(&v)

	load :: proc(raw: string) -> git.Status {
		return git.status_parse(strings.clone(raw))
	}
	view_set_source(&v, load("1 .M N... 1 1 1 a b a.txt\x001 .M N... 1 1 1 a b b.txt\x001 .M N... 1 1 1 a b c.txt\x00"))
	testing.expect_value(t, len(v.items), 3)
	testing.expect_value(t, v.items[1].text, " M b.txt")
	v.list_state.selected = 2 // c.txt

	// a.txt disappears: c.txt moves to row 1 and stays selected.
	view_set_source(&v, load("1 .M N... 1 1 1 a b b.txt\x001 .M N... 1 1 1 a b c.txt\x00"))
	testing.expect_value(t, v.list_state.selected, 1)
	testing.expect_value(t, v.items[v.list_state.selected].text, " M c.txt")

	// The selected file vanishes: selection clamps into range.
	view_set_source(&v, load("1 .M N... 1 1 1 a b b.txt\x00"))
	testing.expect_value(t, v.list_state.selected, 0)
}

@(test)
test_word_wrap :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect_value(t, word_wrap("aaa bbb ccc", 7), "aaa bbb\nccc\n")
	testing.expect_value(t, word_wrap("one\n\ntwo", 10), "one\n\ntwo\n")
	testing.expect_value(t, word_wrap("averyveryverylongword x", 5), "averyveryverylongword\nx\n")
}

@(test)
test_local_name :: proc(t: ^testing.T) {
	testing.expect_value(t, local_name("origin/main"), "main")
	testing.expect_value(t, local_name("origin/feature/login"), "feature/login")
	testing.expect_value(t, local_name("noslash"), "noslash")
}

@(test)
test_branch_tabs :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	// Local tab: a marker column lines the names up, the checked-out branch is marked.
	local: View
	defer view_destroy(&local)
	view_set_source(&local, git.refs_parse(strings.clone(
		"refs/heads/main\x1fmain\x1fa\x1f*\x1forigin/main\x1f[ahead 1]\x1f2\x1fs\n" +
		"refs/heads/dev\x1fdev\x1fb\x1f \x1f\x1f\x1f1\x1fs\n",
	)))
	testing.expect_value(t, len(local.items), 2) // no headings or rules any more
	testing.expect_value(t, local.items[0].text, "* main ↑1")
	testing.expect_value(t, local.items[1].text, "  dev") // no upstream: nothing after the name
	testing.expect_value(t, local.items[0].style, S.branch_current)
	testing.expect_value(t, local.items[0].kind, tui.Item_Kind.Normal)
	testing.expect_value(t, view_key(&local, 1), "refs/heads/dev")

	// Every state of a branch against its upstream, shown with arrows like the title bar.
	sync: View
	defer view_destroy(&sync)
	view_set_source(&sync, git.refs_parse(strings.clone(
		"refs/heads/a\x1fa\x1f1\x1f \x1forigin/a\x1f[ahead 2]\x1f5\x1fs\n" +
		"refs/heads/b\x1fb\x1f2\x1f \x1forigin/b\x1f[behind 3]\x1f4\x1fs\n" +
		"refs/heads/c\x1fc\x1f3\x1f \x1forigin/c\x1f[ahead 1, behind 12]\x1f3\x1fs\n" +
		"refs/heads/d\x1fd\x1f4\x1f \x1forigin/d\x1f[gone]\x1f2\x1fs\n" +
		"refs/heads/e\x1fe\x1f5\x1f \x1forigin/e\x1f\x1f1\x1fs\n",
	)))
	want := []string{"  a ↑2", "  b ↓3", "  c ↑1 ↓12", "  d gone", "  e"}
	for w, i in want { testing.expect_value(t, sync.items[i].text, w) }

	// Remote tab: plain names in the remote colour.
	remote: View
	defer view_destroy(&remote)
	view_set_source(&remote, git.refs_parse(strings.clone(
		"refs/remotes/origin/main\x1forigin/main\x1fa\x1f \x1f\x1f\x1f2\x1fs\n" +
		"refs/remotes/origin/feature/x\x1forigin/feature/x\x1fb\x1f \x1f\x1f\x1f1\x1fs\n",
	)))
	testing.expect_value(t, len(remote.items), 2)
	testing.expect_value(t, remote.items[1].text, "origin/feature/x")
	testing.expect_value(t, remote.items[1].style, S.remote)
	testing.expect_value(t, local_name(remote.items[1].text), "feature/x")

	// Tags tab: plain names.
	tags: View
	defer view_destroy(&tags)
	view_set_source(&tags, git.refs_parse(strings.clone("refs/tags/v1\x1fv1\x1fa\x1f \x1f\x1f\x1f1\x1fs\n")))
	testing.expect_value(t, tags.items[0].text, "v1")

	// "does the local branch exist" is answered from the Local list.
	locals := local.source.(git.Ref_List)
	testing.expect(t, local_branch_exists(locals, "dev"))
	testing.expect(t, !local_branch_exists(locals, "feature/x"))
}

tree_status :: proc() -> git.Status {
	raw := strings.concatenate(
		{
			"1 .M N... 1 1 1 a b src/app/a.odin\x00",
			"1 M. N... 1 1 1 a b src/app/b.odin\x00",
			"1 .M N... 1 1 1 a b README.md\x00",
			"1 M. N... 1 1 1 a b top/x.txt\x00",
			"? src/tui/new.odin\x00",
		},
	)
	return git.status_parse(raw)
}

@(private = "file")
row_texts :: proc(v: ^View) -> []string {
	out := make([]string, len(v.items), context.temp_allocator)
	for it, i in v.items { out[i] = strings.trim_space(it.text) }
	return out
}

@(test)
test_status_tree_rows :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	v: View
	v.tree = true
	defer view_destroy(&v)
	view_set_source(&v, tree_status())

	// Folders come first (alphabetical), files after; counts are recursive.
	// Rows are trimmed here: nesting is shown by leading spaces.
	rows := row_texts(&v)
	want := []string {
		"▾ src/ (3)",
		"▾ app/ (2)",
		"M a.odin",
		"M b.odin",
		"▾ tui/ (1)",
		"?? new.odin",
		"▾ top/ (1)",
		"M x.txt",
		"M README.md",
	}
	testing.expect_value(t, len(rows), len(want))
	for w, i in want {
		words := strings.fields(rows[i], context.temp_allocator)
		testing.expect_value(t, strings.join(words, " ", context.temp_allocator), w)
	}

	// The status column stays put; names indent with their depth.
	name_col :: proc(text, name: string) -> int { return strings.index(text, name) }
	testing.expect_value(t, name_col(v.items[2].text, "a.odin"), 3 + 4) // "XY " + two levels
	testing.expect_value(t, name_col(v.items[7].text, "x.txt"), 3 + 2) // one level
	testing.expect_value(t, name_col(v.items[8].text, "README.md"), 3) // top level

	// Folder rows have no source entry; file rows map back to theirs.
	testing.expect_value(t, view_folder(&v, 0), "src")
	testing.expect_value(t, view_folder(&v, 1), "src/app")
	testing.expect_value(t, view_src(&v, 0), -1)
	testing.expect(t, view_src(&v, 2) >= 0)
	testing.expect_value(t, view_key(&v, 1), "dir|src/app")

	// Folder colour: src/app has an unstaged file, top/ is fully staged.
	testing.expect_value(t, v.items[1].style, S.changed)
	testing.expect_value(t, v.items[6].style, S.staged)

	// The selection starts on the first row and never needs a header skip.
	testing.expect_value(t, v.list_state.selected, 0)
}

@(test)
test_status_tree_fold :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	v: View
	v.tree = true
	defer view_destroy(&v)
	view_set_source(&v, tree_status())
	total := len(v.items)

	v.list_state.selected = 1 // src/app
	view_toggle_folder(&v, "src/app")
	testing.expect_value(t, len(v.items), total - 2) // a.odin, b.odin hidden
	testing.expect(t, strings.contains(v.items[1].text, "▸"))
	testing.expect_value(t, view_key(&v, v.list_state.selected), "dir|src/app") // selection followed the folder

	v.list_state.selected = 0 // fold the parent: everything below disappears
	view_toggle_folder(&v, "src")
	testing.expect_value(t, len(v.items), 4) // src, top, x.txt, README
	view_toggle_folder(&v, "src") // unfold: the inner fold is remembered
	testing.expect_value(t, len(v.items), total - 2)

	view_toggle_folder(&v, "src/app")
	testing.expect_value(t, len(v.items), total)
}

@(test)
test_status_flat_unchanged_when_tree_off :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	v: View
	defer view_destroy(&v)
	view_set_source(&v, tree_status())
	testing.expect_value(t, len(v.items), 5)
	testing.expect_value(t, view_folder(&v, 0), "")
	testing.expect(t, strings.contains(v.items[0].text, "src/app/a.odin"))
}

@(test)
test_path_under :: proc(t: ^testing.T) {
	testing.expect(t, path_under("src/app/a.odin", "src"))
	testing.expect(t, path_under("src/app/a.odin", "src/app"))
	testing.expect(t, !path_under("src/apple.odin", "src/app")) // a prefix is not a folder
	testing.expect(t, !path_under("src", "src"))
}

@(test)
test_activity_label :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	testing.expect_value(t, activity_label(&state), "")

	append(&state.activity, Activity{.List, .Status})
	testing.expect_value(t, activity_label(&state), "⟳ Loading changes…")
	append(&state.activity, Activity{.Detail, .Commits})
	testing.expect_value(t, activity_label(&state), "⟳ Loading changes… +1") // lists outrank detail loads

	// A user action takes the label, and the others are counted.
	append(&state.activity, Activity{.Push, .Status})
	testing.expect_value(t, activity_label(&state), "⟳ Pushing… +2")

	// Finishing jobs removes exactly one matching entry each.
	finish_activity(&state, .Push, .Status)
	finish_activity(&state, .Push, .Status) // no second push: nothing happens
	testing.expect_value(t, len(state.activity), 2)
	finish_activity(&state, .List, .Status)
	testing.expect_value(t, activity_label(&state), "⟳ Loading commit…")
	finish_activity(&state, .Detail, .Commits)
	testing.expect_value(t, activity_label(&state), "")

	for k in ([]struct{ k: Task_Kind, want: string }{
		{.Commit, "⟳ Committing…"}, {.Pull, "⟳ Pulling…"}, {.Checkout, "⟳ Checking out…"},
		{.Stage, "⟳ Staging…"}, {.Root, "⟳ Opening repository…"},
	}) {
		clear(&state.activity)
		append(&state.activity, Activity{k.k, .Status})
		testing.expect_value(t, activity_label(&state), k.want)
	}
}

@(test)
test_version_label :: proc(t: ^testing.T) {
	testing.expect(t, strings.has_prefix(version_label(), "v"))
	testing.expect(t, len(version_label()) > 1)
}

@(private = "file")
rename_status :: proc() -> git.Status {
	return git.status_parse(
		strings.concatenate(
			{
				"2 R. N... 100644 100644 100644 a b R100 src/new.txt\x00old/place.txt\x00",
				"2 .R N... 100644 100644 100644 a b R100 src/intent.txt\x00src/was.txt\x00",
				"1 M. N... 100644 100644 100644 a b src/plain.txt\x00",
				"2 R. N... 100644 100644 100644 a b R100 inside/moved.txt\x00elsewhere/moved.txt\x00",
			},
		),
	)
}

@(test)
test_rename_paths_for_staging :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	s := rename_status()
	defer git.status_free(&s)
	testing.expect_value(t, len(s.entries), 4)

	// Unstaging a staged rename takes the old path along; otherwise its deletion would stay staged.
	staged_rename := s.entries[0]
	testing.expect_value(t, staged_rename.kind, git.Entry_Kind.Renamed)
	testing.expect(t, slice.equal(rename_sources(staged_rename, true), []string{"old/place.txt"}))
	// Staging has nothing to add for the old path (it no longer exists), so the old path would only make git complain.
	testing.expect_value(t, len(rename_sources(staged_rename, false)), 0)
	// An unstaged rename (intent-to-add) is one change on both paths either way.
	testing.expect(t, slice.equal(rename_sources(s.entries[1], false), []string{"src/was.txt"}))
	testing.expect(t, slice.equal(rename_sources(s.entries[1], true), []string{"src/was.txt"}))
	// Ordinary files never get an extra path.
	testing.expect_value(t, len(rename_sources(s.entries[2], true)), 0)
	testing.expect_value(t, len(rename_sources(s.entries[2], false)), 0)

	// A folder: unstaging includes the old locations of renames inside it, even from outside the folder; staging adds nothing.
	testing.expect(t, slice.equal(folder_rename_sources(s, "inside", true), []string{"elsewhere/moved.txt"}))
	testing.expect(t, slice.equal(folder_rename_sources(s, "src", true), []string{"old/place.txt", "src/was.txt"}))
	testing.expect_value(t, len(folder_rename_sources(s, "src", false)), 0)
	testing.expect_value(t, len(folder_rename_sources(s, "other", true)), 0)
}

@(test)
test_job_clone_copies_extra_paths :: proc(t: ^testing.T) {
	temp := []string{"new.txt", "old.txt"}
	j := job_clone(Job{kind = .Stage, path = "a", extra_paths = temp})
	defer job_free(&j)
	testing.expect_value(t, len(j.extra_paths), 2)
	testing.expect(t, raw_data(j.extra_paths[0]) != raw_data(temp[0])) // owned copies, safe to outlive the caller's strings
	testing.expect_value(t, j.extra_paths[1], "old.txt")
}

@(test)
test_one_repo_mutation_at_a_time :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	state.repo = .Ready
	state.repo_dir = strings.clone("/nonexistent-gitgud-test")

	// Something is already running: every other repo-changing job is refused and nothing is started.
	state.mutating = .Push
	for kind in ([]Task_Kind{.Stage, .Checkout, .Commit, .Push, .Pull}) {
		started := run_job(&state, Job{kind = kind, dir = state.repo_dir})
		testing.expectf(t, !started, "%v started while a push was running", kind)
	}
	testing.expect_value(t, len(state.activity), 0)
	testing.expect_value(t, state.mutating, Task_Kind.Push)
	testing.expect_value(t, state.status, "Busy: still pushing, try again in a moment")

	// The user-facing entry points refuse too: Space, stage all, checkout, push, pull.
	view_set_source(&state.views[.Status], rename_status())
	for a in ([]Action{.Stage, .Stage_All, .Activate, .Push, .Pull, .Checkout}) { apply_action(&state, a) }
	testing.expect_value(t, len(state.activity), 0)

	// A refused commit keeps its text, un-busies the form and says why.
	state.modal = Modal{kind = .Commit}
	tui.text_edit_insert_string(&state.modal.form.subject, "message")
	submit_commit(&state)
	form := &state.modal.form
	testing.expect(t, !form.busy)
	testing.expect(t, strings.contains(form.error, "pushing"), form.error)
	testing.expect_value(t, tui.text_edit_string(&form.subject, context.temp_allocator), "message")
	modal_close(&state)

	// Loads are reads: they are not blocked by a running mutation.
	testing.expect(t, !is_mutation(.List) && !is_mutation(.Detail) && !is_mutation(.Root))
	testing.expect(t, is_mutation(.Stage) && is_mutation(.Checkout) && is_mutation(.Commit) && is_mutation(.Push) && is_mutation(.Pull))

	// The guard is released when the job finishes, whatever its outcome (a failed push included).
	for kind in ([]Task_Kind{.Push, .Stage, .Checkout, .Pull}) {
		state.mutating = kind
		append(&state.activity, Activity{kind, .Status})
		res := new(Result)
		res.kind, res.err = kind, strings.clone("boom")
		handle_custom(&state, tui.Custom_Event{int(kind), res})
		testing.expectf(t, state.mutating == .None, "%v did not release the guard", kind)
		modal_close(&state)
	}
	testing.expect_value(t, len(state.activity), 0)
}

@(test)
test_shutdown_waits_for_workers_and_frees_results :: proc(t: ^testing.T) {
	// Workers allocate through a tracking allocator that is destroyed right after shutdown_tasks:
	// if any worker or result outlived it, the allocation map would not be empty (or memory would be corrupted).
	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, runtime.heap_allocator())
	state: App_State
	{
		context.allocator = mem.tracking_allocator(&track)
		state = app_init()
		for _ in 0 ..< 12 {
			append(&state.activity, Activity{.None, .Status})
			spawn(Job{kind = .None, key = "k", dir = "d"}) // a worker that builds a Result and posts it
		}
		shutdown_tasks(&state)
		app_destroy(&state)
	}
	leaks := len(track.allocation_map)
	mem.tracking_allocator_destroy(&track)
	testing.expect_value(t, leaks, 0)
	testing.expect_value(t, tui.tasks_running(), 0)
	testing.expect(t, tui.next_posted() == nil, "no result may be left in the queue")
}

@(test)
test_commits_page_in_as_you_scroll :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	make_log :: proc(n: int) -> git.Commit_List {
		sb := strings.builder_make(context.temp_allocator)
		for i in 0 ..< n { fmt.sbprintf(&sb, "h%d\x1fAda\x1f1700000000\x1f\x1fsubject %d\x00", i, i) }
		return git.log_parse(strings.clone(strings.to_string(sb)))
	}
	state := app_init()
	defer app_destroy(&state)
	state.repo = .Ready
	v := &state.views[.Commits]

	// Nothing is requested before the log is loaded, nor while it is loading.
	testing.expect(t, !commits_want_more(v))
	v.limit = COMMITS_PAGE
	view_set_source(v, make_log(COMMITS_PAGE))
	v.loading = true
	v.list_state.selected = COMMITS_PAGE - 1
	testing.expect(t, !commits_want_more(v))
	v.loading = false

	// Near the top of a full page: no. Within COMMITS_PREFETCH rows of its end: yes.
	v.list_state.selected = 0
	testing.expect(t, !commits_want_more(v))
	v.list_state.selected = COMMITS_PAGE - COMMITS_PREFETCH - 1
	testing.expect(t, !commits_want_more(v))
	v.list_state.selected = COMMITS_PAGE - COMMITS_PREFETCH
	testing.expect(t, commits_want_more(v))

	// A result with fewer commits than asked for means the history is complete: never ask again.
	state.next_seq = 5
	v.list_seq = 5
	v.loading = true
	v.limit = COMMITS_PAGE
	res := new(Result)
	res.kind, res.view, res.seq = .List, .Commits, 5
	res.payload = make_log(42)
	apply_list(&state, res)
	delete(res.key); delete(res.text); delete(res.err); free(res)
	testing.expect(t, v.exhausted)
	v.list_state.selected = len(v.items) - 1
	testing.expect(t, !commits_want_more(v))

	// A full page leaves it open, and choosing another branch starts over (new limit, not exhausted).
	v.exhausted = false
	view_reset(v)
	testing.expect_value(t, v.limit, 0)
	testing.expect(t, !v.exhausted)
}

@(test)
test_staged_unstaged_headings_are_styled :: proc(t: ^testing.T) {
	text := "── Staged: will be committed ──\ndiff --git a/f b/f\n+one\n── Unstaged: not staged yet ──\n+two\n"
	spans := colorize_diff(text)
	defer delete(spans)
	testing.expect_value(t, len(spans), 5)
	testing.expect_value(t, spans[0].style, S.header)
	testing.expect_value(t, spans[3].style, S.header)
	testing.expect_value(t, spans[2].style, S.diff_add) // ordinary lines are unaffected
	testing.expect_value(t, spans[4].style, S.diff_add)
}

@(test)
test_printable_shows_control_characters :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	alloc := context.temp_allocator
	testing.expect_value(t, printable("plain name.txt", alloc), "plain name.txt")
	testing.expect_value(t, printable("ünï.txt", alloc), "ünï.txt") // non-ASCII text is not touched
	testing.expect_value(t, printable("new\nline.txt", alloc), "new␊line.txt")
	testing.expect_value(t, printable("a\tb", alloc), "a␉b")
	testing.expect_value(t, printable("x\x1b]0;title\x07y", alloc), "x␛]0;title␇y") // the escape sequence is inert text
	testing.expect_value(t, printable("del\x7f", alloc), "del␡")
	testing.expect_value(t, printable("c1\u009bcsi", alloc), "c1\uFFFDcsi")

	// Rows built from such names are safe and readable.
	state := app_init()
	defer app_destroy(&state)
	state.views[.Status].tree = false
	view_set_source(&state.views[.Status], git.status_parse(strings.clone("? new\nline.txt\x00? esc\x1b[2Jname\x00")))
	items := state.views[.Status].items
	testing.expect_value(t, items[0].text, "?? new␊line.txt")
	testing.expect_value(t, items[1].text, "?? esc␛[2Jname")
}

@(test)
test_detached_head_title_has_the_hash :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	st := git.status_parse(strings.clone("# branch.oid 0123456789abcdef0123456789abcdef01234567\x00# branch.head (detached)\x00"))
	defer git.status_free(&st)
	set_title(&state, st)
	testing.expect_value(t, state.title, " gitgud  (detached at 0123456) ")

	named := git.status_parse(strings.clone("# branch.oid 0123456789abcdef0123456789abcdef01234567\x00# branch.head main\x00"))
	defer git.status_free(&named)
	set_title(&state, named)
	testing.expect_value(t, state.title, " gitgud  main ")

	unborn := git.status_parse(strings.clone("# branch.oid (initial)\x00# branch.head main\x00"))
	defer git.status_free(&unborn)
	set_title(&state, unborn)
	testing.expect_value(t, state.title, " gitgud  main ")
}
