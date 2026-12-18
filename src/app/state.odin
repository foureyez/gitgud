package app

import "core:fmt"
import "core:log"
import "core:strings"

import "../git"
import "../tui"

// Panel is a pane of the single screen: the four stacked lists on the left
// (in the order they appear) and the diff on the right.
Panel :: enum {
	Status, // changed files
	Branches, // local branches, remote branches or tags (see Ref_Tab)
	Commits, // commits of the branch selected in Branches
	Stash,
	Detail, // the right-hand diff
}

PANE_NAMES := [Panel]string {
	.Status   = "Status",
	.Branches = "Branches",
	.Commits  = "Commits",
	.Stash    = "Stash",
	.Detail   = "Diff",
}

// Action is what a key binding does; handle_key dispatches on it.
Action :: enum {
	Quit,
	Pane_1, // focus the Status / Branches / Commits / Stash pane (keep these four consecutive)
	Pane_2,
	Pane_3,
	Pane_4,
	Pane_Next, // focus the next / previous list pane
	Pane_Prev,
	Zoom, // toggle the full-screen diff
	Maximize, // toggle: the focused list takes the whole left column
	Focus_In, // move focus one pane inward (list -> commits -> diff)
	Focus_Out, // and back out
	Sub_Prev, // Branches pane: switch between branches and tags
	Sub_Next,
	Up,
	Down,
	Page_Up,
	Page_Down,
	Top,
	Bottom,
	Refresh,
	Init, // when there is no repository: create one here (git init)
	Delete, // d: delete the selected item of the focused list, asking first (discard changes / drop a stash)
	Discard, // Status: throw away the changes of the selected file or folder (asks first)
	Filter, // /: type to list only the rows of the focused list that contain the text
	Copy, // y: copy the selected item's identity to the clipboard: commit hash, branch name, file path, stash name
	Amend, // replace the last commit: edit its message and add what is staged
	Fetch, // download new commits from every remote (git fetch --all --prune)
	Branch_New, // new branch from the selected ref (Branches pane) or HEAD, named in a dialog
	Branch_Delete, // Branches pane: delete the selected branch / tag / remote branch (asks first)
	Stash_Apply, // Stash: put the selected stash's changes back, keeping the stash
	Stash_Pop, // Stash: apply the selected stash and drop it
	Stash_Drop, // Stash: delete the selected stash (asks first)
	Stage_All, // Status: stage everything, or unstage everything when nothing is left unstaged
	Stage, // stage / unstage the Status selection, from any pane
	Checkout, // check out the selected ref of the Branches pane, from any pane
	Activate, // Space: stage / unstage (Status), check out the selected branch / tag (Branches)
	Fold, // Status tree: fold the selected folder
	Unfold,
	Commit,
	Push,
	Pull,
	Confirm, // yes in a confirmation dialog
	Suspend,
	Help,
	Palette, // open the command palette
	Close_Popup,
}

Binding :: tui.Binding(Action)

// BINDINGS are built at startup from the defaults and the config (see keys.odin);
// the popup / dialog tables below are fixed.

// POPUP_BINDINGS apply instead of BINDINGS while the help popup is open.
POPUP_BINDINGS := []Binding {
	{{key = .Escape}, "Esc", "close", .Close_Popup},
	{{key = .Char, char = 'j'}, "j/k", "scroll", .Down},
	{{key = .Down}, "", "", .Down},
	{{key = .Char, char = 'k'}, "", "", .Up},
	{{key = .Up}, "", "", .Up},
	{{key = .Page_Down}, "", "", .Page_Down},
	{{key = .Page_Up}, "", "", .Page_Up},
	{{key = .Char, char = '?'}, "", "", .Close_Popup},
	{{key = .Char, char = 'q'}, "", "", .Close_Popup},
	{{char = 'c', key = .Char, mods = {.Ctrl}}, "", "", .Quit},
}

// CONFIRM_BINDINGS / MESSAGE_BINDINGS apply while a modal dialog is open.
CONFIRM_BINDINGS := []Binding {
	{{key = .Enter}, "y/Enter", "yes", .Confirm},
	{{key = .Char, char = 'y'}, "", "", .Confirm},
	{{key = .Escape}, "n/Esc", "no", .Close_Popup},
	{{key = .Char, char = 'n'}, "", "", .Close_Popup},
	{{key = .Char, char = 'q'}, "", "", .Close_Popup},
	{{char = 'c', key = .Char, mods = {.Ctrl}}, "", "", .Quit},
}

MESSAGE_BINDINGS := []Binding {
	{{key = .Enter}, "Enter/Esc", "ok", .Close_Popup},
	{{key = .Escape}, "", "", .Close_Popup},
	{{key = .Char, char = 'q'}, "", "", .Close_Popup},
	{{char = 'c', key = .Char, mods = {.Ctrl}}, "", "", .Quit},
}

WHEEL_LINES :: 3

// Activity is one background job in flight.
Activity :: struct {
	kind: Task_Kind,
	view: View_Id, // which list / detail it loads (List and Detail jobs)
}

// Repo_State tracks resolving the repository root, the first async step.
Repo_State :: enum {
	Unresolved,
	Resolving,
	Ready,
	Failed,
}

Modal_Kind :: enum {
	None,
	Confirm, // yes runs `job`
	Message, // shows `body` until dismissed (errors)
	Commit, // the commit message form
	Palette, // the command palette (palette.odin)
	Input, // a one-line text question (new branch name ...)
}

Commit_Field :: enum {
	Subject,
	Body,
}

// Commit_Form is the state of the commit overlay.
Commit_Form :: struct {
	subject: tui.Text_Edit,
	body:    tui.Text_Edit, // multi-line description
	field:   Commit_Field, // which one has the cursor
	busy:    bool, // the commit is running; input is ignored
	error:   string, // owned; last failure (git / hook output) or validation message
	amend:   bool, // replacing the last commit rather than adding one
	note:    string, // owned; a warning shown above the hint (e.g. the commit is already pushed)
}

// Modal is a centred dialog that takes all keyboard input while open.
Modal :: struct {
	kind:  Modal_Kind,
	title: string, // static
	body:  string, // owned
	job:   Job, // owned strings; spawned on Confirm
	input:  tui.Text_Edit, // kind == .Input: the text being typed
	input_label: string, // static: the field's title
	input_error: string, // owned; last failure or validation message
	input_busy:  bool, // the job is running; input is ignored
	strict: bool, // a destructive question: only `y` confirms, Enter does not
	form:  Commit_Form, // kind == .Commit
}

App_State :: struct {
	views:         [View_Id]View,
	focus:         Panel,
	detail_from:   Panel, // the list pane the diff shows when the diff itself has focus
	refs_tab:      Ref_Tab, // which tab the Branches pane shows
	zoom:          bool, // the diff fills the screen
	maximized:     bool, // the focused list fills the left column (Tab / 1-4 switch which one)
	left_width:    int, // percent of the screen taken by the left column
	repo:          Repo_State,
	repo_error:    string, // owned; why the repository could not be opened (repo == .Failed)
	repo_no_git:   bool, // ... because git itself is missing
	repo_dir:      string, // owned; the repository top-level directory
	title:         string, // owned; outer frame title (branch, ahead/behind)
	status:        string, // owned; last message, "" when none
	activity:      [dynamic]Activity, // background jobs in flight (drives the status-bar label)
	next_seq:      int,
	show_help:     bool,
	help_scroll:   int, // first visible row of the help popup
	confirm_modal: Modal,
	keymap:        Keymap,
	// Settings that can change while the app runs (the command palette edits and
	// saves them); owned, freed by config_destroy.
	cfg:           ^Config,
	theme_dirty:   bool, // cfg.theme changed: the global styles and built rows are updated by settings_flush
	palette:       Palette,
	config_path:   string, // "" = the user's config file; tests point it at a temporary one
	cwd:           string, // owned; the folder gitgud was started in
	filtering:     bool, // the filter prompt is open: keys go to it
	filter_view:   View_Id, // the list being filtered
	filter_edit:   tui.Text_Edit,
	pending_osc52: string, // owned; escape sequence to send to the terminal between frames (clipboard)
	git_dir:       string, // owned; the repository's .git directory (watched for changes made elsewhere)
	watch:         Watch_Stamp, // modification times of the files in git_dir at the last look
	fs_watch:      Fs_Watch, // kernel notifications for git_dir; fd <= 0 = none (the loop polls instead)
	unfocused:     bool, // the terminal reported that its window lost focus
	mutating:      Task_Kind, // the repo-changing job in flight (.None when idle); only one runs at a time
	want_suspend:  bool, // set by the Suspend action; the loop calls tui.suspend

	// frame holds the geometry of the last rendered frame (from compute_frame).
	// Event handlers use it for mouse hit-testing and page-size scrolling.
	frame:         Frame,
}

app_init :: proc(cfg: ^Config) -> App_State {
	state := App_State{focus = .Status, detail_from = .Status}
	state.cfg = cfg
	state.views[.Status].tree = state.cfg.status_tree
	keymap_reload(&state)
	return state
}

app_destroy :: proc(state: ^App_State) {
	config_destroy(state.cfg)
	free(state.cfg)
	delete(state.repo_error)
	tui.text_edit_destroy(&state.filter_edit)
	delete(state.pending_osc52)
	delete(state.cwd)
	delete(state.git_dir)
	watch_stop(state)
	for &v in state.views { view_destroy(&v) }
	modal_close(state)
	keymap_destroy(&state.keymap)
	delete(state.activity)
	delete(state.repo_dir)
	delete(state.title)
	delete(state.status)
}

// ── Which view is shown where ────────────────────────────────────────────────

// ref_view_id is the view shown in the Branches pane.
ref_view_id :: proc(state: ^App_State) -> View_Id {
	switch state.refs_tab {
	case .Local: return .Local
	case .Remote: return .Remote
	case .Tags: return .Tags
	}
	return .Local
}

// context_pane is the list pane the user is "in": the focused one, or the one
// the diff belongs to while the diff has focus.
context_pane :: proc(state: ^App_State) -> Panel {
	return state.detail_from if state.focus == .Detail else state.focus
}

// pane_view_id is the view a pane lists. For Detail it is the view whose
// selection the diff shows.
pane_view_id :: proc(state: ^App_State, p: Panel) -> View_Id {
	switch p {
	case .Status: return .Status
	case .Branches: return ref_view_id(state)
	case .Commits: return .Commits
	case .Stash: return .Stashes
	case .Detail: return detail_view_id(state)
	}
	return .Status
}

// detail_view_id is the view whose selected row the diff pane shows. Focusing
// a branch previews its tip (the first commit of the Commits pane).
detail_view_id :: proc(state: ^App_State) -> View_Id {
	switch context_pane(state) {
	case .Status: return .Status
	case .Branches, .Commits: return .Commits
	case .Stash: return .Stashes
	case .Detail: return .Status
	}
	return .Status
}

detail_view :: proc(state: ^App_State) -> ^View { return &state.views[detail_view_id(state)] }

// focused_view is the view j/k and the mouse wheel move through.
focused_view :: proc(state: ^App_State) -> ^View {
	return &state.views[pane_view_id(state, context_pane(state))]
}

// set_focus moves focus to a pane. Focusing a list pane remembers it for the
// diff and leaves zoom; focusing the diff keeps both.
set_focus :: proc(state: ^App_State, panel: Panel) {
	state.focus = panel
	if panel != .Detail {
		state.detail_from = panel
		state.zoom = false
	}
}

// action_available says whether an action does anything right now. Almost
// every shortcut is global (commit, stage all, push, pull, fold ...) and works
// whichever pane has focus; only keys that act on "the
// selection here" or move focus depend on the pane. The hint bar and
// apply_action both use it, so what is advertised is exactly what works.
action_available :: proc(state: ^App_State, a: Action) -> bool {
	#partial switch a {
	case .Fold, .Unfold: return state.views[.Status].tree // acts on the Status tree, whichever pane has focus
	case .Init: return state.repo == .Failed && !state.repo_no_git // only offered when there is no repository
	case .Discard: return context_pane(state) == .Status // destructive: only when the Status list is what you are looking at
	case .Stash_Apply, .Stash_Pop, .Stash_Drop: return context_pane(state) == .Stash
	case .Branch_Delete: return context_pane(state) == .Branches
	case .Delete: return context_pane(state) == .Status || context_pane(state) == .Stash || context_pane(state) == .Branches
	case .Activate: return context_pane(state) == .Status || context_pane(state) == .Stash || state.focus == .Branches // "the selection here"
	case .Focus_In: return state.focus != .Detail
	case .Sub_Prev, .Sub_Next: return state.focus == .Branches // the Branches pane's own tabs
	case .Focus_Out: return state.focus == .Detail || state.focus == .Commits || state.maximized || focused_list_filter(state) != ""
	}
	return true
}

state_set_status :: proc(state: ^App_State, format: string, args: ..any) {
	delete(state.status)
	state.status = fmt.aprintf(format, ..args)
	// One line only: newlines and tabs would corrupt the status bar.
	for &c in transmute([]u8)state.status {
		if c == '\n' || c == '\t' || c == '\r' { c = ' ' }
	}
}

// state_set_diff replaces the detail view's content with caller-built spans
// (used by the bench to inject large synthetic diffs).
state_set_diff :: proc(state: ^App_State, spans: []tui.Span) {
	v := detail_view(state)
	view_free_detail(v)
	v.detail = tui.paragraph_index(spans)
	v.detail_scroll, v.detail_hunk = 0, 0
}

diff_max_scroll :: proc(state: ^App_State) -> int {
	return max(len(detail_view(state).detail.lines) - state.frame.diff_height, 0)
}

diff_scroll_by :: proc(state: ^App_State, delta: int) {
	v := detail_view(state)
	v.detail_scroll = clamp(v.detail_scroll + delta, 0, diff_max_scroll(state))
}

// detail_is_stop reports whether a detail row starts a navigation landmark: a
// file header, a hunk header, a commit header or a Staged/Unstaged heading.
// j/k park the scroll on these instead of stepping a line.
detail_is_stop :: proc(lines: [][]tui.Span, i: int) -> bool {
	segs := lines[i]
	if len(segs) == 0 { return false }
	t := segs[0].text
	return strings.has_prefix(t, "diff ") || strings.has_prefix(t, "@@") ||
		strings.has_prefix(t, "commit ") || strings.has_prefix(t, git.DIFF_HEADING)
}

// detail_next_stop returns the next landmark row strictly after `from`
// (dir = 1) or strictly before it (dir = -1), or -1 when there is none.
detail_next_stop :: proc(lines: [][]tui.Span, from, dir: int) -> int {
	for i := from + dir; i >= 0 && i < len(lines); i += dir {
		if detail_is_stop(lines, i) { return i }
	}
	return -1
}

// detail_mark_range is the section the hunk cursor is on: its landmark row up
// to the next landmark (or the end). {-1, -1} when no hunk is selected.
detail_mark_range :: proc(v: ^View) -> [2]int {
	if v.detail_hunk == 0 { return {-1, -1} }
	lo := v.detail_hunk - 1
	hi := detail_next_stop(v.detail.lines, lo, 1)
	return {lo, len(v.detail.lines) if hi < 0 else hi}
}

// detail_step_hunk moves the hunk cursor to the next (dir = 1) or previous
// (dir = -1) landmark and scrolls so the section is in view: its header at the
// top when the content allows. Returns false when there is no landmark that
// way, so the caller falls back to line scrolling.
detail_step_hunk :: proc(state: ^App_State, dir: int) -> bool {
	v := detail_view(state)
	lines := v.detail.lines
	from := v.detail_hunk - 1
	if v.detail_hunk == 0 { from = v.detail_scroll - dir } // nothing selected yet: start at the top row on screen
	next := detail_next_stop(lines, from, dir)
	if next < 0 { return false }
	v.detail_hunk = next + 1
	v.detail_scroll = min(next, diff_max_scroll(state))
	return true
}

// ── Modal dialogs ────────────────────────────────────────────────────────────

modal_close :: proc(state: ^App_State) {
	if state.confirm_modal.kind == .Palette { palette_destroy(&state.palette) }
	tui.text_edit_destroy(&state.confirm_modal.input)
	delete(state.confirm_modal.input_error)
	delete(state.confirm_modal.body)
	job_free(&state.confirm_modal.job)
	tui.text_edit_destroy(&state.confirm_modal.form.subject)
	tui.text_edit_destroy(&state.confirm_modal.form.body)
	delete(state.confirm_modal.form.error)
	delete(state.confirm_modal.form.note)
	state.confirm_modal = {}
}

modal_message :: proc(state: ^App_State, title, body: string) {
	modal_close(state)
	state.confirm_modal = Modal{kind = .Message, title = title, body = strings.clone(body)}
}

modal_confirm :: proc(state: ^App_State, title, body: string, job: Job, strict := false) {
	modal_close(state)
	state.confirm_modal = Modal{kind = .Confirm, title = title, body = strings.clone(body), job = job_clone(job), strict = strict}
}

// ── Task orchestration ───────────────────────────────────────────────────────

// is_mutation says whether a job changes the repository (index, HEAD, working
// tree, remotes). Loads only read, so they may overlap with anything.
is_mutation :: proc(k: Task_Kind) -> bool {
	switch k {
	case .Stage, .Checkout, .Commit, .Push, .Pull, .Discard, .Init, .Stash, .Branch, .Fetch: return true
	case .None, .Root, .List, .Detail, .Last_Message, .Copy: return false
	}
	return false
}

@(private = "file")
MUTATION_ING := [Task_Kind]string {
	.None     = "",
	.Root     = "",
	.List     = "",
	.Detail   = "",
	.Last_Message = "",
	.Copy     = "",
	.Stage    = "staging",
	.Checkout = "checking out",
	.Commit   = "committing",
	.Push     = "pushing",
	.Pull     = "pulling",
	.Discard  = "discarding",
	.Init     = "creating the repository",
	.Stash    = "working on a stash",
	.Branch   = "changing branches",
	.Fetch    = "fetching",
}

// run_job starts a background job and records it as running activity, so the
// status bar can say what the app is waiting for. Jobs that change the
// repository run strictly one at a time: starting a second one while the first
// is still running (a double Space, a checkout during a push) would race on
// the index or the working tree, and its decision (stage or unstage?) would be
// based on a status that is already out of date. Such a job is refused with a
// status message and false is returned; the caller must not assume it started.
run_job :: proc(state: ^App_State, job: Job) -> bool {
	if is_mutation(job.kind) {
		if state.mutating != .None {
			state_set_status(state, "Busy: still %s, try again in a moment", MUTATION_ING[state.mutating])
			return false
		}
		state.mutating = job.kind
	}
	append(&state.activity, Activity{job.kind, job.view})
	spawn(job)
	return true
}

// finish_activity forgets one running job of the given kind and view.
finish_activity :: proc(state: ^App_State, kind: Task_Kind, view: View_Id) {
	for a, i in state.activity {
		if a.kind == kind && a.view == view {
			ordered_remove(&state.activity, i)
			return
		}
	}
}

// app_tick runs after every burst of events (and once at startup). It starts
// whatever async work the current state calls for: resolving the repository,
// lazily loading the visible lists, pointing the commit list at the selected
// ref, and requesting the detail of the selected row. Requests are
// coalesced: holding `j` costs one load per burst.
app_tick :: proc(state: ^App_State) {
	switch state.repo {
	case .Unresolved:
		state.repo = .Resolving
		run_job(state, Job{kind = .Root})
		return
	case .Resolving, .Failed:
		return
	case .Ready:
	}

	// Every list but Commits is on screen at once; Commits follows the ref
	// selected in the Branches pane (see retarget_commits).
	load_if_needed :: proc(state: ^App_State, id: View_Id) -> bool {
		v := &state.views[id]
		if v.loaded || v.loading { return false }
		start_list_load(state, id)
		return true
	}
	refs_id := ref_view_id(state)
	started := false
	// Local branches are loaded whichever tab is shown: checking out a remote branch needs to know whether the local one exists.
	for id in ([4]View_Id{.Status, refs_id, .Stashes, .Local}) { started = load_if_needed(state, id) || started }
	if started { return }

	refs := &state.views[refs_id]
	if refs.loaded { retarget_commits(state, refs) }

	// Scrolling towards the end of the loaded history asks for the next page.
	if cv := &state.views[.Commits]; commits_want_more(cv) {
		cv.limit += COMMITS_PAGE
		start_list_load(state, .Commits)
	}

	did := detail_view_id(state)
	dv := &state.views[did]
	if dv.loaded { request_detail(state, did, dv) }
}

// retarget_commits makes the Commits view show the log of the ref selected
// in `refs`, loading it when the selection moved to a different ref.
@(private = "file")
retarget_commits :: proc(state: ^App_State, refs: ^View) {
	cv := &state.views[.Commits]
	want := view_key(refs, refs.list_state.selected)
	switch {
	case want == "":
		if !cv.loaded || cv.list_ref != "" {
			view_reset(cv)
			delete(cv.list_ref)
			cv.list_ref = ""
			cv.loaded = true // nothing to show; do not retry
		}
	case want != cv.list_ref:
		start_list_load(state, .Commits, want)
	}
}

// start_list_load loads a view's list in the background. For Commits, `ref`
// is the ref whose log to show; a new ref supersedes any load in flight.
start_list_load :: proc(state: ^App_State, id: View_Id, ref := "") {
	v := &state.views[id]
	if id == .Commits {
		ref := ref if ref != "" else v.list_ref
		if ref != v.list_ref {
			view_reset(v) // different log: drop the old rows, selection and detail
			delete(v.list_ref)
			v.list_ref = strings.clone(ref)
		}
	} else if v.loading {
		return
	}
	if id == .Commits && v.limit == 0 { v.limit = COMMITS_PAGE }
	v.loading = true
	state.next_seq += 1
	v.list_seq = state.next_seq
	run_job(state, Job{kind = .List, view = id, seq = v.list_seq, dir = state.repo_dir, ref = v.list_ref if id == .Commits else "", limit = v.limit if id == .Commits else 0})
}

// reload_all refreshes every view that has been loaded (after HEAD moved).
reload_all :: proc(state: ^App_State) {
	for id in View_Id {
		v := &state.views[id]
		if !v.loaded { continue }
		v.force_detail = true
		start_list_load(state, id)
	}
}

@(private = "file")
request_detail :: proc(state: ^App_State, id: View_Id, v: ^View) {
	sel := v.list_state.selected
	if len(v.items) == 0 {
		if v.detail_key != "" {
			delete(v.detail_key)
			v.detail_key = ""
			view_free_detail(v)
		}
		return
	}
	if folder := view_selected_folder(v); folder != "" {
		show_folder_summary(state, v, folder)
		return
	}
	sel = view_selected_src(v)
	if sel < 0 { return }
	key := view_key(v, v.list_state.selected)
	if key == v.detail_key && !v.force_detail { return }

	job := Job{kind = .Detail, view = id, dir = state.repo_dir, key = key}
	switch &s in v.source {
	case git.Status:
		e := s.entries[sel]
		job.path, job.orig_path = e.path, e.orig_path
		job.source = git.diff_source_for(e)
	case git.Commit_List:
		job.source, job.ref = .Commit, s.commits[sel].hash
	case git.Stash_List:
		job.source, job.ref = .Stash, s.stashes[sel].ref
	case git.Ref_List:
		return // refs have no detail of their own; the commit list shows their history
	}

	if key != v.detail_key { v.reset_scroll = true }
	delete(v.detail_key)
	v.detail_key = strings.clone(key)
	v.force_detail = false
	state.next_seq += 1
	v.detail_seq = state.next_seq
	job.seq = v.detail_seq
	run_job(state, job)
}

// show_folder_summary fills the detail pane for a selected tree folder with
// the list of changed files below it. It is built on the UI thread (it is
// just text from data we already hold), superseding any diff load in flight.
@(private = "file")
show_folder_summary :: proc(state: ^App_State, v: ^View, folder: string) {
	key := view_key(v, v.list_state.selected)
	if key == v.detail_key && !v.force_detail { return }
	s, ok := v.source.(git.Status)
	if !ok { return }

	sb := strings.builder_make()
	count := 0
	for e in s.entries {
		if path_under(e.path, folder) {
			fmt.sbprintf(&sb, "%c%c %s\n", e.x, e.y, e.path)
			count += 1
		}
	}
	text := fmt.aprintf("%d changed file(s) under %s/\n\n%s", count, folder, strings.to_string(sb))
	strings.builder_destroy(&sb)

	if key != v.detail_key { v.reset_scroll = true }
	delete(v.detail_key)
	v.detail_key = strings.clone(key)
	v.force_detail = false
	state.next_seq += 1
	v.detail_seq = state.next_seq // invalidates any file diff still loading
	view_set_detail(v, text, tui.paragraph_index({tui.Span{text, tui.STYLE_DEFAULT}}))
}

// path_under reports whether `path` is inside `folder` (a path without trailing slash).
path_under :: proc(path, folder: string) -> bool {
	return len(path) > len(folder) && path[len(folder)] == '/' && path[:len(folder)] == folder
}

// ── Events ───────────────────────────────────────────────────────────────────

// handle_event applies one event to the state. Returns true to quit.
handle_event :: proc(state: ^App_State, ev: tui.Event) -> (quit: bool) {
	switch e in ev {
	case tui.Key_Event:
		return handle_key(state, e)
	case tui.Mouse_Event:
		handle_mouse(state, e)
	case tui.Custom_Event:
		handle_custom(state, e)
	case tui.Focus_Event:
		state.unfocused = !e.focused
		if e.focused { focus_gained(state) }
	case tui.Paste_Event:
		log.debugf("paste %d bytes", len(e.text))
		if state.confirm_modal.kind == .Commit && !state.confirm_modal.form.busy {
			form := &state.confirm_modal.form
			tui.text_edit_insert_string(&form.subject if form.field == .Subject else &form.body, e.text)
		}
		if state.filtering {
			tui.text_edit_insert_string(&state.filter_edit, e.text)
			view_set_filter(&state.views[state.filter_view], tui.text_edit_string(&state.filter_edit, context.temp_allocator))
		}
		if state.confirm_modal.kind == .Palette { palette_paste(state, e.text) }
		if state.confirm_modal.kind == .Input && !state.confirm_modal.input_busy { tui.text_edit_insert_string(&state.confirm_modal.input, e.text) }
	case tui.Resize_Event:
	}
	return false
}

// key_bindings returns the table that currently receives keys.
key_bindings :: proc(state: ^App_State) -> []Binding {
	switch {
	case state.confirm_modal.kind == .Confirm: return CONFIRM_BINDINGS
	case state.confirm_modal.kind == .Message: return MESSAGE_BINDINGS
	case state.confirm_modal.kind == .Commit: return nil // handled by handle_commit_key
	case state.confirm_modal.kind == .Palette: return nil // handled by handle_palette_key
	case state.confirm_modal.kind == .Input: return nil // handled by handle_input_key
	case state.show_help: return POPUP_BINDINGS
	}
	return state.keymap.bindings
}

// handle_key applies one key press to the state. Returns true to quit.
handle_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	log.debugf("key %v", ke)
	if state.confirm_modal.kind == .Commit { return handle_commit_key(state, ke) }
	if state.filtering { return handle_filter_key(state, ke) }
	if state.confirm_modal.kind == .Palette { return handle_palette_key(state, ke) }
	if state.confirm_modal.kind == .Input { return handle_input_key(state, ke) }
	// Enter must not confirm a destructive question: it is too easy to press by habit.
	if state.confirm_modal.kind == .Confirm && state.confirm_modal.strict && ke.key == .Enter { return false }
	// Raw mode disables SIGINT; Ctrl+C is a normal binding.
	action, ok := tui.binding_find(key_bindings(state), ke)
	if !ok { return false }
	return apply_action(state, action)
}

apply_action :: proc(state: ^App_State, action: Action) -> (quit: bool) {
	if state.show_help { // the help popup scrolls with its own fixed keys
		#partial switch action {
		case .Up: state.help_scroll -= 1
		case .Down: state.help_scroll += 1
		case .Page_Up: state.help_scroll -= 8
		case .Page_Down: state.help_scroll += 8
		}
		state.help_scroll = max(state.help_scroll, 0) // the upper bound is applied when drawing
	}
	if !action_available(state, action) { return false }
	switch action {
	case .Quit:
		return true
	case .Pane_1, .Pane_2, .Pane_3, .Pane_4:
		set_focus(state, Panel(int(action) - int(Action.Pane_1)))
	case .Pane_Next:
		step_pane(state, 1)
	case .Pane_Prev:
		step_pane(state, -1)
	case .Palette:
		palette_open(state)
	case .Zoom:
		toggle_zoom(state)
	case .Maximize:
		state.maximized = !state.maximized
	case .Focus_In:
		focus_in(state)
	case .Focus_Out:
		if !clear_filter(state) { focus_out(state) } // Esc first removes a filter, then moves focus
	case .Sub_Prev:
		state.refs_tab = Ref_Tab((int(state.refs_tab) + len(Ref_Tab) - 1) % len(Ref_Tab))
	case .Sub_Next:
		state.refs_tab = Ref_Tab((int(state.refs_tab) + 1) % len(Ref_Tab))
	case .Up:
		if !state.show_help { move(state, -1) }
	case .Down:
		if !state.show_help { move(state, 1) }
	case .Page_Up:
		if !state.show_help { move(state, -max(state.frame.diff_height - 1, 1) if state.focus == .Detail else -5) }
	case .Page_Down:
		if !state.show_help { move(state, max(state.frame.diff_height - 1, 1) if state.focus == .Detail else 5) }
	case .Top:
		move(state, -max(int))
	case .Bottom:
		move(state, max(int))
	case .Refresh:
		refresh(state)
	case .Stage:
		stage_selected(state)
	case .Delete:
		delete_selected(state)
	case .Discard:
		discard_selected(state)
	case .Fetch:
		if state.repo == .Ready { run_job(state, Job{kind = .Fetch, dir = state.repo_dir}) }
	case .Filter:
		start_filter(state)
	case .Copy:
		copy_selected(state)
	case .Amend:
		if state.repo == .Ready { run_job(state, Job{kind = .Last_Message, dir = state.repo_dir}) }
	case .Branch_New:
		branch_new(state)
	case .Branch_Delete:
		branch_delete_selected(state)
	case .Stash_Apply:
		stash_selected(state, .Apply)
	case .Stash_Pop:
		stash_selected(state, .Pop)
	case .Stash_Drop:
		stash_selected(state, .Drop)
	case .Init:
		init_here(state)
	case .Checkout:
		checkout_selected(state)
	case .Activate:
		activate_selected(state)
	case .Stage_All:
		stage_all(state)
	case .Fold:
		set_folder_folded(state, true)
	case .Unfold:
		set_folder_folded(state, false)
	case .Commit:
		open_commit_form(state)
	case .Push:
		remote_op(state, .Push)
	case .Pull:
		remote_op(state, .Pull)
	case .Confirm:
		if state.confirm_modal.kind == .Confirm {
			run_job(state, state.confirm_modal.job)
			modal_close(state)
		}
	case .Suspend:
		state.want_suspend = true
	case .Help:
		state.show_help = true
		state.help_scroll = 0
	case .Close_Popup:
		state.show_help = false
		modal_close(state)
	}
	return false
}

// focus_in moves focus inward: Branches -> that ref's commits (starting at the
// latest); any other list -> the diff.
@(private = "file")
focus_in :: proc(state: ^App_State) {
	switch state.focus {
	case .Status, .Commits, .Stash: set_focus(state, .Detail)
	case .Branches:
		if len(state.views[ref_view_id(state)].items) > 0 {
			set_focus(state, .Commits)
			cv := &state.views[.Commits]
			cv.list_state.selected = tui.list_snap(cv.items, 0) // the latest commit
			cv.list_state.offset = 0
		}
	case .Detail:
	}
}

// focus_out undoes focus_in: diff -> its list, commits -> branches; from a
// maximized list it restores the normal layout.
@(private = "file")
focus_out :: proc(state: ^App_State) {
	switch state.focus {
	case .Detail: set_focus(state, state.detail_from)
	case .Commits: set_focus(state, .Branches)
	case .Status, .Branches, .Stash: state.maximized = false // nothing to go back to: leave maximize mode
	}
}

// step_pane moves focus to the next / previous list pane, wrapping around.
// From the diff it continues from the list the diff belongs to.
@(private = "file")
step_pane :: proc(state: ^App_State, delta: int) {
	n := int(Panel.Detail) // the four list panes
	set_focus(state, Panel((int(context_pane(state)) + delta + n) % n))
}

// toggle_zoom makes the diff fill the screen, or restores the layout.
@(private = "file")
toggle_zoom :: proc(state: ^App_State) {
	if state.zoom {
		set_focus(state, state.detail_from)
	} else {
		set_focus(state, .Detail)
		state.zoom = true
	}
}

// set_folder_folded folds or unfolds the selected Status tree folder.
@(private = "file")
set_folder_folded :: proc(state: ^App_State, fold: bool) {
	v := &state.views[.Status]
	folder := view_selected_folder(v)
	if folder == "" { return }
	if (folder in v.collapsed) != fold { view_toggle_folder(v, folder) }
}

// refresh reloads every list that has been loaded, and their diffs. After a
// failed repository lookup it retries that first.
refresh :: proc(state: ^App_State) {
	if state.repo == .Failed { state.repo = .Unresolved }
	if state.repo != .Ready { return }
	reload_all(state)
}

// stage_selected stages the selected change, or unstages it when it is
// already fully staged. On a tree folder it applies to everything inside:
// unstage only if nothing below it is unstaged. The list reloads when the
// job finishes.
stage_selected :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	v := &state.views[.Status]
	s, ok := v.source.(git.Status)
	if !ok || len(s.entries) == 0 { return }

	job := Job{kind = .Stage, view = .Status, dir = state.repo_dir}
	if folder := view_selected_folder(v); folder != "" {
		any_unstaged := false
		for e in s.entries { any_unstaged ||= path_under(e.path, folder) && git.entry_is_unstaged(e) }
		job.path = fmt.tprintf("%s/", folder) // a pathspec: git add / reset cover the whole folder
		job.unstage = !any_unstaged
		job.extra_paths = folder_rename_sources(s, folder, job.unstage)
	} else {
		sel := view_selected_src(v)
		if sel < 0 || sel >= len(s.entries) { return }
		e := s.entries[sel]
		job.path, job.unstage = e.path, !git.entry_is_unstaged(e)
		job.extra_paths = rename_sources(e, job.unstage)
	}
	run_job(state, job)
}

// rename_sources lists the extra path a Status row needs besides its own. A
// staged rename is two index changes (the old path deleted, the new one added);
// unstaging only the new path would leave the deletion staged, so the old path
// goes along. Staging a plain rename needs no extra path (only the new file has
// anything to add), except for an unstaged rename (intent-to-add) where the old
// path is part of the change too. Allocated with the temp allocator.
rename_sources :: proc(e: git.Entry, unstage: bool) -> []string {
	if e.kind != .Renamed || e.orig_path == "" { return nil }
	if !unstage && e.y != 'R' && e.y != 'C' { return nil }
	out := make([]string, 1, context.temp_allocator)
	out[0] = e.orig_path
	return out
}

// folder_rename_sources collects the old paths of the renames inside `folder`
// when unstaging it: a file moved into the folder from elsewhere must have its
// old location unstaged too, or its deletion stays staged.
folder_rename_sources :: proc(s: git.Status, folder: string, unstage: bool) -> []string {
	if !unstage { return nil }
	out := make([dynamic]string, context.temp_allocator)
	for e in s.entries {
		if e.kind == .Renamed && e.orig_path != "" && path_under(e.path, folder) { append(&out, e.orig_path) }
	}
	return out[:]
}

// stage_all_unstages reports whether "stage all" would unstage: true when
// nothing is left to stage (every change is already in the index).
stage_all_unstages :: proc(s: git.Status) -> bool {
	for e in s.entries { if git.entry_is_unstaged(e) { return false } }
	return len(s.entries) > 0
}

// stage_all stages every change (untracked files and deletions included), or
// unstages everything when it is all staged already. The pathspec "." covers the
// whole repository because jobs run from its root.
stage_all :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	s, ok := state.views[.Status].source.(git.Status)
	if !ok || len(s.entries) == 0 { return }
	run_job(state, Job{kind = .Stage, view = .Status, dir = state.repo_dir, path = ".", unstage = stage_all_unstages(s)})
}

// activate_selected is the primary action (Space): in the Status pane it stages
// or unstages the selection (like the global `stage` key); in the Branches pane it
// checks out the selected ref (like the global `checkout` key): a local branch is switched
// to, a tag is checked out detached, and a remote branch asks first whether
// to create a local tracking branch.
activate_selected :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	if context_pane(state) == .Status {
		stage_selected(state)
	} else if context_pane(state) == .Stash {
		stash_selected(state, .Apply)
	} else if state.focus == .Branches {
		checkout_selected(state)
	}
}

// checkout_selected checks out the selection of the Branches pane (whatever
// tab it shows): see activate_selected for what each kind of ref does.
checkout_selected :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	v := &state.views[ref_view_id(state)]
	refs, ok := v.source.(git.Ref_List)
	sel := view_selected_src(v)
	if !ok || sel < 0 || sel >= len(refs.refs) { return }
	r := refs.refs[sel]
	base := Job{kind = .Checkout, dir = state.repo_dir}

	switch {
	case ref_view_id(state) == .Tags:
		job := base
		job.mode, job.path, job.key = .Detach, r.full, r.name
		run_job(state, job)
	case !git.ref_is_remote(r):
		if r.current {
			state_set_status(state, "Already on '%s'", r.name)
			return
		}
		job := base
		job.mode, job.path, job.key = .Switch, r.name, r.name
		run_job(state, job)
	case:
		local := local_name(r.name)
		job := base
		locals, _ := state.views[.Local].source.(git.Ref_List)
		if local_branch_exists(locals, local) {
			job.mode, job.path, job.key = .Switch, local, local
			modal_confirm(state, " Switch branch ", fmt.tprintf("A local branch '%s' already exists.\n\nSwitch to it?", local), job)
		} else {
			job.mode, job.path, job.ref = .Track, local, r.name
			body := fmt.tprintf("Create local branch '%s' tracking '%s' and switch to it?", local, r.name)
			modal_confirm(state, " Check out remote branch ", body, job)
		}
	}
}

// local_name strips the remote from "origin/feature/x" -> "feature/x".
local_name :: proc(remote_ref: string) -> string {
	i := strings.index_byte(remote_ref, '/')
	return remote_ref[i + 1:] if i >= 0 else remote_ref
}

local_branch_exists :: proc(refs: git.Ref_List, name: string) -> bool {
	for r in refs.refs {
		if !git.ref_is_remote(r) && strings.has_prefix(r.full, "refs/heads/") && r.name == name { return true }
	}
	return false
}

// ── Commit, push, pull ──────────────────────────────────────────────────────

// open_commit_form shows the commit overlay (Status tab, something staged).
open_commit_form :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	status, ok := state.views[.Status].source.(git.Status)
	if !ok { return }
	staged := false
	for e in status.entries { staged ||= git.entry_is_staged(e) }
	if !staged {
		state_set_status(state, "Nothing staged to commit (stage files with the stage key first)")
		return
	}
	modal_close(state)
	delete(state.status)
	state.status = ""
	state.confirm_modal = Modal{kind = .Commit, title = " Commit "}
	state.confirm_modal.form.body.multiline = true
}

// handle_commit_key edits the commit form. Enter commits; Alt+Enter adds a
// newline to the description; Tab switches field; Esc cancels.
@(private = "file")
handle_commit_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	form := &state.confirm_modal.form
	if ke.key == .Char && ke.char == 'c' && ke.mods == {.Ctrl} { return true }
	if form.busy { return false } // git is running; nothing to edit

	edit := &form.subject if form.field == .Subject else &form.body
	switch {
	case ke.key == .Escape && ke.mods == {}:
		modal_close(state)
	case ke.key == .Enter && ke.mods == {}:
		submit_commit(state)
	case ke.key == .Tab || ke.key == .Back_Tab:
		form.field = .Body if form.field == .Subject else .Subject
	case ke.key == .Down && form.field == .Subject:
		form.field = .Body
	case ke.key == .Up && form.field == .Body && tui.text_edit_cursor_line(edit) == 0:
		form.field = .Subject
	case ke.key == .Enter && ke.mods == {.Alt} && form.field == .Subject:
		form.field = .Body // Alt+Enter in the subject moves on to the description
	case:
		if tui.text_edit_key(edit, ke) {
			delete(form.error)
			form.error = ""
		}
	}
	return false
}

submit_commit :: proc(state: ^App_State) {
	form := &state.confirm_modal.form
	subject := strings.trim_space(tui.text_edit_string(&form.subject, context.temp_allocator))
	if subject == "" {
		delete(form.error)
		form.error = strings.clone("A subject is required")
		form.field = .Subject
		return
	}
	body := strings.trim_space(tui.text_edit_string(&form.body, context.temp_allocator))
	delete(form.error)
	form.error = ""
	form.busy = true
	if !run_job(state, Job{kind = .Commit, dir = state.repo_dir, subject = subject, body = body, amend = form.amend}) {
		form.busy = false // another operation is still running; keep the text and let the user retry
		delete(form.error)
		form.error = strings.clone(fmt.tprintf("Still %s: try again in a moment", MUTATION_ING[state.mutating]))
	}
}

// remote_op pushes or pulls the checked-out branch (Branches / Commits panes).
@(private = "file")
remote_op :: proc(state: ^App_State, kind: Task_Kind) {
	if state.repo != .Ready { return }
	run_job(state, Job{kind = kind, dir = state.repo_dir, strategy = state.cfg.pull_strategy})
}

// move scrolls the focused pane by `delta` rows (saturating).
move :: proc(state: ^App_State, delta: int) {
	if state.focus == .Detail {
		// One step moves the hunk cursor to the next / previous file or hunk
		// header; past the last one (or in text with none) it scrolls a line.
		if (delta == 1 || delta == -1) && detail_step_hunk(state, delta) { return }
		diff_scroll_by(state, clamp(delta, -max(int) / 2, max(int) / 2))
		return
	}
	v := focused_view(state)
	tui.list_step(v.items, &v.list_state, delta)
}

handle_mouse :: proc(state: ^App_State, m: tui.Mouse_Event) {
	if state.show_help || state.confirm_modal.kind != .None || state.filtering { return }
	f := &state.frame
	hit, found := Panel.Status, false
	for p in Panel {
		if tui.rect_contains(f.rects[p], m.x, m.y) {
			hit, found = p, true
			break
		}
	}
	if !found { return }

	switch m.kind {
	case .Down:
		if m.button != .Left { return }
		if hit == .Branches { // a click on a title tab switches it
			for t in Ref_Tab {
				if tui.rect_contains(f.ref_tab_rects[t], m.x, m.y) {
					state.refs_tab = t
					set_focus(state, .Branches)
					return
				}
			}
		}
		set_focus(state, hit)
		if hit != .Detail { click_row(&state.views[pane_view_id(state, hit)], f.inners[hit], m) }
	case .Scroll_Up, .Scroll_Down:
		sign := -1 if m.kind == .Scroll_Up else 1
		if hit == .Detail {
			diff_scroll_by(state, sign * WHEEL_LINES)
		} else {
			scroll_rows(&state.views[pane_view_id(state, hit)], sign)
		}
	case .Up, .Drag, .Move, .Scroll_Left, .Scroll_Right:
	}
}

@(private = "file")
click_row :: proc(v: ^View, inner: tui.Rect, m: tui.Mouse_Event) {
	if !tui.rect_contains(inner, m.x, m.y) { return }
	row := v.list_state.offset + int(m.y - inner.y)
	if row < len(v.items) && v.items[row].kind == .Normal { v.list_state.selected = row }
}

@(private = "file")
scroll_rows :: proc(v: ^View, delta: int) {
	tui.list_step(v.items, &v.list_state, delta)
}

// handle_custom receives results posted by background tasks and takes
// ownership of them.
handle_custom :: proc(state: ^App_State, ce: tui.Custom_Event) {
	res := cast(^Result)ce.data
	defer {
		delete(res.key)
		delete(res.text)
		delete(res.aux)
		delete(res.err)
		free(res)
	}
	finish_activity(state, res.kind, res.view)
	if is_mutation(res.kind) {
		state.mutating = .None
		state.watch = watch_stamp(state.git_dir) // what we just did is not "someone else changed the repo"
	}

	switch res.kind {
	case .None:
	case .Root:
		if res.err != "" {
			state.repo = .Failed
			repo_failed(state, res.err)
			state_set_status(state, "%s", res.err)
			return
		}
		delete(state.repo_error)
		state.repo_error, state.repo_no_git = "", false
		state.repo = .Ready
		delete(state.repo_dir)
		state.repo_dir, res.text = res.text, "" // keep the string; res no longer owns it
		delete(state.git_dir)
		state.git_dir, res.aux = res.aux, ""
		state.watch = watch_stamp(state.git_dir)
		watch_start(state)
	case .List:
		apply_list(state, res)
	case .Detail:
		apply_detail(state, res)
	case .Stage:
		if res.err != "" {
			state_set_status(state, "stage failed: %s", res.err)
			return
		}
		start_list_load(state, .Status)
	case .Commit:
		if res.err != "" {
			if state.confirm_modal.kind == .Commit { // keep the form so the message is not lost
				state.confirm_modal.form.busy = false
				delete(state.confirm_modal.form.error)
				state.confirm_modal.form.error = strings.clone(res.err)
			}
			return
		}
		modal_close(state)
		state_set_status(state, "%s %s", "Amended" if res.amend else "Committed", res.text)
		reload_all(state)
	case .Copy:
		state_set_status(state, "%s", res.text)
		if res.aux != "" { // no local clipboard tool: ask the terminal to do it
			delete(state.pending_osc52)
			state.pending_osc52 = strings.clone(osc52_sequence(res.aux))
		}
	case .Last_Message:
		if res.err != "" {
			state_set_status(state, "%s", res.err)
		} else if state.confirm_modal.kind == .None {
			open_amend_form(state, res.text)
		}
	case .Fetch:
		if res.err != "" {
			modal_message(state, " Fetch failed ", res.err)
		} else {
			state_set_status(state, "%s", res.text)
		}
		reload_all(state) // a partial fetch may still have moved some remote branches
	case .Branch:
		handle_branch_result(state, res)
	case .Stash:
		verb := "applying" if res.stash_op == .Apply else ("popping" if res.stash_op == .Pop else "dropping")
		if res.err != "" {
			modal_message(state, fmt.tprintf(" Stash: %s failed ", verb), res.err)
		} else {
			state_set_status(state, "%s", res.text)
		}
		reload_all(state) // a failed pop may still have changed the working tree
	case .Init:
		if res.err != "" {
			modal_message(state, " git init failed ", res.err)
			return
		}
		state_set_status(state, "Created a repository in %s", state.cwd)
		state.repo = .Unresolved // look again: app_tick resolves it and loads the lists
	case .Discard:
		if res.err != "" {
			modal_message(state, " Discard failed ", res.err)
		} else {
			state_set_status(state, "%s", res.text)
		}
		reload_all(state) // even after a failure: part of it may have been done
	case .Push, .Pull:
		if res.err != "" {
			modal_message(state, " Push failed " if res.kind == .Push else " Pull failed ", res.err)
			return
		}
		state_set_status(state, "%s", res.text)
		reload_all(state)
	case .Checkout:
		if res.err != "" {
			modal_message(state, " Checkout failed ", res.err)
			return
		}
		state_set_status(state, "%s", res.text)
		reload_all(state)
	}
}

apply_list :: proc(state: ^App_State, res: ^Result) {
	v := &state.views[res.view]
	if res.seq != v.list_seq {
		free_payload(&res.payload) // superseded by a newer load
		return
	}
	v.loading = false
	v.force_detail = true // contents may have changed even when the selected key did not
	if res.err != "" {
		v.loaded = true // do not retry in a loop; `r` retries
		state_set_status(state, "%s", res.err)
		free_payload(&res.payload)
		return
	}
	switch &p in res.payload {
	case git.Status:
		set_title(state, p)
		view_set_source(v, p)
	case git.Commit_List:
		v.exhausted = len(p.commits) < v.limit // fewer than asked for: that is all of the history
		view_set_source(v, p)
	case git.Stash_List: view_set_source(v, p)
	case git.Ref_List:
		first_load := !v.loaded
		view_set_source(v, p)
		if first_load { select_current_ref(v, p) }
	case Detail:
		free_payload(&res.payload)
	}
	res.payload = nil // ownership moved into the view
}

// select_current_ref starts a refs list on the checked-out branch.
@(private = "file")
select_current_ref :: proc(v: ^View, refs: git.Ref_List) {
	for r, i in refs.refs {
		if r.current {
			v.list_state.selected = view_row_of_src(v, i)
			return
		}
	}
}

@(private = "file")
apply_detail :: proc(state: ^App_State, res: ^Result) {
	v := &state.views[res.view]
	d, ok := res.payload.(Detail)
	if !ok || res.seq != v.detail_seq {
		free_payload(&res.payload) // stale: the selection moved on
		return
	}
	view_set_detail(v, d.text, d.lines)
	if res.style_gen != style_generation { restyle_detail(v) } // the theme changed while this was loading
	res.payload = nil
}

free_payload :: proc(p: ^Payload) {
	switch &x in p {
	case git.Status: git.status_free(&x)
	case git.Commit_List: git.commit_list_free(&x)
	case git.Stash_List: git.stash_list_free(&x)
	case git.Ref_List: git.ref_list_free(&x)
	case Detail:
		tui.paragraph_lines_free(&x.lines)
		delete(x.text)
	}
	p^ = nil
}

set_title :: proc(state: ^App_State, s: git.Status) {
	delete(state.title)
	sb := strings.builder_make()
	switch {
	case s.branch == "(detached)" && len(s.oid) >= 7 && s.oid != "(initial)":
		fmt.sbprintf(&sb, " gitgud  (detached at %s)", s.oid[:7]) // which commit, not just that HEAD is detached
	case:
		fmt.sbprintf(&sb, " gitgud  %s", s.branch if s.branch != "" else "?")
	}
	if s.ahead > 0 { fmt.sbprintf(&sb, " ↑%d", s.ahead) }
	if s.behind > 0 { fmt.sbprintf(&sb, " ↓%d", s.behind) }
	if len(s.entries) > 0 { strings.write_string(&sb, " *") }
	strings.write_byte(&sb, ' ')
	state.title = strings.to_string(sb)
}

// shutdown_tasks waits for every background task and frees the results they
// posted. Call it before the allocator the tasks use (the debug tracking
// allocator) and the UI's doorbell are torn down: a worker that is still
// running at that point would allocate from freed memory, and its result would
// show up as a leak. A slow git command (a push over a bad connection) makes
// quitting wait for it, which is reported so the pause is not a mystery.
shutdown_tasks :: proc(state: ^App_State) {
	if n := tui.tasks_running(); n > 0 {
		fmt.eprintfln("gitgud: waiting for %d running git operation%s to finish ...", n, "" if n == 1 else "s")
	}
	tui.tasks_wait()
	for ev := tui.next_posted(); ev != nil; ev = tui.next_posted() {
		if ce, ok := ev.(tui.Custom_Event); ok { result_discard(cast(^Result)ce.data) }
	}
	clear(&state.activity)
}

// open_amend_form shows the commit form filled with the last commit's message.
// Whatever is staged will be added to that commit; the message can be changed or left alone.
open_amend_form :: proc(state: ^App_State, message: string) {
	subject, body := git.message_split(message)
	modal_close(state)
	state.confirm_modal = Modal{kind = .Commit, title = " Amend last commit "}
	form := &state.confirm_modal.form
	form.amend = true
	form.body.multiline = true
	tui.text_edit_insert_string(&form.subject, subject)
	tui.text_edit_insert_string(&form.body, body)
	form.field = .Subject
	// Amending rewrites a commit; if it is already on the remote that means a force-push later.
	if st, ok := state.views[.Status].source.(git.Status); ok && st.upstream != "" && st.ahead == 0 {
		form.note = strings.clone(fmt.tprintf("Already on %s: amending rewrites it, so pushing needs a force-push.", st.upstream))
	}
}
