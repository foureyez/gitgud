package app

import "core:fmt"
import "core:mem/virtual"
import "core:strings"
import "core:time"

import "../git"
import "../tui"

// Tab is one of the three top-level tabs.
Tab :: enum {
	Status,
	Branches, // refs (top left), the selected ref's commits (bottom left), commit diff (right)
	Stash,
}

// Ref_Tab is the sub-tab of the refs pane on the Branches tab.
Ref_Tab :: enum {
	Branches, // local branches, then remote branches
	Tags,
}

// View_Id names one data view. Each owns a list, its selection and a detail.
View_Id :: enum {
	Status,
	Branches,
	Tags,
	Commits, // commits reachable from the ref selected in Branches / Tags
	Stashes,
}

LIST_TITLES := [View_Id]string {
	.Status   = " Changes ",
	.Branches = " Refs ",
	.Tags     = " Refs ",
	.Commits  = " Commits ",
	.Stashes  = " Stashes ",
}

DETAIL_TITLES := [View_Id]string {
	.Status   = " Diff ",
	.Branches = " Commit ",
	.Tags     = " Commit ",
	.Commits  = " Commit ",
	.Stashes  = " Stash ",
}

EMPTY_TEXT := [View_Id]string {
	.Status   = "Working tree clean",
	.Branches = "No branches",
	.Tags     = "No tags",
	.Commits  = "No commits",
	.Stashes  = "No stashes",
}

// Source is the parsed git data a view's rows were built from. The view owns
// it; rows only reference it (or the view's string arena).
Source :: union {
	git.Status,
	git.Commit_List,
	git.Stash_List,
	git.Ref_List,
}

// View is the state of one tab: a list of rows (left) and a detail text
// (right) for the selected row. Selection and scroll survive tab switches.
View :: struct {
	source:         Source,
	items:          []tui.List_Item, // parallel to the source entries
	arena:          virtual.Arena, // row text built with fmt
	arena_ready:    bool,
	list_state:     tui.List_State,
	loaded:         bool, // the list was loaded at least once
	loading:        bool, // a list load is in flight
	list_seq:       int, // newest requested list load; older results are dropped
	list_ref:       string, // owned; Commits only: the ref whose log this view shows

	detail:         tui.Paragraph_Lines,
	detail_text:    string, // owned; the detail's spans slice into it
	detail_scroll:  int,
	detail_key:     string, // owned; identity of the last requested detail
	detail_seq:     int, // newest requested detail; older results are dropped
	reset_scroll:   bool, // the next applied detail starts at the top
	force_detail:   bool, // re-request the detail even if the key is unchanged
}

view_destroy :: proc(v: ^View) {
	view_free_source(v)
	view_free_detail(v)
	delete(v.detail_key)
	delete(v.list_ref)
	if v.arena_ready { virtual.arena_destroy(&v.arena) }
}

view_free_source :: proc(v: ^View) {
	switch &s in v.source {
	case git.Status: git.status_free(&s)
	case git.Commit_List: git.commit_list_free(&s)
	case git.Stash_List: git.stash_list_free(&s)
	case git.Ref_List: git.ref_list_free(&s)
	}
	v.source = nil
	delete(v.items)
	v.items = nil
}

view_free_detail :: proc(v: ^View) {
	tui.paragraph_lines_free(&v.detail)
	delete(v.detail_text)
	v.detail_text = ""
}

// view_set_detail replaces the detail with an already indexed one (built on a
// worker thread). Takes ownership of both arguments.
view_set_detail :: proc(v: ^View, text: string, lines: tui.Paragraph_Lines) {
	view_free_detail(v)
	v.detail_text = text
	v.detail = lines
	if v.reset_scroll { v.detail_scroll, v.reset_scroll = 0, false }
}

// view_reset empties the view (list, detail, selection) as if never loaded.
view_reset :: proc(v: ^View) {
	view_free_source(v)
	view_free_detail(v)
	delete(v.detail_key)
	v.detail_key = ""
	v.list_state = {}
	v.detail_scroll = 0
	v.loaded = false
}

view_len :: proc(v: ^View) -> int { return len(v.items) }

// view_key is the stable identity of row `i`, used to keep the selection
// across reloads and to detect when the detail must be re-requested.
view_key :: proc(v: ^View, i: int, allocator := context.temp_allocator) -> string {
	if i < 0 || i >= len(v.items) { return "" }
	switch &s in v.source {
	case git.Status:
		e := s.entries[i]
		return fmt.aprintf("%s|%c%c", e.path, e.x, e.y, allocator = allocator)
	case git.Commit_List: return s.commits[i].hash
	case git.Stash_List: return s.stashes[i].ref
	case git.Ref_List: return s.refs[i].full
	}
	return ""
}

// view_set_source installs freshly loaded git data and rebuilds the rows,
// keeping the selected row when it still exists (matched by key).
view_set_source :: proc(v: ^View, src: Source) {
	prev_key := strings.clone(view_key(v, v.list_state.selected), context.temp_allocator)
	view_free_source(v)
	if !v.arena_ready {
		_ = virtual.arena_init_growing(&v.arena)
		v.arena_ready = true
	}
	virtual.arena_free_all(&v.arena)
	v.source = src
	v.loaded = true
	build_rows(v)

	v.list_state.selected = clamp(v.list_state.selected, 0, max(len(v.items) - 1, 0))
	if prev_key != "" {
		for i in 0 ..< len(v.items) {
			if view_key(v, i) == prev_key {
				v.list_state.selected = i
				break
			}
		}
	}
}

@(private = "file")
build_rows :: proc(v: ^View) {
	alloc := virtual.arena_allocator(&v.arena)
	now := time.now()._nsec / 1e9
	switch &s in v.source {
	case git.Status:
		v.items = make([]tui.List_Item, len(s.entries))
		for e, i in s.entries {
			text: string
			if e.kind == .Renamed {
				text = fmt.aprintf("%c%c %s → %s", e.x, e.y, e.orig_path, e.path, allocator = alloc)
			} else {
				text = fmt.aprintf("%c%c %s", e.x, e.y, e.path, allocator = alloc)
			}
			v.items[i] = {text, status_style(e)}
		}
	case git.Commit_List:
		v.items = make([]tui.List_Item, len(s.commits))
		for c, i in s.commits {
			text := fmt.aprintf("%s %-4s %s", git.commit_short(c), age_string(now - c.time), c.subject, allocator = alloc)
			v.items[i] = {text, STYLE_COMMIT_ROW if c.refs != "" else tui.STYLE_DEFAULT}
		}
	case git.Stash_List:
		v.items = make([]tui.List_Item, len(s.stashes))
		for st, i in s.stashes {
			text := fmt.aprintf("%s %-4s %s", st.ref, age_string(now - st.time), st.message, allocator = alloc)
			v.items[i] = {text, tui.STYLE_DEFAULT}
		}
	case git.Ref_List:
		v.items = make([]tui.List_Item, len(s.refs))
		for r, i in s.refs {
			text := r.name
			style := tui.STYLE_DEFAULT
			switch {
			case git.ref_is_remote(r): style = STYLE_REMOTE
			case r.full != "" && strings.has_prefix(r.full, "refs/heads/"):
				// Local branches get a marker column so names line up.
				text = fmt.aprintf("%s%s %s", "* " if r.current else "  ", r.name, r.track, allocator = alloc)
				style = STYLE_BRANCH_CURRENT if r.current else tui.STYLE_DEFAULT
			}
			v.items[i] = {text, style}
		}
	}
}

@(private = "file")
status_style :: proc(e: git.Entry) -> tui.Style {
	switch {
	case e.kind == .Unmerged: return STYLE_CONFLICT
	case e.kind == .Untracked: return STYLE_UNTRACKED
	case git.entry_is_unstaged(e): return STYLE_CHANGED
	}
	return STYLE_STAGED
}

// age_string formats an age in seconds compactly: "now", "5m", "3h", "2d", "4w", "8mo", "2y".
age_string :: proc(secs: i64) -> string {
	switch {
	case secs < 60: return "now"
	case secs < 3600: return fmt.tprintf("%dm", secs / 60)
	case secs < 86400: return fmt.tprintf("%dh", secs / 3600)
	case secs < 86400 * 7: return fmt.tprintf("%dd", secs / 86400)
	case secs < 86400 * 30: return fmt.tprintf("%dw", secs / (86400 * 7))
	case secs < 86400 * 365: return fmt.tprintf("%dmo", secs / (86400 * 30))
	}
	return fmt.tprintf("%dy", secs / (86400 * 365))
}
