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
	sl := stash_parse(strings.clone("stash@{0}\x1f1700000000\x1fWIP on main: abc subj\x1faaa111\x00stash@{1}\x1f1600000000\x1fOn main: x\x1fbbb222\x00"))
	defer stash_list_free(&sl)
	testing.expect_value(t, len(sl.stashes), 2)
	testing.expect_value(t, sl.stashes[1].ref, "stash@{1}")
	testing.expect_value(t, sl.stashes[0].hash, "aaa111")
	testing.expect_value(t, sl.stashes[1].message, "On main: x")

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
	testing.expect_value(t, rl.refs[0].ahead, 1)
	testing.expect_value(t, rl.refs[0].behind, 0)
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
		text, derr := diff_load(diff_source_for(e), e.path, e.orig_path, "", tmp)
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

// publishing a branch that has no upstream must pick the remote unambiguously.
@(test)
test_push_remote_choice :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }

	root, rerr := os.make_directory_temp("", "gitgud-remotes-*", context.allocator)
	if rerr != nil { return }
	defer {
		os.remove_all(root)
		delete(root)
	}

	// A fresh repo with one commit on `main`, plus bare repos "alpha", "beta" and "origin".
	repo := fmt.tprintf("%s/work", root)
	testing.expect(t, os.make_directory(repo) == nil)
	testing.expect(t, sh(repo, "init", "-q", "-b", "main"))
	testing.expect(t, sh(repo, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(repo, "config", "user.name", "Test"))
	testing.expect(t, sh(repo, "config", "commit.gpgsign", "false"))
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/a.txt", repo), "one\n")
	testing.expect(t, sh(repo, "add", "a.txt"))
	testing.expect(t, sh(repo, "commit", "-qm", "init"))

	bare :: proc(root, name: string) -> string {
		dir := fmt.tprintf("%s/%s.git", root, name)
		_ = os.make_directory(dir)
		_ = sh(dir, "init", "-q", "--bare", "-b", "main")
		return dir
	}
	has_branch :: proc(git_dir: string) -> bool {
		res := run({"--git-dir", git_dir, "rev-parse", "--verify", "-q", "refs/heads/main"})
		defer run_result_free(&res)
		return res.ok
	}
	upstream_of_main :: proc(repo: string) -> string {
		res := run({"rev-parse", "--abbrev-ref", "main@{u}"}, repo)
		defer run_result_free(&res)
		return strings.clone(strings.trim_space(res.stdout), context.temp_allocator)
	}
	alpha, beta, origin := bare(root, "alpha"), bare(root, "beta"), bare(root, "origin")

	// No remote at all.
	text, err := push_current(repo)
	testing.expect_value(t, text, "")
	testing.expect(t, strings.contains(err, "No remote"), err)
	delete(err)

	// Several remotes and none called origin: refuse, say what to do, and push nothing anywhere.
	testing.expect(t, sh(repo, "remote", "add", "alpha", alpha))
	testing.expect(t, sh(repo, "remote", "add", "beta", beta))
	text, err = push_current(repo)
	testing.expect_value(t, text, "")
	testing.expect(t, strings.contains(err, "alpha") && strings.contains(err, "beta"), err) // names the choices
	testing.expect(t, strings.contains(err, "--set-upstream"), err) // and how to resolve it
	delete(err)
	testing.expect(t, !has_branch(alpha) && !has_branch(beta), "an ambiguous push must not publish anywhere")
	testing.expect_value(t, upstream_of_main(repo), "") // and no upstream was configured

	// Removing one leaves a sole remote, which is unambiguous even though it is not called origin.
	testing.expect(t, sh(repo, "remote", "remove", "beta"))
	text, err = push_current(repo)
	testing.expect_value(t, err, "")
	testing.expect(t, strings.contains(text, "alpha"), text)
	delete(text)
	testing.expect(t, has_branch(alpha))
	testing.expect_value(t, upstream_of_main(repo), "alpha/main")

	// With an origin among several remotes, origin is the one used.
	testing.expect(t, sh(repo, "checkout", "-q", "-b", "topic"))
	testing.expect(t, sh(repo, "remote", "add", "beta", beta))
	testing.expect(t, sh(repo, "remote", "add", "origin", origin))
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/b.txt", repo), "two\n")
	testing.expect(t, sh(repo, "add", "b.txt"))
	testing.expect(t, sh(repo, "commit", "-qm", "topic work"))
	text, err = push_current(repo)
	testing.expect_value(t, err, "")
	testing.expect(t, strings.contains(text, "origin"), text)
	delete(text)
	topic_on :: proc(git_dir: string) -> bool {
		res := run({"--git-dir", git_dir, "rev-parse", "--verify", "-q", "refs/heads/topic"})
		defer run_result_free(&res)
		return res.ok
	}
	testing.expect(t, topic_on(origin))
	testing.expect(t, !topic_on(beta), "must not publish to a remote that is not origin")
	free_all(context.temp_allocator)
}

// File names with glob characters are literal paths, not patterns.
@(test)
test_literal_pathspecs :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-glob-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	testing.expect(t, sh(dir, "init", "-q", "-b", "main"))
	testing.expect(t, sh(dir, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(dir, "config", "user.name", "Test"))
	testing.expect(t, sh(dir, "config", "commit.gpgsign", "false"))
	for name in ([]string{"a*.txt", "abc.txt", "[x].txt", "x.txt", "q?.txt", "qz.txt"}) {
		_ = os.write_entire_file_from_string(fmt.tprintf("%s/%s", dir, name), "content\n")
	}

	staged_names :: proc(dir: string) -> []string {
		st, err := status_load(dir)
		defer status_free(&st)
		names := make([dynamic]string, context.temp_allocator)
		if err != "" { return names[:] }
		for e in st.entries { if entry_is_staged(e) { append(&names, strings.clone(e.path, context.temp_allocator)) } }
		slice.sort(names[:])
		return names[:]
	}

	// Staging "a*.txt" stages that one file, not everything it would match as a pattern.
	testing.expect_value(t, stage_path("a*.txt", false, dir), "")
	testing.expect(t, slice.equal(staged_names(dir), []string{"a*.txt"}), "staging 'a*.txt' staged other files")
	testing.expect_value(t, stage_path("[x].txt", false, dir), "")
	testing.expect_value(t, stage_path("q?.txt", false, dir), "")
	testing.expect(t, slice.equal(staged_names(dir), []string{"[x].txt", "a*.txt", "q?.txt"}), "only the three literal names may be staged")

	// Unstaging is literal too: stage abc.txt, then unstage "a*.txt" and abc.txt must stay staged.
	testing.expect_value(t, stage_path("abc.txt", false, dir), "")
	testing.expect_value(t, stage_path("a*.txt", true, dir), "")
	testing.expect(t, slice.contains(staged_names(dir), "abc.txt"), "unstaging 'a*.txt' also unstaged abc.txt")
	testing.expect(t, !slice.contains(staged_names(dir), "a*.txt"))
	free_all(context.temp_allocator)
}

// Unstaging a staged rename needs both the new and the old path.
@(test)
test_rename_stage_unstage :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-rename-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	testing.expect(t, sh(dir, "init", "-q", "-b", "main"))
	testing.expect(t, sh(dir, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(dir, "config", "user.name", "Test"))
	testing.expect(t, sh(dir, "config", "commit.gpgsign", "false"))
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/old.txt", dir), "some reasonably long content\nso that git detects the rename\n")
	testing.expect(t, sh(dir, "add", "old.txt"))
	testing.expect(t, sh(dir, "commit", "-qm", "init"))
	testing.expect(t, sh(dir, "mv", "old.txt", "new.txt"))

	short :: proc(dir: string) -> string {
		res := run({"status", "--short"}, dir)
		defer run_result_free(&res)
		return strings.clone(strings.trim_space(res.stdout), context.temp_allocator)
	}
	st, serr := status_load(dir)
	testing.expect_value(t, serr, "")
	testing.expect_value(t, len(st.entries), 1)
	if len(st.entries) == 1 {
		e := st.entries[0]
		testing.expect_value(t, e.kind, Entry_Kind.Renamed)
		testing.expect_value(t, e.path, "new.txt")
		testing.expect_value(t, e.orig_path, "old.txt")
	}
	status_free(&st)
	testing.expect_value(t, short(dir), "R  old.txt -> new.txt")

	// Unstaging only the new path leaves a half-staged mess: the old path's deletion stays staged.
	testing.expect_value(t, stage_paths({"new.txt"}, true, dir), "")
	testing.expect_value(t, short(dir), "D  old.txt\n?? new.txt")
	testing.expect(t, sh(dir, "reset", "-q", "--hard"))
	_ = os.remove(fmt.tprintf("%s/new.txt", dir)) // reset leaves the untracked copy behind
	testing.expect(t, sh(dir, "mv", "old.txt", "new.txt"))

	// With both paths the rename is undone completely...
	testing.expect_value(t, stage_paths({"new.txt", "old.txt"}, true, dir), "")
	testing.expect_value(t, short(dir), "D old.txt\n?? new.txt")
	// ... and both can be staged again as a rename.
	testing.expect_value(t, stage_paths({"new.txt", "old.txt"}, false, dir), "")
	testing.expect_value(t, short(dir), "R  old.txt -> new.txt")
	free_all(context.temp_allocator)
}

@(test)
test_track_parse :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	for c in ([]struct {
			text:           string,
			ahead, behind: int,
			gone:           bool,
		}{
			{"", 0, 0, false},
			{"[ahead 1]", 1, 0, false},
			{"[behind 2]", 0, 2, false},
			{"[ahead 3, behind 12]", 3, 12, false},
			{"[gone]", 0, 0, true},
		}) {
		a, b, g := track_parse(c.text)
		testing.expectf(t, a == c.ahead && b == c.behind && g == c.gone, "%q -> %d %d %v", c.text, a, b, g)
	}
}

@(test)
test_discard_plan :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	raw := strings.concatenate({
		"1 .M N... 100644 100644 100644 a b src/mod.odin\x00",
		"1 M. N... 100644 100644 100644 a b src/staged.odin\x00",
		"1 .D N... 100644 100644 000000 a b src/gone.odin\x00",
		"1 A. N... 000000 100644 100644 a b src/new.odin\x00",
		"1 AM N... 000000 100644 100644 a b src/new_edited.odin\x00",
		"2 R. N... 100644 100644 100644 a b R100 src/renamed.odin\x00src/was.odin\x00",
		"2 C. N... 100644 100644 100644 a b C100 src/copy.odin\x00src/source.odin\x00",
		"u UU N... 100644 100644 100644 100644 a b c src/conflict.odin\x00",
		"? notes.txt\x00",
	}, context.temp_allocator)
	st := status_parse(strings.clone(raw))
	defer status_free(&st)
	testing.expect_value(t, len(st.entries), 9)

	plan := discard_plan(st.entries)
	defer discard_plan_free(&plan)
	testing.expect(t, slice.equal(plan.restore, []string{"src/mod.odin", "src/staged.odin", "src/gone.odin", "src/was.odin"}), fmt.tprintf("%v", plan.restore))
	testing.expect(t, slice.equal(plan.remove, []string{"src/new.odin", "src/new_edited.odin", "src/renamed.odin", "src/copy.odin"}), fmt.tprintf("%v", plan.remove))
	testing.expect(t, slice.equal(plan.clean, []string{"notes.txt"}))
	testing.expect_value(t, plan.skipped, 1)
	testing.expect_value(t, discard_plan_len(plan), 9) // paths: the rename is two (new name removed, old restored); the conflict is not included
	// A copy leaves its source alone: the source must not be restored.
	testing.expect(t, !slice.contains(plan.restore, "src/source.odin"))
}

@(private = "file")
discard_repo :: proc(dir: string) -> bool {
	write :: proc(dir, name, text: string) {
		full := fmt.tprintf("%s/%s", dir, name)
		if i := strings.last_index_byte(name, '/'); i >= 0 { _ = os.make_directory_all(fmt.tprintf("%s/%s", dir, name[:i])) }
		_ = os.write_entire_file_from_string(full, text)
	}
	ok := sh(dir, "init", "-q", "-b", "main") && sh(dir, "config", "user.email", "t@example.com") &&
		sh(dir, "config", "user.name", "Test") && sh(dir, "config", "commit.gpgsign", "false")
	for name in ([]string{"a.txt", "dir/b.txt", "dir/c.txt", "d.txt", "g*.txt", "gx.txt"}) { write(dir, name, "original\n") }
	write(dir, "old.txt", "a rename needs enough content\nfor git to detect it as one\n")
	ok = ok && sh(dir, "add", ".") && sh(dir, "commit", "-qm", "init")

	write(dir, "a.txt", "changed\n") // modified, unstaged
	write(dir, "dir/b.txt", "staged edit\n") // modified, staged ...
	ok = ok && sh(dir, "add", "dir/b.txt")
	write(dir, "dir/b.txt", "and edited again\n") // ... and modified again
	_ = os.remove(fmt.tprintf("%s/dir/c.txt", dir)) // deleted, unstaged
	ok = ok && sh(dir, "rm", "-q", "d.txt") // deleted, staged
	ok = ok && sh(dir, "mv", "old.txt", "renamed.txt") // staged rename
	write(dir, "dir/new.txt", "brand new\n") // added
	ok = ok && sh(dir, "add", "dir/new.txt")
	write(dir, "dir/untracked.txt", "untracked\n")
	write(dir, "fresh/deep/x.txt", "untracked dir\n")
	write(dir, "g*.txt", "glob edit\n") // a file whose name is a pattern ...
	write(dir, "gx.txt", "neighbour edit\n") // ... and a neighbour it would match
	return ok
}

@(private = "file")
read_file :: proc(dir, name: string) -> string {
	data, err := os.read_entire_file(fmt.tprintf("%s/%s", dir, name), context.temp_allocator)
	return string(data) if err == nil else "<missing>"
}

@(private = "file")
entries_where :: proc(dir: string, keep: proc(e: Entry) -> bool) -> (out: []Entry, st: Status) {
	s, _ := status_load(dir)
	list := make([dynamic]Entry, context.temp_allocator)
	for e in s.entries { if keep(e) { append(&list, e) } }
	return list[:], s
}

@(test)
test_discard_everything :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-discard-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	testing.expect(t, discard_repo(dir))

	all, st := entries_where(dir, proc(e: Entry) -> bool { return true })
	defer status_free(&st)
	testing.expect_value(t, len(all), 10)
	plan := discard_plan(all)
	defer discard_plan_free(&plan)
	testing.expect_value(t, discard_apply(plan, dir), "")

	// The repository is exactly as committed again: nothing left to report ...
	after, err := status_load(dir)
	defer status_free(&after)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(after.entries), 0)
	// ... every file has its committed content, deleted ones are back, new ones are gone.
	testing.expect_value(t, read_file(dir, "a.txt"), "original\n")
	testing.expect_value(t, read_file(dir, "dir/b.txt"), "original\n") // staged and unstaged edits both gone
	testing.expect_value(t, read_file(dir, "dir/c.txt"), "original\n")
	testing.expect_value(t, read_file(dir, "d.txt"), "original\n")
	testing.expect_value(t, read_file(dir, "g*.txt"), "original\n")
	testing.expect_value(t, read_file(dir, "gx.txt"), "original\n")
	testing.expect(t, strings.has_prefix(read_file(dir, "old.txt"), "a rename needs"), "the rename is undone")
	testing.expect_value(t, read_file(dir, "renamed.txt"), "<missing>")
	testing.expect_value(t, read_file(dir, "dir/new.txt"), "<missing>")
	testing.expect_value(t, read_file(dir, "dir/untracked.txt"), "<missing>")
	testing.expect_value(t, read_file(dir, "fresh/deep/x.txt"), "<missing>")
	testing.expect(t, !os.exists(fmt.tprintf("%s/fresh", dir)), "an untracked directory is removed with its files")
	free_all(context.temp_allocator)
}

@(test)
test_discard_only_what_was_selected :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-discard-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	testing.expect(t, discard_repo(dir))

	// A folder: everything under dir/ goes, the rest is untouched.
	in_dir, st := entries_where(dir, proc(e: Entry) -> bool { return strings.has_prefix(e.path, "dir/") })
	plan := discard_plan(in_dir)
	testing.expect_value(t, discard_plan_len(plan), 4) // b.txt, c.txt, new.txt, untracked.txt
	testing.expect_value(t, discard_apply(plan, dir), "")
	discard_plan_free(&plan)
	status_free(&st)
	testing.expect_value(t, read_file(dir, "dir/b.txt"), "original\n")
	testing.expect_value(t, read_file(dir, "dir/c.txt"), "original\n")
	testing.expect_value(t, read_file(dir, "dir/new.txt"), "<missing>")
	testing.expect_value(t, read_file(dir, "dir/untracked.txt"), "<missing>")
	testing.expect_value(t, read_file(dir, "a.txt"), "changed\n") // outside the folder: kept
	testing.expect_value(t, read_file(dir, "fresh/deep/x.txt"), "untracked dir\n")
	testing.expect_value(t, read_file(dir, "renamed.txt") == "<missing>", false)

	// One file with glob characters in its name: its look-alike neighbour must survive.
	one, st2 := entries_where(dir, proc(e: Entry) -> bool { return e.path == "g*.txt" })
	plan2 := discard_plan(one)
	testing.expect_value(t, discard_plan_len(plan2), 1)
	testing.expect_value(t, discard_apply(plan2, dir), "")
	discard_plan_free(&plan2)
	status_free(&st2)
	testing.expect_value(t, read_file(dir, "g*.txt"), "original\n")
	testing.expect_value(t, read_file(dir, "gx.txt"), "neighbour edit\n")

	// An untracked file only: deleted, tracked edits next to it stay.
	loose, st3 := entries_where(dir, proc(e: Entry) -> bool { return e.path == "fresh/deep/x.txt" })
	plan3 := discard_plan(loose)
	testing.expect_value(t, discard_apply(plan3, dir), "")
	discard_plan_free(&plan3)
	status_free(&st3)
	testing.expect(t, !os.exists(fmt.tprintf("%s/fresh/deep/x.txt", dir)))
	testing.expect_value(t, read_file(dir, "a.txt"), "changed\n")
	free_all(context.temp_allocator)
}

@(test)
test_discard_before_the_first_commit :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-discard-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	testing.expect(t, sh(dir, "init", "-q", "-b", "main"))
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/staged.txt", dir), "x\n")
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/loose.txt", dir), "y\n")
	testing.expect(t, sh(dir, "add", "staged.txt"))

	all, st := entries_where(dir, proc(e: Entry) -> bool { return true })
	defer status_free(&st)
	plan := discard_plan(all)
	defer discard_plan_free(&plan)
	testing.expect_value(t, len(plan.restore), 0) // there is no HEAD to restore from
	testing.expect_value(t, discard_apply(plan, dir), "")
	after, _ := status_load(dir)
	defer status_free(&after)
	testing.expect_value(t, len(after.entries), 0)
	testing.expect(t, !os.exists(fmt.tprintf("%s/staged.txt", dir)) && !os.exists(fmt.tprintf("%s/loose.txt", dir)))
	free_all(context.temp_allocator)
}

@(test)
test_init_repo :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-init-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	root, err := repo_root(dir)
	testing.expect(t, err != "" && root == "" || strings.contains(err, "not a git repository") || root != dir, "a plain folder is not a repository (unless the temp dir sits inside one)")
	delete(err)
	delete(root)

	testing.expect_value(t, init_repo(dir), "")
	root, err = repo_root(dir)
	defer delete(root)
	testing.expect_value(t, err, "")
	testing.expect(t, os.exists(fmt.tprintf("%s/.git", dir)))
	// A folder that does not exist reports git's error instead of panicking.
	bad := init_repo(fmt.tprintf("%s/missing/deeper", dir))
	testing.expect(t, bad != "")
	delete(bad)
	free_all(context.temp_allocator)
}

@(test)
test_log_paging :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-log-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	testing.expect(t, sh(dir, "init", "-q", "-b", "main"))
	testing.expect(t, sh(dir, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(dir, "config", "user.name", "Test"))
	testing.expect(t, sh(dir, "config", "commit.gpgsign", "false"))
	for i in 1 ..= 7 {
		_ = os.write_entire_file_from_string(fmt.tprintf("%s/f", dir), fmt.tprintf("%d\n", i))
		testing.expect(t, sh(dir, "add", "f"))
		testing.expect(t, sh(dir, "commit", "-qm", fmt.tprintf("commit %d", i)))
	}
	// Asking for more than exists returns everything, which is how "no more history" is recognised.
	for c in ([]struct{ limit, want: int }{{3, 3}, {7, 7}, {10, 7}}) {
		l, err := log_load(c.limit, "", dir)
		testing.expect_value(t, err, "")
		testing.expectf(t, len(l.commits) == c.want, "limit %d returned %d commits, want %d", c.limit, len(l.commits), c.want)
		if len(l.commits) > 0 { testing.expect_value(t, l.commits[0].subject, "commit 7") } // newest first, whatever the limit
		commit_list_free(&l)
	}
	free_all(context.temp_allocator)
}

@(test)
test_repo_paths :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	root_dir, derr := os.make_directory_temp("", "gitgud-paths-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(root_dir)
		delete(root_dir)
	}
	main_dir := fmt.tprintf("%s/main", root_dir)
	_ = os.make_directory(main_dir)
	testing.expect(t, sh(main_dir, "init", "-q", "-b", "main"))
	testing.expect(t, sh(main_dir, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(main_dir, "config", "user.name", "Test"))
	testing.expect(t, sh(main_dir, "config", "commit.gpgsign", "false"))
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/f", main_dir), "x\n")
	testing.expect(t, sh(main_dir, "add", "f"))
	testing.expect(t, sh(main_dir, "commit", "-qm", "one"))
	_ = os.make_directory(fmt.tprintf("%s/sub", main_dir))

	// From a subdirectory: the top level and the .git directory of the repository.
	root, gdir, err := repo_paths(fmt.tprintf("%s/sub", main_dir))
	testing.expect_value(t, err, "")
	testing.expect(t, strings.has_suffix(root, "/main"), root)
	testing.expect(t, strings.has_suffix(gdir, "/main/.git"), gdir)
	delete(root)
	delete(gdir)

	// A linked worktree keeps its own git directory, not <root>/.git.
	wt := fmt.tprintf("%s/linked", root_dir)
	testing.expect(t, sh(main_dir, "worktree", "add", "-q", "-b", "side", wt))
	root, gdir, err = repo_paths(wt)
	testing.expect_value(t, err, "")
	testing.expect(t, strings.has_suffix(root, "/linked"), root)
	testing.expect(t, strings.contains(gdir, ".git/worktrees/linked"), gdir)
	delete(root)
	delete(gdir)

	// Outside any repository: git's error, no paths.
	plain := fmt.tprintf("%s/plain", root_dir)
	_ = os.make_directory(plain)
	root, gdir, err = repo_paths(plain)
	testing.expect(t, err != "" || root != plain, "a plain folder has no repository of its own")
	delete(root)
	delete(gdir)
	delete(err)
	free_all(context.temp_allocator)
}

@(test)
test_diff_source_for :: proc(t: ^testing.T) {
	for c in ([]struct {
			e:    Entry,
			want: Diff_Source,
		}{
			{{kind = .Untracked, x = '?', y = '?'}, .Untracked},
			{{kind = .Ordinary, x = ' ', y = 'M'}, .Unstaged},
			{{kind = .Ordinary, x = 'M', y = ' '}, .Staged},
			{{kind = .Ordinary, x = 'A', y = ' '}, .Staged},
			{{kind = .Ordinary, x = 'M', y = 'M'}, .Both},
			{{kind = .Ordinary, x = 'A', y = 'M'}, .Both},
			{{kind = .Ordinary, x = ' ', y = 'D'}, .Unstaged},
			{{kind = .Renamed, x = 'R', y = ' '}, .Staged},
			{{kind = .Renamed, x = 'R', y = 'M'}, .Both},
			{{kind = .Unmerged, x = 'U', y = 'U'}, .Unstaged},
		}) {
		testing.expectf(t, diff_source_for(c.e) == c.want, "%c%c %v -> %v, want %v", c.e.x, c.e.y, c.e.kind, diff_source_for(c.e), c.want)
	}
}

@(test)
test_staged_and_unstaged_diffs :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-diff-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	write :: proc(dir, name, text: string) { _ = os.write_entire_file_from_string(fmt.tprintf("%s/%s", dir, name), text) }
	testing.expect(t, sh(dir, "init", "-q", "-b", "main"))
	testing.expect(t, sh(dir, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(dir, "config", "user.name", "Test"))
	testing.expect(t, sh(dir, "config", "commit.gpgsign", "false"))

	// Before the first commit: a staged file diffs against nothing (there is no HEAD).
	write(dir, "first.txt", "hello\n")
	testing.expect(t, sh(dir, "add", "first.txt"))
	text, err := diff_load(.Staged, "first.txt", "", "", dir)
	testing.expect_value(t, err, "")
	testing.expect(t, strings.contains(text, "+hello"), text)
	delete(text)

	write(dir, "f.txt", "l1\n")
	write(dir, "old.txt", "a rename needs enough content\nfor git to detect it as one\n")
	testing.expect(t, sh(dir, "add", "."))
	testing.expect(t, sh(dir, "commit", "-qm", "init"))

	// One file with a staged edit and a different unstaged edit on top.
	write(dir, "f.txt", "l1\nSTAGED\n")
	testing.expect(t, sh(dir, "add", "f.txt"))
	write(dir, "f.txt", "l1\nSTAGED\nUNSTAGED\n")

	both, berr := diff_load(.Both, "f.txt", "", "", dir)
	testing.expect_value(t, berr, "")
	si, ui := strings.index(both, STAGED_HEADING), strings.index(both, UNSTAGED_HEADING)
	testing.expect(t, si == 0 && ui > si, "the staged part comes first under its heading")
	staged_part, unstaged_part := both[si:ui], both[ui:]
	testing.expect(t, strings.contains(staged_part, "+STAGED") && !strings.contains(staged_part, "UNSTAGED"), staged_part)
	testing.expect(t, strings.contains(unstaged_part, "+UNSTAGED") && !strings.contains(unstaged_part, "+STAGED"), unstaged_part)
	delete(both)

	staged_only, _ := diff_load(.Staged, "f.txt", "", "", dir)
	testing.expect(t, strings.contains(staged_only, "+STAGED") && !strings.contains(staged_only, "UNSTAGED") && !strings.contains(staged_only, DIFF_HEADING))
	delete(staged_only)
	unstaged_only, _ := diff_load(.Unstaged, "f.txt", "", "", dir)
	testing.expect(t, strings.contains(unstaged_only, "+UNSTAGED") && !strings.contains(unstaged_only, "+STAGED"))
	delete(unstaged_only)

	// A staged rename shows as a rename (it needs both paths), not as a delete plus an add.
	testing.expect(t, sh(dir, "mv", "old.txt", "new.txt"))
	renamed, rerr := diff_load(.Staged, "new.txt", "old.txt", "", dir)
	testing.expect_value(t, rerr, "")
	testing.expect(t, strings.contains(renamed, "rename from old.txt") && strings.contains(renamed, "rename to new.txt"), renamed)
	delete(renamed)
	free_all(context.temp_allocator)
}

@(test)
test_stash_operations :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-stash-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	write :: proc(dir, name, text: string) { _ = os.write_entire_file_from_string(fmt.tprintf("%s/%s", dir, name), text) }
	content :: proc(dir, name: string) -> string {
		data, _ := os.read_entire_file(fmt.tprintf("%s/%s", dir, name), context.temp_allocator)
		return string(data)
	}
	stash_hashes :: proc(dir: string) -> []string {
		l, _ := stash_load(dir)
		out := make([dynamic]string, context.temp_allocator)
		for s in l.stashes { append(&out, strings.clone(s.hash, context.temp_allocator)) }
		stash_list_free(&l)
		return out[:]
	}
	testing.expect(t, sh(dir, "init", "-q", "-b", "main"))
	testing.expect(t, sh(dir, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(dir, "config", "user.name", "Test"))
	testing.expect(t, sh(dir, "config", "commit.gpgsign", "false"))
	write(dir, "a.txt", "base\n")
	write(dir, "b.txt", "base\n")
	testing.expect(t, sh(dir, "add", "."))
	testing.expect(t, sh(dir, "commit", "-qm", "init"))

	// Two stashes: "one" (a.txt) is older, "two" (b.txt) is on top.
	write(dir, "a.txt", "one\n")
	testing.expect(t, sh(dir, "stash", "push", "-q", "-m", "one"))
	write(dir, "b.txt", "two\n")
	testing.expect(t, sh(dir, "stash", "push", "-q", "-m", "two"))
	hashes := stash_hashes(dir)
	testing.expect_value(t, len(hashes), 2)
	two, one := hashes[0], hashes[1]

	// The position is looked up from the hash right before acting.
	ref, rerr := stash_resolve(one, dir)
	testing.expect_value(t, rerr, "")
	testing.expect_value(t, ref, "stash@{1}")
	delete(ref)

	// Apply: the changes come back and the stash stays.
	testing.expect_value(t, stash_run(.Apply, one, dir), "")
	testing.expect_value(t, content(dir, "a.txt"), "one\n")
	testing.expect_value(t, len(stash_hashes(dir)), 2)
	testing.expect(t, sh(dir, "checkout", "-q", "--", "a.txt"))

	// Another terminal drops "two" meanwhile: "one" moves to position 0, and acting on it still hits the right stash.
	testing.expect(t, sh(dir, "stash", "drop", "-q", "stash@{0}"))
	ref, rerr = stash_resolve(one, dir)
	testing.expect_value(t, ref, "stash@{0}")
	delete(ref)
	// ... while a stash that is gone is refused, never replaced by whatever now sits at its old position.
	err := stash_run(.Drop, two, dir)
	testing.expect(t, strings.contains(err, "no longer exists"), err)
	delete(err)
	testing.expect_value(t, len(stash_hashes(dir)), 1)

	// Pop: applied, then removed.
	testing.expect_value(t, stash_run(.Pop, one, dir), "")
	testing.expect_value(t, content(dir, "a.txt"), "one\n")
	testing.expect_value(t, len(stash_hashes(dir)), 0)
	testing.expect(t, sh(dir, "checkout", "-q", "--", "a.txt"))

	// Drop deletes without touching the working tree.
	write(dir, "b.txt", "three\n")
	testing.expect(t, sh(dir, "stash", "push", "-q", "-m", "three"))
	three := stash_hashes(dir)[0]
	testing.expect_value(t, stash_run(.Drop, three, dir), "")
	testing.expect_value(t, len(stash_hashes(dir)), 0)
	testing.expect_value(t, content(dir, "b.txt"), "base\n")

	// A pop that conflicts reports it and keeps the stash.
	write(dir, "a.txt", "stashed edit\n")
	testing.expect(t, sh(dir, "stash", "push", "-q", "-m", "conflicting"))
	write(dir, "a.txt", "different edit\n")
	testing.expect(t, sh(dir, "commit", "-qam", "other change"))
	conflicting := stash_hashes(dir)[0]
	err = stash_run(.Pop, conflicting, dir)
	testing.expect(t, err != "", "a conflicting pop is an error")
	delete(err)
	testing.expect_value(t, len(stash_hashes(dir)), 1) // kept
	free_all(context.temp_allocator)
}

@(test)
test_remote_branch_split :: proc(t: ^testing.T) {
	r, b := remote_branch_split("origin/feature/x")
	testing.expect_value(t, r, "origin")
	testing.expect_value(t, b, "feature/x")
	r, b = remote_branch_split("upstream/main")
	testing.expect_value(t, r, "upstream")
	testing.expect_value(t, b, "main")
	r, b = remote_branch_split("nolslash")
	testing.expect_value(t, r, "")
	testing.expect_value(t, b, "nolslash")
}

@(test)
test_branch_create_and_delete :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	root, derr := os.make_directory_temp("", "gitgud-branch-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(root)
		delete(root)
	}
	work := fmt.tprintf("%s/work", root)
	remote := fmt.tprintf("%s/remote.git", root)
	_ = os.make_directory(work)
	_ = os.make_directory(remote)
	testing.expect(t, sh(remote, "init", "-q", "--bare", "-b", "main"))
	testing.expect(t, sh(work, "init", "-q", "-b", "main"))
	testing.expect(t, sh(work, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(work, "config", "user.name", "Test"))
	testing.expect(t, sh(work, "config", "commit.gpgsign", "false"))
	write :: proc(dir, text: string) { _ = os.write_entire_file_from_string(fmt.tprintf("%s/f", dir), text) }
	write(work, "1\n")
	testing.expect(t, sh(work, "add", "f"))
	testing.expect(t, sh(work, "commit", "-qm", "one"))
	testing.expect(t, sh(work, "remote", "add", "origin", remote))
	testing.expect(t, sh(work, "push", "-q", "-u", "origin", "main"))
	current :: proc(dir: string) -> string {
		res := run({"branch", "--show-current"}, dir)
		defer run_result_free(&res)
		return strings.clone(strings.trim_space(res.stdout), context.temp_allocator)
	}
	exists :: proc(dir, ref: string) -> bool {
		res := run({"rev-parse", "--verify", "-q", ref}, dir)
		defer run_result_free(&res)
		return res.ok
	}

	// Create from HEAD: made and switched to.
	testing.expect_value(t, branch_create("topic", "", work), "")
	testing.expect_value(t, current(work), "topic")
	// A bad name or an existing branch is refused with git's message, and nothing changes.
	err := branch_create("bad name", "", work)
	testing.expect(t, err != "")
	delete(err)
	err = branch_create("topic", "", work)
	testing.expect(t, strings.contains(err, "already exists"), err)
	delete(err)
	testing.expect_value(t, current(work), "topic")
	// Create from a remote-tracking branch: it tracks it.
	testing.expect(t, sh(work, "checkout", "-q", "main"))
	testing.expect_value(t, branch_create("from-remote", "origin/main", work), "")
	up := run({"rev-parse", "--abbrev-ref", "from-remote@{u}"}, work)
	testing.expect_value(t, strings.trim_space(up.stdout), "origin/main")
	run_result_free(&up)
	testing.expect(t, sh(work, "checkout", "-q", "main"))

	// A merged branch is deleted; the checked-out one is refused by git.
	testing.expect_value(t, branch_delete("from-remote", false, work), "")
	testing.expect(t, !exists(work, "refs/heads/from-remote"))
	err = branch_delete("main", false, work)
	testing.expect(t, err != "", "cannot delete the checked-out branch")
	delete(err)

	// An unmerged branch is refused until forced, and the error is recognisable.
	testing.expect(t, sh(work, "checkout", "-q", "-b", "unmerged"))
	write(work, "2\n")
	testing.expect(t, sh(work, "commit", "-qam", "only here"))
	testing.expect(t, sh(work, "checkout", "-q", "main"))
	err = branch_delete("unmerged", false, work)
	testing.expect(t, is_not_merged(err), err)
	delete(err)
	testing.expect(t, exists(work, "refs/heads/unmerged"), "the refused delete left it alone")
	testing.expect_value(t, branch_delete("unmerged", true, work), "")
	testing.expect(t, !exists(work, "refs/heads/unmerged"))

	// Tags.
	testing.expect(t, sh(work, "tag", "v1"))
	testing.expect_value(t, tag_delete("v1", work), "")
	testing.expect(t, !exists(work, "refs/tags/v1"))
	err = tag_delete("v1", work)
	testing.expect(t, err != "", "deleting a missing tag is an error")
	delete(err)

	// A branch on the remote.
	testing.expect(t, sh(work, "push", "-q", "origin", "main:refs/heads/gone-soon"))
	testing.expect(t, exists(remote, "refs/heads/gone-soon"))
	testing.expect_value(t, remote_branch_delete("origin", "gone-soon", work), "")
	testing.expect(t, !exists(remote, "refs/heads/gone-soon"))
	free_all(context.temp_allocator)
}

@(test)
test_fetch_all :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	root, derr := os.make_directory_temp("", "gitgud-fetch-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(root)
		delete(root)
	}
	remote, a, b := fmt.tprintf("%s/remote.git", root), fmt.tprintf("%s/a", root), fmt.tprintf("%s/b", root)
	for d in ([]string{remote, a}) { _ = os.make_directory(d) }
	testing.expect(t, sh(remote, "init", "-q", "--bare", "-b", "main"))
	testing.expect(t, sh(a, "init", "-q", "-b", "main"))
	for dir in ([]string{a}) {
		testing.expect(t, sh(dir, "config", "user.email", "t@example.com"))
		testing.expect(t, sh(dir, "config", "user.name", "Test"))
		testing.expect(t, sh(dir, "config", "commit.gpgsign", "false"))
	}
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/f", a), "1\n")
	testing.expect(t, sh(a, "add", "f"))
	testing.expect(t, sh(a, "commit", "-qm", "one"))
	testing.expect(t, sh(a, "remote", "add", "origin", remote))
	testing.expect(t, sh(a, "push", "-q", "-u", "origin", "main"))
	testing.expect(t, sh(a, "push", "-q", "origin", "main:refs/heads/doomed"))
	testing.expect(t, sh(root, "clone", "-q", remote, b))
	testing.expect(t, sh(b, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(b, "config", "user.name", "Test"))
	testing.expect(t, sh(b, "config", "commit.gpgsign", "false"))
	remote_refs :: proc(dir: string) -> string {
		res := run({"for-each-ref", "--format=%(refname:short)", "refs/remotes"}, dir)
		defer run_result_free(&res)
		return strings.clone(strings.join(strings.fields(res.stdout, context.temp_allocator), " ", context.temp_allocator), context.temp_allocator)
	}
	testing.expect(t, strings.contains(remote_refs(b), "origin/doomed"))

	// Someone pushes a new commit and a new branch, and deletes a branch.
	_ = os.write_entire_file_from_string(fmt.tprintf("%s/f", a), "2\n")
	testing.expect(t, sh(a, "commit", "-qam", "two"))
	testing.expect(t, sh(a, "push", "-q", "origin", "main"))
	testing.expect(t, sh(a, "push", "-q", "origin", "main:refs/heads/fresh"))
	testing.expect(t, sh(a, "push", "-q", "origin", "--delete", "doomed"))

	local_head := run({"rev-parse", "HEAD"}, b)
	before := strings.clone(local_head.stdout, context.temp_allocator)
	run_result_free(&local_head)
	testing.expect_value(t, fetch_all(b), "")
	refs := remote_refs(b)
	testing.expect(t, strings.contains(refs, "origin/fresh"), refs) // new branch arrived
	testing.expect(t, !strings.contains(refs, "origin/doomed"), refs) // deleted branch was pruned
	// ... and nothing local moved.
	after := run({"rev-parse", "HEAD"}, b)
	testing.expect_value(t, after.stdout, before)
	run_result_free(&after)
	res := run({"rev-parse", "origin/main"}, b)
	testing.expect(t, strings.trim_space(res.stdout) != strings.trim_space(before), "origin/main moved ahead")
	run_result_free(&res)

	// An unreachable remote is an error with git's words, not a hang.
	testing.expect(t, sh(b, "remote", "add", "broken", fmt.tprintf("%s/does-not-exist.git", root)))
	err := fetch_all(b)
	testing.expect(t, err != "", "a broken remote fails the fetch")
	delete(err)
	free_all(context.temp_allocator)
}

@(test)
test_message_split :: proc(t: ^testing.T) {
	for c in ([]struct{ message, subject, body: string }{
		{"just a subject", "just a subject", ""},
		{"subject\n\nbody line one\nbody line two", "subject", "body line one\nbody line two"},
		{"  padded  \n\n  body  \n", "padded", "body"},
		{"", "", ""},
	}) {
		s, b := message_split(c.message)
		testing.expectf(t, s == c.subject && b == c.body, "%q -> %q / %q", c.message, s, b)
	}
}

@(test)
test_amend :: proc(t: ^testing.T) {
	probe := run({"--version"})
	defer run_result_free(&probe)
	if !probe.ok { return }
	dir, derr := os.make_directory_temp("", "gitgud-amend-*", context.allocator)
	if derr != nil { return }
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	write :: proc(dir, name, text: string) { _ = os.write_entire_file_from_string(fmt.tprintf("%s/%s", dir, name), text) }
	log_of :: proc(dir: string) -> []string {
		res := run({"log", "--format=%s"}, dir)
		defer run_result_free(&res)
		return strings.split_lines(strings.trim_space(res.stdout), context.temp_allocator)
	}
	testing.expect(t, sh(dir, "init", "-q", "-b", "main"))
	testing.expect(t, sh(dir, "config", "user.email", "t@example.com"))
	testing.expect(t, sh(dir, "config", "user.name", "Test"))
	testing.expect(t, sh(dir, "config", "commit.gpgsign", "false"))

	// No commits yet: nothing to amend, said plainly.
	_, err := last_message(dir)
	testing.expect_value(t, err, "There is no commit to amend yet")
	delete(err)

	write(dir, "a.txt", "1\n")
	testing.expect(t, sh(dir, "add", "a.txt"))
	h, cerr := commit("first", "", dir)
	testing.expect_value(t, cerr, "")
	delete(h)
	write(dir, "b.txt", "2\n")
	testing.expect(t, sh(dir, "add", "b.txt"))
	h, cerr = commit("second", "with a body\nof two lines", dir)
	testing.expect_value(t, cerr, "")
	delete(h)

	msg, lerr := last_message(dir)
	testing.expect_value(t, lerr, "")
	subject, body := message_split(msg)
	testing.expect_value(t, subject, "second")
	testing.expect_value(t, body, "with a body\nof two lines")
	delete(msg)

	// Reword only (nothing staged): same number of commits, new message, same files.
	h, cerr = commit("second, reworded", "new body", dir, amend = true)
	testing.expect_value(t, cerr, "")
	delete(h)
	lines := log_of(dir)
	testing.expect_value(t, len(lines), 2)
	testing.expect_value(t, lines[0], "second, reworded")
	testing.expect_value(t, lines[1], "first")

	// Amend with a newly staged file: it joins the last commit instead of making a third.
	write(dir, "c.txt", "3\n")
	testing.expect(t, sh(dir, "add", "c.txt"))
	h, cerr = commit("second, reworded", "new body", dir, amend = true)
	testing.expect_value(t, cerr, "")
	delete(h)
	testing.expect_value(t, len(log_of(dir)), 2)
	files := run({"show", "--name-only", "--format=", "HEAD"}, dir)
	testing.expect(t, strings.contains(files.stdout, "b.txt") && strings.contains(files.stdout, "c.txt"), files.stdout)
	run_result_free(&files)
	free_all(context.temp_allocator)
}
