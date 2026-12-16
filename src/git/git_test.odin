package git

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(test)
test_status_parse :: proc(t: ^testing.T) {
	raw := strings.concatenate(
		{
			"# branch.oid abc123\x00# branch.head main\x00# branch.upstream origin/main\x00# branch.ab +2 -1\x00",
			"1 .M N... 100644 100644 100644 aaa bbb src/a file.odin\x00",
			"1 M. N... 100644 100644 100644 aaa bbb README.md\x00",
			"2 R. N... 100644 100644 100644 aaa bbb R100 new name.txt\x00old name.txt\x00",
			"u UU N... 100644 100644 100644 100644 a b c conflict.txt\x00",
			"? untracked dir/new.txt\x00",
		},
	)
	s := status_parse(raw)
	defer status_free(&s)
	testing.expect_value(t, s.branch, "main")
	testing.expect_value(t, s.upstream, "origin/main")
	testing.expect_value(t, s.ahead, 2)
	testing.expect_value(t, s.behind, 1)
	testing.expect_value(t, len(s.entries), 5)

	e := s.entries[0]
	testing.expect_value(t, e.path, "src/a file.odin")
	testing.expect(t, e.x == ' ' && e.y == 'M')
	testing.expect(t, !entry_is_staged(e) && entry_is_unstaged(e))

	testing.expect(t, entry_is_staged(s.entries[1]) && !entry_is_unstaged(s.entries[1]))

	r := s.entries[2]
	testing.expect_value(t, r.kind, Entry_Kind.Renamed)
	testing.expect_value(t, r.path, "new name.txt")
	testing.expect_value(t, r.orig_path, "old name.txt")

	testing.expect_value(t, s.entries[3].kind, Entry_Kind.Unmerged)
	testing.expect_value(t, s.entries[3].path, "conflict.txt")
	testing.expect_value(t, s.entries[4].kind, Entry_Kind.Untracked)
	testing.expect_value(t, s.entries[4].path, "untracked dir/new.txt")
}

@(test)
test_status_parse_unborn :: proc(t: ^testing.T) {
	s := status_parse(strings.clone("# branch.oid (initial)\x00# branch.head main\x00A. N... 000000 100644 100644 a b f.txt\x00"))
	defer status_free(&s)
	testing.expect_value(t, s.branch, "main")
	testing.expect_value(t, s.oid, "(initial)")
	testing.expect_value(t, s.ahead, 0)
}

@(test)
test_log_parse :: proc(t: ^testing.T) {
	l := log_parse(strings.clone("h1\x1fAda\x1f1700000000\x1fHEAD -> main\x1ffirst: subject\x00h2\x1fBob\x1f1600000000\x1f\x1fsecond\x00"))
	defer commit_list_free(&l)
	testing.expect_value(t, len(l.commits), 2)
	testing.expect_value(t, l.commits[0].author, "Ada")
	testing.expect_value(t, l.commits[0].time, 1700000000)
	testing.expect_value(t, l.commits[0].subject, "first: subject")
	testing.expect_value(t, l.commits[1].refs, "")
	testing.expect_value(t, commit_short(Commit{hash = "abcdef0123"}), "abcdef0")
}

@(test)
test_stash_and_refs_parse :: proc(t: ^testing.T) {
	sl := stash_parse(strings.clone("stash@{0}\x1f1700000000\x1fWIP on main: abc subj\x00stash@{1}\x1f1600000000\x1fOn main: x\x00"))
	defer stash_list_free(&sl)
	testing.expect_value(t, len(sl.stashes), 2)
	testing.expect_value(t, sl.stashes[1].ref, "stash@{1}")

	rl := refs_parse(
		strings.clone(
			"refs/heads/main\x1fmain\x1fabc\x1f*\x1forigin/main\x1f[ahead 1]\x1f1700000000\x1fsubj one\n" +
			"refs/remotes/origin/HEAD\x1forigin\x1fabc\x1f \x1f\x1f\x1f1700000000\x1f\n" +
			"refs/heads/feat/x\x1ffeat/x\x1fdef\x1f \x1f\x1f\x1f1600000000\x1fsubj two\n",
		),
	)
	defer ref_list_free(&rl)
	testing.expect_value(t, len(rl.refs), 2) // origin/HEAD alias dropped
	testing.expect(t, rl.refs[0].current && !rl.refs[1].current)
	testing.expect_value(t, rl.refs[0].track, "[ahead 1]")
	testing.expect_value(t, rl.refs[0].upstream, "origin/main")
	testing.expect_value(t, rl.refs[1].name, "feat/x")
	testing.expect_value(t, rl.refs[1].subject, "subj two")
}

@(private = "file")
sh :: proc(dir: string, args: ..string) -> bool {
	res := run(args, dir)
	defer run_result_free(&res)
	return res.ok
}

// End-to-end against a real throwaway repository (skipped without git).
@(test)
test_real_repo :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }

	tmp, terr := os.make_directory_temp("", "gitgud-test-*", context.allocator)
	if terr != nil { return }
	defer {
		os.remove_all(tmp)
		delete(tmp)
	}
	write :: proc(dir, name, text: string) {
		p := fmt.tprintf("%s/%s", dir, name)
		_ = os.write_entire_file_from_string(p, text)
	}

	testing.expect(t, sh(tmp, "init", "-q", "-b", "main"))
	testing.expect(t, sh(tmp, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(tmp, "config", "user.name", "Test"))
	testing.expect(t, sh(tmp, "config", "commit.gpgsign", "false"))

	// Unborn branch: a staged new file, no HEAD.
	write(tmp, "a.txt", "one\n")
	testing.expect(t, sh(tmp, "add", "a.txt"))
	st, err := status_load(tmp)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(st.entries), 1)
	testing.expect(t, entry_is_staged(st.entries[0]))
	status_free(&st)

	ll, lerr := log_load(10, "", tmp)
	testing.expect_value(t, lerr, "")
	testing.expect_value(t, len(ll.commits), 0)
	commit_list_free(&ll)

	testing.expect(t, sh(tmp, "commit", "-q", "-m", "first"))
	write(tmp, "a.txt", "one\ntwo\n")
	write(tmp, "new file.txt", "hello\n")

	st, err = status_load(tmp)
	testing.expect_value(t, len(st.entries), 2)
	testing.expect_value(t, st.branch, "main")
	for e in st.entries {
		text, derr := diff_load(.Untracked if e.kind == .Untracked else .Worktree_Vs_Head, e.path, e.orig_path, "", tmp)
		testing.expect_value(t, derr, "")
		testing.expect(t, strings.contains(text, "+") && strings.contains(text, e.path))
		delete(text)
	}
	status_free(&st)

	// Stage, then unstage.
	testing.expect_value(t, stage_path("a.txt", false, tmp), "")
	st, _ = status_load(tmp)
	for e in st.entries { if e.path == "a.txt" { testing.expect(t, entry_is_staged(e) && !entry_is_unstaged(e)) } }
	status_free(&st)
	testing.expect_value(t, stage_path("a.txt", true, tmp), "")
	st, _ = status_load(tmp)
	for e in st.entries { if e.path == "a.txt" { testing.expect(t, !entry_is_staged(e) && entry_is_unstaged(e)) } }
	status_free(&st)

	ll, _ = log_load(10, "", tmp)
	testing.expect_value(t, len(ll.commits), 1)
	testing.expect_value(t, ll.commits[0].subject, "first")
	text, _ := diff_load(.Commit, "", "", ll.commits[0].hash, tmp)
	testing.expect(t, strings.contains(text, "first"))
	delete(text)
	commit_list_free(&ll)

	testing.expect(t, sh(tmp, "branch", "feature"))
	testing.expect(t, sh(tmp, "tag", "-a", "v1", "-m", "release one"))
	bare, _ := os.make_directory_temp("", "gitgud-remote-*", context.allocator)
	defer {
		os.remove_all(bare)
		delete(bare)
	}
	testing.expect(t, sh(bare, "init", "-q", "--bare", "-b", "main"))
	testing.expect(t, sh(tmp, "remote", "add", "origin", bare))
	testing.expect(t, sh(tmp, "push", "-q", "-u", "origin", "main", "feature"))
	testing.expect(t, sh(tmp, "branch", "-D", "feature")) // now only origin/feature exists
	testing.expect(t, sh(tmp, "branch", "zzz-local"))

	locals, lberr := refs_load(.Local, tmp)
	testing.expect_value(t, lberr, "")
	testing.expect_value(t, len(locals.refs), 2) // main and zzz-local; "feature" now exists only on the remote
	for r in locals.refs {
		testing.expect(t, !ref_is_remote(r))
		testing.expect_value(t, r.current, r.name == "main")
	}
	ref_list_free(&locals)

	remotes, rerr := refs_load(.Remote, tmp)
	testing.expect_value(t, rerr, "")
	rnames := make([dynamic]string, context.temp_allocator)
	for r in remotes.refs {
		testing.expect(t, ref_is_remote(r))
		append(&rnames, r.name)
	}
	testing.expect_value(t, len(remotes.refs), 2) // origin/main and origin/feature; no origin/HEAD alias
	testing.expect(t, slice.contains(rnames[:], "origin/feature"))
	testing.expect(t, slice.contains(rnames[:], "origin/main"))
	ref_list_free(&remotes)

	// Checkout flows.
	testing.expect_value(t, checkout_track("feature", "origin/feature", tmp), "")
	cur, _ := refs_load(.Local, tmp)
	for r in cur.refs { if r.name == "feature" { testing.expect(t, r.current && r.upstream == "origin/feature") } }
	ref_list_free(&cur)
	testing.expect_value(t, checkout_branch("main", tmp), "")
	bad := checkout_branch("does-not-exist", tmp)
	testing.expect(t, bad != "")
	delete(bad)
	testing.expect_value(t, checkout_detached("v1", tmp), "")
	st, _ = status_load(tmp)
	testing.expect_value(t, st.branch, "(detached)")
	status_free(&st)
	testing.expect_value(t, checkout_branch("main", tmp), "")

	// Dirty file that differs between branches blocks the checkout with git's message.
	testing.expect(t, sh(tmp, "checkout", "-q", "-b", "other"))
	write(tmp, "a.txt", "other branch\n")
	testing.expect(t, sh(tmp, "commit", "-qam", "other change"))
	testing.expect(t, sh(tmp, "checkout", "-q", "main"))
	write(tmp, "a.txt", "dirty edit\n")
	msg := checkout_branch("other", tmp)
	testing.expect(t, strings.contains(msg, "overwritten") || strings.contains(msg, "local changes"))
	delete(msg)

	test_commit_push_pull(t, tmp, bare)

	tags, _ := refs_load(.Tag, tmp)
	testing.expect_value(t, len(tags.refs), 1)
	testing.expect_value(t, tags.refs[0].name, "v1")
	testing.expect_value(t, tags.refs[0].subject, "release one")
	ref_list_free(&tags)
}

// commit / push / pull against a bare "remote" and a second clone.
@(private = "file")
test_commit_push_pull :: proc(t: ^testing.T, tmp, bare: string) {
	write :: proc(dir, name, text: string) { _ = os.write_entire_file_from_string(fmt.tprintf("%s/%s", dir, name), text) }
	subject_on :: proc(git_dir, ref: string) -> string {
		res := run({"--git-dir", git_dir, "log", "-1", "--format=%s%n%b", ref})
		defer run_result_free(&res)
		return strings.clone(strings.trim_space(res.stdout), context.temp_allocator)
	}
	testing.expect(t, sh(tmp, "checkout", "-q", "main"))
	testing.expect(t, sh(tmp, "checkout", "-q", "--", "a.txt")) // drop the dirty edit from the earlier check

	// Nothing staged: git refuses and we get its message.
	_, nerr := commit("empty", "", tmp)
	testing.expect(t, nerr != "")
	delete(nerr)

	write(tmp, "c.txt", "committed\n")
	testing.expect(t, sh(tmp, "add", "c.txt"))
	hash, cerr := commit("add c", "longer description\nsecond line", tmp)
	testing.expect_value(t, cerr, "")
	testing.expect(t, len(hash) >= 7)
	delete(hash)
	msg := subject_on(fmt.tprintf("%s/.git", tmp), "HEAD")
	testing.expect(t, strings.has_prefix(msg, "add c"))
	testing.expect(t, strings.contains(msg, "second line"))

	// Push: the branch tracks origin/main, so a plain push publishes the commit.
	text, perr := push_current(tmp)
	testing.expect_value(t, perr, "")
	testing.expect(t, strings.contains(text, "main"))
	delete(text)
	delete(perr)
	testing.expect(t, strings.has_prefix(subject_on(bare, "main"), "add c"))

	// A new branch without upstream is published and set to track.
	testing.expect(t, sh(tmp, "checkout", "-q", "-b", "fresh"))
	write(tmp, "d.txt", "d\n")
	testing.expect(t, sh(tmp, "add", "d.txt"))
	h2, _ := commit("on fresh", "", tmp)
	delete(h2)
	text, perr = push_current(tmp)
	testing.expect_value(t, perr, "")
	testing.expect(t, strings.contains(text, "tracking"))
	delete(text)
	testing.expect(t, has_upstream(tmp))
	testing.expect(t, sh(tmp, "checkout", "-q", "main"))

	// Pull: another clone pushes, we fast-forward.
	clone, _ := os.make_directory_temp("", "gitgud-clone-*", context.allocator)
	defer {
		os.remove_all(clone)
		delete(clone)
	}
	testing.expect(t, sh(clone, "clone", "-q", bare, "."))
	testing.expect(t, sh(clone, "config", "user.email", "o@example.com"))
	testing.expect(t, sh(clone, "config", "user.name", "Other"))
	testing.expect(t, sh(clone, "config", "commit.gpgsign", "false"))
	write(clone, "e.txt", "from clone\n")
	testing.expect(t, sh(clone, "add", "e.txt"))
	testing.expect(t, sh(clone, "commit", "-q", "-m", "from clone"))
	testing.expect(t, sh(clone, "push", "-q"))

	text, perr = pull_current(.FF_Only, tmp)
	testing.expect_value(t, perr, "")
	delete(text)
	testing.expect(t, strings.has_prefix(subject_on(fmt.tprintf("%s/.git", tmp), "HEAD"), "from clone"))
	text, _ = pull_current(.FF_Only, tmp)
	testing.expect_value(t, text, "Already up to date")
	delete(text)

	// Diverged history cannot fast-forward: the strategy is respected and the error surfaces.
	write(tmp, "f.txt", "local\n")
	testing.expect(t, sh(tmp, "add", "f.txt"))
	h3, _ := commit("local only", "", tmp)
	delete(h3)
	write(clone, "g.txt", "g\n")
	testing.expect(t, sh(clone, "add", "g.txt"))
	testing.expect(t, sh(clone, "commit", "-q", "-m", "remote only"))
	testing.expect(t, sh(clone, "push", "-q"))
	_, ferr := pull_current(.FF_Only, tmp)
	testing.expect(t, ferr != "")
	delete(ferr)
	text, perr = pull_current(.Merge, tmp)
	testing.expect_value(t, perr, "")
	delete(text)
}
