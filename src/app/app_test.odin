package app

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
	testing.expect_value(t, local.items[0].text, "* main [ahead 1]")
	testing.expect_value(t, local.items[1].text, "  dev ")
	testing.expect_value(t, local.items[0].style, S.branch_current)
	testing.expect_value(t, local.items[0].kind, tui.Item_Kind.Normal)
	testing.expect_value(t, view_key(&local, 1), "refs/heads/dev")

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
