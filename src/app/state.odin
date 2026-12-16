package app

import "core:fmt"
import "core:log"
import "core:strings"

import "../git"
import "../tui"

// Panel tracks which pane has keyboard focus.
Panel :: enum {
	List, // the main list: changes, refs or stashes
	Commits, // Branches tab only: commits of the selected ref
	Detail, // the right-hand diff
}

// Action is what a key binding does; handle_key dispatches on it.
Action :: enum {
	Quit,
	Tab_1,
	Tab_2,
	Tab_3,
	Focus_Next,
	Sub_Prev,
	Sub_Next,
	Up,
	Down,
	Page_Up,
	Page_Down,
	Top,
	Bottom,
	Refresh,
	Stage,
	Activate, // Enter: check out the selected branch / tag
	Confirm, // yes in a confirmation dialog
	Suspend,
	Help,
	Close_Popup,
}

Binding :: tui.Binding(Action)

// Bindings are data: this table drives dispatch and the generated help bar.
// Entries sharing a label+desc are aliases and show once in the help bar.
BINDINGS := []Binding {
	{{key = .Char, char = '1'}, "1-3", "tab", .Tab_1},
	{{key = .Char, char = '2'}, "", "", .Tab_2},
	{{key = .Char, char = '3'}, "", "", .Tab_3},
	{{key = .Tab}, "Tab", "focus", .Focus_Next},
	{{key = .Char, char = '['}, "[ ]", "refs/tags", .Sub_Prev},
	{{key = .Char, char = ']'}, "[ ]", "refs/tags", .Sub_Next},
	{{key = .Char, char = 'j'}, "j/k", "move", .Down},
	{{key = .Down}, "j/k", "move", .Down},
	{{key = .Char, char = 'k'}, "j/k", "move", .Up},
	{{key = .Up}, "j/k", "move", .Up},
	{{key = .Page_Down}, "", "", .Page_Down},
	{{key = .Page_Up}, "", "", .Page_Up},
	{{key = .Char, char = 'g'}, "", "", .Top},
	{{key = .Home}, "", "", .Top},
	{{key = .Char, char = 'G'}, "", "", .Bottom},
	{{key = .End}, "", "", .Bottom},
	{{key = .Enter}, "Enter", "checkout", .Activate},
	{{key = .Char, char = ' '}, "Space", "stage", .Stage},
	{{key = .Char, char = 'r'}, "r", "refresh", .Refresh},
	{{key = .Char, char = '?'}, "?", "help", .Help},
	{{char = 'z', key = .Char, mods = {.Ctrl}}, "", "", .Suspend},
	{{key = .Char, char = 'q'}, "q", "quit", .Quit},
	{{char = 'c', key = .Char, mods = {.Ctrl}}, "", "", .Quit},
}

// POPUP_BINDINGS apply instead of BINDINGS while the help popup is open.
POPUP_BINDINGS := []Binding {
	{{key = .Escape}, "Esc", "close", .Close_Popup},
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
}

// Modal is a centred dialog that takes all keyboard input while open.
Modal :: struct {
	kind:  Modal_Kind,
	title: string, // static
	body:  string, // owned
	job:   Job, // owned strings; spawned on Confirm
}

App_State :: struct {
	tabs:          tui.Tabs,
	tabs_state:    tui.Tabs_State,
	subtabs:       tui.Tabs, // Branches / Tags inside the refs pane
	subtabs_state: tui.Tabs_State,
	views:         [View_Id]View,
	focus:         Panel,
	repo:          Repo_State,
	repo_dir:      string, // owned; the repository top-level directory
	title:         string, // owned; outer frame title (branch, ahead/behind)
	status:        string, // owned; last message, "" when none
	pending:       int, // background tasks in flight (drives the busy indicator)
	next_seq:      int,
	show_help:     bool,
	modal:         Modal,
	want_suspend:  bool, // set by the Suspend action; the loop calls tui.suspend

	// frame holds the geometry of the last rendered frame (from compute_frame).
	// Event handlers use it for mouse hit-testing and page-size scrolling.
	frame:         Frame,
}

TAB_TITLES := []string{"  Status ", " Branches ", " Stash "}
SUBTAB_TITLES := []string{" Branches ", " Tags "}

// app_init builds an empty state; nothing is loaded until app_tick runs, so
// tests and the bench never spawn git.
app_init :: proc() -> App_State {
	state := App_State{tabs = tui.tabs_new(TAB_TITLES), subtabs = tui.tabs_new(SUBTAB_TITLES), focus = .List}
	state.subtabs.style = STYLE_STATUS
	state.subtabs.selected_style = tui.style_bold(tui.style_fg(tui.STYLE_DEFAULT, .Cyan))
	return state
}

app_destroy :: proc(state: ^App_State) {
	for &v in state.views { view_destroy(&v) }
	modal_close(state)
	delete(state.repo_dir)
	delete(state.title)
	delete(state.status)
}

// ── Which view is shown where ────────────────────────────────────────────────

active_tab :: proc(state: ^App_State) -> Tab { return Tab(state.tabs_state.selected) }

// list_view_id is the view in the main (left / top-left) list.
list_view_id :: proc(state: ^App_State) -> View_Id {
	switch active_tab(state) {
	case .Status: return .Status
	case .Branches: return .Tags if state.subtabs_state.selected == int(Ref_Tab.Tags) else .Branches
	case .Stash: return .Stashes
	}
	return .Status
}

// detail_view_id is the view whose selected row the right-hand pane shows.
detail_view_id :: proc(state: ^App_State) -> View_Id {
	if active_tab(state) == .Branches { return .Commits }
	return list_view_id(state)
}

list_view :: proc(state: ^App_State) -> ^View { return &state.views[list_view_id(state)] }
detail_view :: proc(state: ^App_State) -> ^View { return &state.views[detail_view_id(state)] }

// focused_view is the view j/k and the mouse wheel move through.
focused_view :: proc(state: ^App_State) -> ^View {
	if state.focus == .Commits { return &state.views[.Commits] }
	return list_view(state)
}

// fix_focus moves focus off a pane the current tab does not have.
@(private = "file")
fix_focus :: proc(state: ^App_State) {
	if state.focus == .Commits && active_tab(state) != .Branches { state.focus = .List }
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

select_tab :: proc(state: ^App_State, tab: Tab) {
	state.tabs_state.selected = int(tab)
	fix_focus(state)
}

// ── Modal dialogs ────────────────────────────────────────────────────────────

modal_close :: proc(state: ^App_State) {
	delete(state.modal.body)
	job_free(&state.modal.job)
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

begin_task :: proc(state: ^App_State) { state.pending += 1 }

// app_tick runs after every burst of events (and once at startup). It starts
// whatever async work the current state calls for: resolving the repository,
// lazily loading the visible lists, pointing the commit list at the selected
// ref, and requesting the detail of the selected row. Requests are
// coalesced: holding `j` costs one load per burst.
app_tick :: proc(state: ^App_State) {
	switch state.repo {
	case .Unresolved:
		state.repo = .Resolving
		begin_task(state)
		spawn(Job{kind = .Root})
		return
	case .Resolving, .Failed:
		return
	case .Ready:
	}

	lid := list_view_id(state)
	lv := &state.views[lid]
	if !lv.loaded && !lv.loading {
		start_list_load(state, lid)
		return
	}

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
	begin_task(state)
	spawn(Job{kind = .List, view = id, seq = v.list_seq, dir = state.repo_dir, ref = v.list_ref if id == .Commits else ""})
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
	key := view_key(v, sel)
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
	begin_task(state)
	spawn(job)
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
	case tui.Resize_Event:
	}
	return false
}

// key_bindings returns the table that currently receives keys.
key_bindings :: proc(state: ^App_State) -> []Binding {
	switch {
	case state.modal.kind == .Confirm: return CONFIRM_BINDINGS
	case state.modal.kind == .Message: return MESSAGE_BINDINGS
	case state.show_help: return POPUP_BINDINGS
	}
	return BINDINGS
}

// handle_key applies one key press to the state. Returns true to quit.
handle_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	log.debugf("key %v", ke)
	// Raw mode disables SIGINT; Ctrl+C is a normal binding.
	action, ok := tui.binding_find(key_bindings(state), ke)
	if !ok { return false }
	return apply_action(state, action)
}

apply_action :: proc(state: ^App_State, action: Action) -> (quit: bool) {
	switch action {
	case .Quit:
		return true
	case .Tab_1, .Tab_2, .Tab_3:
		select_tab(state, Tab(int(action) - int(Action.Tab_1)))
	case .Focus_Next:
		cycle_focus(state)
	case .Sub_Prev:
		if active_tab(state) == .Branches { tui.tabs_prev(&state.subtabs_state, len(Ref_Tab)) }
	case .Sub_Next:
		if active_tab(state) == .Branches { tui.tabs_next(&state.subtabs_state, len(Ref_Tab)) }
	case .Up:
		move(state, -1)
	case .Down:
		move(state, 1)
	case .Page_Up:
		move(state, -max(state.frame.diff_height - 1, 1) if state.focus == .Detail else -5)
	case .Page_Down:
		move(state, max(state.frame.diff_height - 1, 1) if state.focus == .Detail else 5)
	case .Top:
		move(state, -max(int))
	case .Bottom:
		move(state, max(int))
	case .Refresh:
		refresh(state)
	case .Stage:
		stage_selected(state)
	case .Activate:
		activate_selected(state)
	case .Confirm:
		if state.modal.kind == .Confirm {
			begin_task(state)
			spawn(state.modal.job)
			modal_close(state)
		}
	case .Suspend:
		state.want_suspend = true
	case .Help:
		state.show_help = true
	case .Close_Popup:
		state.show_help = false
		modal_close(state)
	}
	return false
}

@(private = "file")
cycle_focus :: proc(state: ^App_State) {
	if active_tab(state) == .Branches {
		state.focus = Panel((int(state.focus) + 1) % len(Panel))
	} else {
		state.focus = .Detail if state.focus == .List else .List
	}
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
}

// stage_selected stages the selected change, or unstages it when it is
// already fully staged. The list reloads when the job finishes.
stage_selected :: proc(state: ^App_State) {
	if state.repo != .Ready || active_tab(state) != .Status { return }
	v := &state.views[.Status]
	s, ok := v.source.(git.Status)
	if !ok || len(s.entries) == 0 { return }
	e := s.entries[clamp(v.list_state.selected, 0, len(s.entries) - 1)]
	begin_task(state)
	spawn(Job{kind = .Stage, view = .Status, dir = state.repo_dir, path = e.path, unstage = !git.entry_is_unstaged(e)})
}

// activate_selected checks out the selected ref: a local branch is switched
// to, a tag is checked out detached, and a remote branch asks first whether
// to create a local tracking branch.
activate_selected :: proc(state: ^App_State) {
	if state.repo != .Ready || active_tab(state) != .Branches || state.focus != .List { return }
	v := list_view(state)
	refs, ok := v.source.(git.Ref_List)
	if !ok || len(refs.refs) == 0 { return }
	r := refs.refs[clamp(v.list_state.selected, 0, len(refs.refs) - 1)]
	base := Job{kind = .Checkout, dir = state.repo_dir}

	switch {
	case list_view_id(state) == .Tags:
		job := base
		job.mode, job.path, job.key = .Detach, r.full, r.name
		begin_task(state)
		spawn(job)
	case !git.ref_is_remote(r):
		if r.current {
			state_set_status(state, "Already on '%s'", r.name)
			return
		}
		job := base
		job.mode, job.path, job.key = .Switch, r.name, r.name
		begin_task(state)
		spawn(job)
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

// move scrolls the focused pane by `delta` rows (saturating).
move :: proc(state: ^App_State, delta: int) {
	if state.focus == .Detail {
		diff_scroll_by(state, clamp(delta, -max(int) / 2, max(int) / 2))
		return
	}
	v := focused_view(state)
	n := len(v.items)
	v.list_state.selected = clamp(v.list_state.selected + clamp(delta, -n, n), 0, max(n - 1, 0))
}

handle_mouse :: proc(state: ^App_State, m: tui.Mouse_Event) {
	if state.show_help || state.modal.kind != .None { return }
	f := &state.frame
	in_list := tui.rect_contains(f.list_rect, m.x, m.y)
	in_commits := tui.rect_contains(f.commits_rect, m.x, m.y)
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
			state.focus = .List
			click_row(list_view(state), f.list_inner_rect, m)
		case in_commits:
			state.focus = .Commits
			click_row(&state.views[.Commits], f.commits_inner_rect, m)
		case in_detail:
			state.focus = .Detail
		}
	case .Scroll_Up, .Scroll_Down:
		sign := -1 if m.kind == .Scroll_Up else 1
		switch {
		case in_detail:
			diff_scroll_by(state, sign * WHEEL_LINES)
		case in_list:
			scroll_rows(list_view(state), sign)
		case in_commits:
			scroll_rows(&state.views[.Commits], sign)
		}
	case .Up, .Drag, .Move, .Scroll_Left, .Scroll_Right:
	}
}

@(private = "file")
click_row :: proc(v: ^View, inner: tui.Rect, m: tui.Mouse_Event) {
	if !tui.rect_contains(inner, m.x, m.y) { return }
	row := v.list_state.offset + int(m.y - inner.y)
	if row < len(v.items) { v.list_state.selected = row }
}

@(private = "file")
scroll_rows :: proc(v: ^View, delta: int) {
	v.list_state.selected = clamp(v.list_state.selected + delta, 0, max(len(v.items) - 1, 0))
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
	state.pending = max(state.pending - 1, 0)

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
		if r.current { v.list_state.selected = i; return }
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
