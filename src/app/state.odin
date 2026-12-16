package app

import "core:fmt"
import "core:log"
import "core:strings"

import "../git"
import "../tui"

// Panel tracks which pane has keyboard focus.
Panel :: enum {
	List, // the upper list: changes (Status) or refs (Branches)
	Lower, // the lower list: stashes (Status) or the selected ref's commits (Branches)
	Detail, // the right-hand diff
}

// Action is what a key binding does; handle_key dispatches on it.
Action :: enum {
	Quit,
	Tab_1, // go to the first / second top-level tab
	Tab_2,
	Pane_Next, // toggle focus between the upper and lower list (the diff is reached with Enter)
	Pane_Prev,
	Focus_In, // move focus one pane inward (list -> commits -> diff)
	Focus_Out, // and back out
	Sub_Prev,
	Sub_Next,
	Up,
	Down,
	Page_Up,
	Page_Down,
	Top,
	Bottom,
	Refresh,
	Stage_All, // Status: stage everything, or unstage everything when nothing is left unstaged
	Activate, // Space: stage / unstage (Status), check out the selected branch / tag (Branches)
	Fold, // Status tree: fold the selected folder
	Unfold,
	Commit,
	Push,
	Pull,
	Confirm, // yes in a confirmation dialog
	Suspend,
	Help,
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
}

// Modal is a centred dialog that takes all keyboard input while open.
Modal :: struct {
	kind:  Modal_Kind,
	title: string, // static
	body:  string, // owned
	job:   Job, // owned strings; spawned on Confirm
	form:  Commit_Form, // kind == .Commit
}

App_State :: struct {
	tabs:          tui.Tabs,
	tabs_state:    tui.Tabs_State,
	subtabs:       tui.Tabs, // Branches / Tags inside the refs pane
	subtabs_state: tui.Tabs_State,
	views:         [View_Id]View,
	focus:         Panel,
	stash_focus:   bool, // Status tab: the stash list (not the changes) feeds the diff pane
	repo:          Repo_State,
	repo_dir:      string, // owned; the repository top-level directory
	title:         string, // owned; outer frame title (branch, ahead/behind)
	status:        string, // owned; last message, "" when none
	activity:      [dynamic]Activity, // background jobs in flight (drives the status-bar label)
	next_seq:      int,
	show_help:     bool,
	help_scroll:   int, // first visible row of the help popup
	modal:         Modal,
	keymap:        Keymap,
	pull_strategy: git.Pull_Strategy,
	remote_busy:   bool, // a push / pull is running; a second one waits
	want_suspend:  bool, // set by the Suspend action; the loop calls tui.suspend

	// frame holds the geometry of the last rendered frame (from compute_frame).
	// Event handlers use it for mouse hit-testing and page-size scrolling.
	frame:         Frame,
}

TAB_TITLES := []string{"  Status ", " Branches "}
SUBTAB_TITLES := []string{" Branches ", " Tags "}

// app_init builds an empty state; nothing is loaded until app_tick runs, so
// tests and the bench never spawn git.
app_init :: proc() -> App_State {
	state := App_State{tabs = tui.tabs_new(TAB_TITLES), subtabs = tui.tabs_new(SUBTAB_TITLES), focus = .List}
	state.subtabs.style = STYLE_STATUS
	state.subtabs.selected_style = tui.style_bold(tui.style_fg(tui.STYLE_DEFAULT, .Cyan))
	state.keymap = keymap_build({}, {})
	return state
}

// app_apply_config applies user settings to a freshly created state.
app_apply_config :: proc(state: ^App_State, cfg: ^Config) {
	state.views[.Status].tree = cfg.status_tree
	state.pull_strategy = cfg.pull_strategy

	keymap_destroy(&state.keymap)
	state.keymap = keymap_build(cfg.keys, cfg.key_set)
	for w in cfg.warnings { log.warnf("config: %s", w) }
	for w in state.keymap.warnings { log.warnf("config: %s", w) }
}

app_destroy :: proc(state: ^App_State) {
	for &v in state.views { view_destroy(&v) }
	modal_close(state)
	keymap_destroy(&state.keymap)
	delete(state.activity)
	delete(state.repo_dir)
	delete(state.title)
	delete(state.status)
}

// ── Which view is shown where ────────────────────────────────────────────────

active_tab :: proc(state: ^App_State) -> Tab { return Tab(state.tabs_state.selected) }

// list_view_id is the view in the upper list (top-left).
list_view_id :: proc(state: ^App_State) -> View_Id {
	switch active_tab(state) {
	case .Status: return .Status
	case .Branches: return .Tags if state.subtabs_state.selected == int(Ref_Tab.Tags) else .Branches
	}
	return .Status
}

// lower_view_id is the view in the lower list (bottom-left).
lower_view_id :: proc(state: ^App_State) -> View_Id {
	return .Commits if active_tab(state) == .Branches else .Stashes
}

// detail_view_id is the view whose selected row the right-hand pane shows:
// the commit list on Branches; on Status whichever list was focused last.
detail_view_id :: proc(state: ^App_State) -> View_Id {
	if active_tab(state) == .Branches { return .Commits }
	return .Stashes if state.stash_focus else .Status
}

list_view :: proc(state: ^App_State) -> ^View { return &state.views[list_view_id(state)] }
lower_view :: proc(state: ^App_State) -> ^View { return &state.views[lower_view_id(state)] }
detail_view :: proc(state: ^App_State) -> ^View { return &state.views[detail_view_id(state)] }

// focused_view is the view j/k and the mouse wheel move through.
focused_view :: proc(state: ^App_State) -> ^View {
	if state.focus == .Lower { return lower_view(state) }
	return list_view(state)
}

// set_focus moves focus to a pane. On the Status tab the diff follows
// whichever list (changes or stashes) was focused last.
set_focus :: proc(state: ^App_State, panel: Panel) {
	state.focus = panel
	if active_tab(state) == .Status && panel != .Detail { state.stash_focus = panel == .Lower }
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
	v.detail_scroll = 0
}

diff_max_scroll :: proc(state: ^App_State) -> int {
	return max(len(detail_view(state).detail.lines) - state.frame.diff_height, 0)
}

diff_scroll_by :: proc(state: ^App_State, delta: int) {
	v := detail_view(state)
	v.detail_scroll = clamp(v.detail_scroll + delta, 0, diff_max_scroll(state))
}

// select_tab switches the top-level tab; focus always starts on its main list.
select_tab :: proc(state: ^App_State, tab: Tab) {
	state.tabs_state.selected = int(tab)
	state.stash_focus = false
	state.focus = .List
}

// ── Modal dialogs ────────────────────────────────────────────────────────────

modal_close :: proc(state: ^App_State) {
	delete(state.modal.body)
	job_free(&state.modal.job)
	tui.text_edit_destroy(&state.modal.form.subject)
	tui.text_edit_destroy(&state.modal.form.body)
	delete(state.modal.form.error)
	state.modal = {}
}

modal_message :: proc(state: ^App_State, title, body: string) {
	modal_close(state)
	state.modal = Modal{kind = .Message, title = title, body = strings.clone(body)}
}

modal_confirm :: proc(state: ^App_State, title, body: string, job: Job) {
	modal_close(state)
	state.modal = Modal{kind = .Confirm, title = title, body = strings.clone(body), job = job_clone(job)}
}

// ── Task orchestration ───────────────────────────────────────────────────────

// run_job starts a background job and records it as running activity, so the
// status bar can say what the app is waiting for.
run_job :: proc(state: ^App_State, job: Job) {
	append(&state.activity, Activity{job.kind, job.view})
	spawn(job)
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

	// Both lists of the Status tab are visible at once; Branches shows one
	// refs list whose selection decides the commit list below it.
	lid := list_view_id(state)
	started := false
	load_if_needed :: proc(state: ^App_State, id: View_Id) -> bool {
		v := &state.views[id]
		if v.loaded || v.loading { return false }
		start_list_load(state, id)
		return true
	}
	started = load_if_needed(state, lid)
	if active_tab(state) == .Status { started = load_if_needed(state, .Stashes) || started }
	if started { return }

	lv := &state.views[lid]
	if active_tab(state) == .Branches && lv.loaded { retarget_commits(state, lv) }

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
	v.loading = true
	state.next_seq += 1
	v.list_seq = state.next_seq
	run_job(state, Job{kind = .List, view = id, seq = v.list_seq, dir = state.repo_dir, ref = v.list_ref if id == .Commits else ""})
}

// reload_all refreshes every view that has been loaded (after HEAD moved).
@(private = "file")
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
		job.source = .Untracked if e.kind == .Untracked else .Worktree_Vs_Head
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
	case tui.Paste_Event:
		log.debugf("paste %d bytes", len(e.text))
		if state.modal.kind == .Commit && !state.modal.form.busy {
			form := &state.modal.form
			tui.text_edit_insert_string(&form.subject if form.field == .Subject else &form.body, e.text)
		}
	case tui.Resize_Event:
	}
	return false
}

// key_bindings returns the table that currently receives keys.
key_bindings :: proc(state: ^App_State) -> []Binding {
	switch {
	case state.modal.kind == .Confirm: return CONFIRM_BINDINGS
	case state.modal.kind == .Message: return MESSAGE_BINDINGS
	case state.modal.kind == .Commit: return nil // handled by handle_commit_key
	case state.show_help: return POPUP_BINDINGS
	}
	return state.keymap.bindings
}

// handle_key applies one key press to the state. Returns true to quit.
handle_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	log.debugf("key %v", ke)
	if state.modal.kind == .Commit { return handle_commit_key(state, ke) }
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
	switch action {
	case .Quit:
		return true
	case .Tab_1, .Tab_2:
		select_tab(state, Tab(int(action) - int(Action.Tab_1)))
	case .Pane_Next, .Pane_Prev:
		toggle_list_focus(state)
	case .Focus_In:
		focus_in(state)
	case .Focus_Out:
		focus_out(state)
	case .Sub_Prev:
		switch_list(state, -1)
	case .Sub_Next:
		switch_list(state, 1)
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
		if state.modal.kind == .Confirm {
			run_job(state, state.modal.job)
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

// focus_in moves focus one pane inward. Status: a list -> the diff. Branches:
// refs -> the selected ref's commits (starting at the latest) -> the diff.
@(private = "file")
focus_in :: proc(state: ^App_State) {
	switch state.focus {
	case .List:
		if active_tab(state) != .Branches {
			set_focus(state, .Detail)
		} else if len(list_view(state).items) > 0 {
			set_focus(state, .Lower)
			cv := &state.views[.Commits]
			cv.list_state.selected = tui.list_snap(cv.items, 0) // the latest commit
			cv.list_state.offset = 0
		}
	case .Lower:
		set_focus(state, .Detail)
	case .Detail:
	}
}

@(private = "file")
focus_out :: proc(state: ^App_State) {
	switch state.focus {
	case .Detail:
		lower := active_tab(state) == .Branches || state.stash_focus
		set_focus(state, .Lower if lower else .List)
	case .Lower: set_focus(state, .List)
	case .List:
	}
}

// toggle_list_focus moves focus between the stacked lists on the left. From the
// diff it returns to the upper list. (With two lists, next and previous are the same.)
@(private = "file")
toggle_list_focus :: proc(state: ^App_State) {
	set_focus(state, .Lower if state.focus == .List else .List)
}

// switch_list moves focus between the two lists of the Status tab
// (changes <-> stashes), or flips Branches / Tags on the Branches tab.
@(private = "file")
switch_list :: proc(state: ^App_State, delta: int) {
	switch active_tab(state) {
	case .Branches:
		if delta < 0 { tui.tabs_prev(&state.subtabs_state, len(Ref_Tab)) } else { tui.tabs_next(&state.subtabs_state, len(Ref_Tab)) }
	case .Status:
		set_focus(state, .List if state.focus == .Lower || state.stash_focus else .Lower)
	}
}

// set_folder_folded folds or unfolds the selected Status tree folder.
@(private = "file")
set_folder_folded :: proc(state: ^App_State, fold: bool) {
	if active_tab(state) != .Status || state.focus == .Lower { return }
	v := &state.views[.Status]
	folder := view_selected_folder(v)
	if folder == "" { return }
	if (folder in v.collapsed) != fold { view_toggle_folder(v, folder) }
}

// refresh reloads the focused list and the detail. After a failed
// repository lookup it retries that first.
refresh :: proc(state: ^App_State) {
	if state.repo == .Failed { state.repo = .Unresolved }
	if state.repo != .Ready { return }
	if active_tab(state) == .Branches {
		// Refs can change under us; the commit list follows via app_tick.
		state.views[.Commits].force_detail = true
		if state.views[.Commits].loaded { start_list_load(state, .Commits) }
	}
	id := list_view_id(state)
	state.views[id].force_detail = true
	start_list_load(state, id)
	if active_tab(state) == .Status { // both lists are on screen
		state.views[.Stashes].force_detail = true
		start_list_load(state, .Stashes)
	}
}

// stage_selected stages the selected change, or unstages it when it is
// already fully staged. On a tree folder it applies to everything inside:
// unstage only if nothing below it is unstaged. The list reloads when the
// job finishes.
stage_selected :: proc(state: ^App_State) {
	if state.repo != .Ready || active_tab(state) != .Status { return }
	v := &state.views[.Status]
	s, ok := v.source.(git.Status)
	if !ok || len(s.entries) == 0 { return }

	job := Job{kind = .Stage, view = .Status, dir = state.repo_dir}
	if folder := view_selected_folder(v); folder != "" {
		any_unstaged := false
		for e in s.entries { any_unstaged ||= path_under(e.path, folder) && git.entry_is_unstaged(e) }
		job.path = fmt.tprintf("%s/", folder) // a pathspec: git add / reset cover the whole folder
		job.unstage = !any_unstaged
	} else {
		sel := view_selected_src(v)
		if sel < 0 || sel >= len(s.entries) { return }
		e := s.entries[sel]
		job.path, job.unstage = e.path, !git.entry_is_unstaged(e)
	}
	run_job(state, job)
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
	if state.repo != .Ready || active_tab(state) != .Status { return }
	s, ok := state.views[.Status].source.(git.Status)
	if !ok || len(s.entries) == 0 { return }
	run_job(state, Job{kind = .Stage, view = .Status, dir = state.repo_dir, path = ".", unstage = stage_all_unstages(s)})
}

// activate_selected is the primary action (Space): on the Status tab it stages
// or unstages the selection; on the Branches tab it checks out the selected ref: a local branch is switched
// to, a tag is checked out detached, and a remote branch asks first whether
// to create a local tracking branch.
activate_selected :: proc(state: ^App_State) {
	if state.repo != .Ready { return }
	if active_tab(state) == .Status {
		if state.focus != .Lower { stage_selected(state) } // the stash list has no primary action yet
		return
	}
	if active_tab(state) != .Branches || state.focus != .List { return }
	v := list_view(state)
	refs, ok := v.source.(git.Ref_List)
	sel := view_selected_src(v)
	if !ok || sel < 0 || sel >= len(refs.refs) { return }
	r := refs.refs[sel]
	base := Job{kind = .Checkout, dir = state.repo_dir}

	switch {
	case list_view_id(state) == .Tags:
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
		if local_branch_exists(refs, local) {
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
	if state.repo != .Ready || active_tab(state) != .Status { return }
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
	state.modal = Modal{kind = .Commit, title = " Commit "}
	state.modal.form.body.multiline = true
}

// handle_commit_key edits the commit form. Enter commits; Alt+Enter adds a
// newline to the description; Tab switches field; Esc cancels.
@(private = "file")
handle_commit_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	form := &state.modal.form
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

@(private = "file")
submit_commit :: proc(state: ^App_State) {
	form := &state.modal.form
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
	run_job(state, Job{kind = .Commit, dir = state.repo_dir, subject = subject, body = body})
}

// remote_op pushes or pulls the checked-out branch (Branches tab).
@(private = "file")
remote_op :: proc(state: ^App_State, kind: Task_Kind) {
	if state.repo != .Ready || active_tab(state) != .Branches { return }
	if state.remote_busy {
		state_set_status(state, "A push / pull is already running")
		return
	}
	state.remote_busy = true
	run_job(state, Job{kind = kind, dir = state.repo_dir, strategy = state.pull_strategy})
}

// move scrolls the focused pane by `delta` rows (saturating).
move :: proc(state: ^App_State, delta: int) {
	if state.focus == .Detail {
		diff_scroll_by(state, clamp(delta, -max(int) / 2, max(int) / 2))
		return
	}
	v := focused_view(state)
	tui.list_step(v.items, &v.list_state, delta)
}

handle_mouse :: proc(state: ^App_State, m: tui.Mouse_Event) {
	if state.show_help || state.modal.kind != .None { return }
	f := &state.frame
	in_list := tui.rect_contains(f.list_rect, m.x, m.y)
	in_lower := tui.rect_contains(f.lower_rect, m.x, m.y)
	in_detail := tui.rect_contains(f.detail_rect, m.x, m.y)
	switch m.kind {
	case .Down:
		if m.button != .Left { return }
		tab_i, on_tab := tui.tabs_hit(state.tabs, f.tab_rect, m.x, m.y)
		sub_i, on_sub := tui.tabs_hit(state.subtabs, f.subtab_rect, m.x, m.y)
		switch {
		case on_tab:
			select_tab(state, Tab(clamp(tab_i, 0, len(Tab) - 1)))
		case on_sub && active_tab(state) == .Branches:
			state.subtabs_state.selected = clamp(sub_i, 0, len(Ref_Tab) - 1)
		case in_list:
			set_focus(state, .List)
			click_row(list_view(state), f.list_inner_rect, m)
		case in_lower:
			set_focus(state, .Lower)
			click_row(lower_view(state), f.lower_inner_rect, m)
		case in_detail:
			set_focus(state, .Detail)
		}
	case .Scroll_Up, .Scroll_Down:
		sign := -1 if m.kind == .Scroll_Up else 1
		switch {
		case in_detail:
			diff_scroll_by(state, sign * WHEEL_LINES)
		case in_list:
			scroll_rows(list_view(state), sign)
		case in_lower:
			scroll_rows(lower_view(state), sign)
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
		delete(res.err)
		free(res)
	}
	finish_activity(state, res.kind, res.view)

	switch res.kind {
	case .None:
	case .Root:
		if res.err != "" {
			state.repo = .Failed
			state_set_status(state, "%s", res.err)
			return
		}
		state.repo = .Ready
		delete(state.repo_dir)
		state.repo_dir, res.text = res.text, "" // keep the string; res no longer owns it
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
			if state.modal.kind == .Commit { // keep the form so the message is not lost
				state.modal.form.busy = false
				delete(state.modal.form.error)
				state.modal.form.error = strings.clone(res.err)
			}
			return
		}
		modal_close(state)
		state_set_status(state, "Committed %s", res.text)
		reload_all(state)
	case .Push, .Pull:
		state.remote_busy = false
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

@(private = "file")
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
	case git.Commit_List: view_set_source(v, p)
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
	res.payload = nil
}

@(private = "file")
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

@(private = "file")
set_title :: proc(state: ^App_State, s: git.Status) {
	delete(state.title)
	sb := strings.builder_make()
	fmt.sbprintf(&sb, " gitgud  %s", s.branch if s.branch != "" else "?")
	if s.ahead > 0 { fmt.sbprintf(&sb, " ↑%d", s.ahead) }
	if s.behind > 0 { fmt.sbprintf(&sb, " ↓%d", s.behind) }
	if len(s.entries) > 0 { strings.write_string(&sb, " *") }
	strings.write_byte(&sb, ' ')
	state.title = strings.to_string(sb)
}
