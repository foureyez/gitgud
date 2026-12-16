package app

import "core:fmt"
import "core:strings"

import "../git"
import "../tui"

// Task_Kind tags Custom_Events posted by background workers.
Task_Kind :: enum int {
	None,
	Root, // resolve the repository top-level directory
	List, // load a view's list (status / branches / tags / commits / stashes)
	Detail, // load the detail text for the selected row
	Stage, // stage or unstage one path
	Checkout, // switch branch / check out a tag / create a tracking branch
	Commit, // commit the staged changes
	Push, // push the checked-out branch
	Pull, // pull the checked-out branch
	Discard, // throw away the changes of some files (restore, remove, delete untracked)
	Init, // `git init` in the current folder (when it is not a repository)
	Stash, // apply, pop or drop a stash
	Branch, // create a branch, delete a branch / tag / remote branch
	Fetch, // git fetch --all --prune
	Last_Message, // read the last commit's message (to amend it)
	Copy, // put text on the clipboard
}

// Branch_Mode selects what a Branch job does. path = the name, ref = the start
// point (Create) or the remote (Delete_Remote).
Branch_Mode :: enum {
	Create, // new local branch at `ref` ("" = HEAD), then switch to it
	Delete, // local branch, refusing one that is not fully merged
	Force_Delete, // local branch, even if its commits are not merged
	Delete_Tag, // local tag
	Delete_Remote, // branch on a remote (git push <remote> --delete)
}

// Checkout_Mode selects how a Checkout job moves HEAD.
Checkout_Mode :: enum {
	Switch, // existing local branch: path = name
	Detach, // tag: path = full ref, key = display name
	Track, // new local branch: path = local name, ref = remote ("origin/x")
}

// Job describes one background git task. spawn clones every string, so
// callers may pass temporary strings.
Job :: struct {
	kind:      Task_Kind,
	view:      View_Id,
	seq:       int, // detail jobs: matches View.detail_seq
	dir:       string, // repository root ("" until resolved)
	key:       string, // detail jobs: the row key the result belongs to
	path:      string,
	extra_paths: []string, // Stage: more pathspecs for the same call (the old name of a rename)
	orig_path: string,
	ref:       string, // commit hash or stash ref
	source:    git.Diff_Source,
	unstage:   bool,
	mode:      Checkout_Mode,
	subject:   string, // Commit
	body:      string, // Commit: optional description
	strategy:  git.Pull_Strategy, // Pull
	limit:     int, // List (Commits): how many commits to load
	stash_op:  git.Stash_Op, // Stash: what to do with the stash whose commit is `ref`
	branch_mode: Branch_Mode, // Branch
	amend:     bool, // Commit: replace the last commit instead of adding one
	plan:      git.Discard_Plan, // Discard: what to do to which paths (owned strings)
	styles:    Styles, // a copy of the active styles: workers never read the global S
	style_gen: int, // style_generation when the job was created
}

// Detail is a finished, indexed detail view built off the UI thread.
Detail :: struct {
	text:  string,
	lines: tui.Paragraph_Lines,
}

Payload :: union {
	git.Status,
	git.Commit_List,
	git.Stash_List,
	git.Ref_List,
	Detail,
}

// Result is posted back as Custom_Event{kind, ^Result}; the UI thread owns it.
Result :: struct {
	kind:    Task_Kind,
	view:    View_Id,
	seq:     int,
	style_gen: int, // Detail: the style_generation its colours came from
	key:     string,
	aux:     string, // Root: the git directory
	stash_op: git.Stash_Op, // Stash: which operation this result is for
	branch_mode: Branch_Mode, // Branch: which operation this result is for
	amend:   bool, // Commit: it replaced the last commit
	text:    string, // Root: the repository directory
	err:     string, // non-empty when the job failed
	payload: Payload,
}

MAX_DETAIL_BYTES :: 16 << 20 // diffs beyond this are truncated for display

// job_clone returns a copy of job that owns its strings; free with job_free.
job_clone :: proc(job: Job) -> Job {
	j := job
	j.dir = strings.clone(job.dir)
	j.key = strings.clone(job.key)
	j.path = strings.clone(job.path)
	j.plan = {clone_strings(job.plan.restore), clone_strings(job.plan.remove), clone_strings(job.plan.clean), job.plan.skipped}
	if len(job.extra_paths) > 0 {
		j.extra_paths = make([]string, len(job.extra_paths))
		for p, i in job.extra_paths { j.extra_paths[i] = strings.clone(p) }
	}
	j.orig_path = strings.clone(job.orig_path)
	j.ref = strings.clone(job.ref)
	j.subject = strings.clone(job.subject)
	j.body = strings.clone(job.body)
	return j
}

@(private = "file")
clone_strings :: proc(list: []string) -> []string {
	if len(list) == 0 { return nil }
	out := make([]string, len(list))
	for s, i in list { out[i] = strings.clone(s) }
	return out
}

@(private = "file")
free_strings :: proc(list: []string) {
	for s in list { delete(s) }
	delete(list)
}

job_free :: proc(j: ^Job) {
	delete(j.dir)
	delete(j.key)
	delete(j.path)
	free_strings(j.plan.restore)
	free_strings(j.plan.remove)
	free_strings(j.plan.clean)
	for p in j.extra_paths { delete(p) }
	delete(j.extra_paths)
	delete(j.orig_path)
	delete(j.ref)
	delete(j.subject)
	delete(j.body)
	j^ = {}
}

@(private = "file")
stash_past :: proc(op: git.Stash_Op) -> string {
	switch op {
	case .Apply: return "Applied"
	case .Pop: return "Popped"
	case .Drop: return "Dropped"
	}
	return "Done:"
}

// result_discard frees a result that will not be applied (used at shutdown).
result_discard :: proc(res: ^Result) {
	free_payload(&res.payload)
	delete(res.key)
	delete(res.text)
	delete(res.aux)
	delete(res.err)
	free(res)
}

// spawn runs the job on a background thread. Never blocks the caller; the
// job's strings are copied, so callers may pass temporary strings.
spawn :: proc(job: Job) {
	j := new(Job)
	j^ = job_clone(job)
	j.styles, j.style_gen = S, style_generation // read here, on the UI thread, which is the only one that writes S
	tui.run_task(int(job.kind), j, job_worker)
}

@(private = "file")
job_worker :: proc(data: rawptr) -> rawptr {
	j := cast(^Job)data
	defer {
		job_free(j)
		free(j)
	}

	res := new(Result)
	res.kind, res.view, res.seq, res.style_gen = j.kind, j.view, j.seq, j.style_gen
	res.stash_op, res.branch_mode, res.amend = j.stash_op, j.branch_mode, j.amend
	res.key = strings.clone(j.key)

	switch j.kind {
	case .None:
	case .Root:
		res.text, res.aux, res.err = git.repo_paths("")
	case .List:
		load_list(j, res)
	case .Detail:
		load_detail(j, res)
	case .Stage:
		paths := make([dynamic]string, 0, 1 + len(j.extra_paths))
		defer delete(paths)
		append(&paths, j.path)
		append(&paths, ..j.extra_paths)
		res.err = git.stage_paths(paths[:], j.unstage, j.dir)
	case .Init:
		res.err = git.init_repo(j.dir)
	case .Fetch:
		res.err = git.fetch_all(j.dir)
		if res.err == "" { res.text = fmt.aprintf("Fetched all remotes") }
	case .Branch:
		switch j.branch_mode {
		case .Create:
			res.err = git.branch_create(j.path, j.ref, j.dir)
			res.text = fmt.aprintf("Created branch '%s' and switched to it", j.path)
		case .Delete, .Force_Delete:
			res.err = git.branch_delete(j.path, j.branch_mode == .Force_Delete, j.dir)
			res.text = fmt.aprintf("Deleted branch '%s'", j.path)
		case .Delete_Tag:
			res.err = git.tag_delete(j.path, j.dir)
			res.text = fmt.aprintf("Deleted tag '%s'", j.path)
		case .Delete_Remote:
			res.err = git.remote_branch_delete(j.ref, j.path, j.dir)
			res.text = fmt.aprintf("Deleted '%s' on %s", j.path, j.ref)
		}
	case .Stash:
		res.err = git.stash_run(j.stash_op, j.ref, j.dir)
		if res.err == "" { res.text = fmt.aprintf("%s stash: %s", stash_past(j.stash_op), j.key) }
	case .Discard:
		res.err = git.discard_apply(j.plan, j.dir)
		if res.err == "" { n := git.discard_plan_len(j.plan); res.text = fmt.aprintf("Discarded changes to %d %s", n, "file" if n == 1 else "files") }
	case .Checkout:
		switch j.mode {
		case .Switch:
			res.err = git.checkout_branch(j.path, j.dir)
			res.text = fmt.aprintf("Switched to branch '%s'", j.path)
		case .Detach:
			res.err = git.checkout_detached(j.path, j.dir)
			res.text = fmt.aprintf("HEAD detached at %s", j.key)
		case .Track:
			res.err = git.checkout_track(j.path, j.ref, j.dir)
			res.text = fmt.aprintf("Created '%s' tracking '%s'", j.path, j.ref)
		}
	case .Commit:
		res.text, res.err = git.commit(j.subject, j.body, j.dir, amend = j.amend)
	case .Last_Message:
		res.text, res.err = git.last_message(j.dir)
	case .Copy:
		// A local clipboard tool when there is one; otherwise hand the text back so the UI thread sends it to the terminal (OSC 52).
		if clipboard_copy(j.ref) { res.text = fmt.aprintf("Copied %s", j.key) } else {
			res.aux = strings.clone(j.ref)
			res.text = fmt.aprintf("Copied %s (sent to the terminal)", j.key)
		}
	case .Push:
		res.text, res.err = git.push_current(j.dir)
	case .Pull:
		res.text, res.err = git.pull_current(j.strategy, j.dir)
	}
	return res
}

@(private = "file")
load_list :: proc(j: ^Job, res: ^Result) {
	switch j.view {
	case .Status:
		s, err := git.status_load(j.dir)
		res.payload, res.err = s, err
	case .Local:
		r, err := git.refs_load(.Local, j.dir)
		res.payload, res.err = r, err
	case .Remote:
		r, err := git.refs_load(.Remote, j.dir)
		res.payload, res.err = r, err
	case .Tags:
		r, err := git.refs_load(.Tag, j.dir)
		res.payload, res.err = r, err
	case .Commits:
		l, err := git.log_load(j.limit if j.limit > 0 else COMMITS_PAGE, j.ref, j.dir)
		res.payload, res.err = l, err
	case .Stashes:
		s, err := git.stash_load(j.dir)
		res.payload, res.err = s, err
	}
}

@(private = "file")
load_detail :: proc(j: ^Job, res: ^Result) {
	text, err := git.diff_load(j.source, j.path, j.orig_path, j.ref, j.dir)
	if err != "" {
		text = err // show the git error where the diff would be
	}
	shown := text[:min(len(text), MAX_DETAIL_BYTES)]
	spans := colorize_diff(shown, &j.styles)
	defer delete(spans)
	res.payload = Detail{text = text, lines = tui.paragraph_index(spans)}
}
