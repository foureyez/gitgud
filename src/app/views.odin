package app

import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:mem/virtual"
import "core:strings"
import "core:time"

import "../git"
import "../tui"

// Ref_Tab is the tab shown in the Branches pane, as in lazygit.
Ref_Tab :: enum {
	Local,
	Remote,
	Tags,
}

// View_Id names one data view. Each owns a list, its selection and a detail.
View_Id :: enum {
	Status,
	Local, // local branches
	Remote,
	Tags,
	Commits, // commits reachable from the ref selected in Branches / Tags
	Stashes,
}

LIST_TITLES := [View_Id]string {
	.Status   = " Changes ",
	.Local    = " Refs ",
	.Remote   = " Refs ",
	.Tags     = " Refs ",
	.Commits  = " Commits ",
	.Stashes  = " Stashes ",
}

DETAIL_TITLES := [View_Id]string {
	.Status   = " Diff ",
	.Local    = " Commit ",
	.Remote   = " Commit ",
	.Tags     = " Commit ",
	.Commits  = " Commit ",
	.Stashes  = " Stash ",
}

EMPTY_TEXT := [View_Id]string {
	.Status   = "Working tree clean",
	.Local    = "No local branches",
	.Remote   = "No remote branches",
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
	items:          []tui.List_Item, // the rows: source entries plus any section headers
	src:            []int, // row -> source index (-1 for headers / folders); nil = identity
	folders:        []string, // row -> folder path for tree folder rows, "" otherwise; nil = none
	tree:           bool, // Status: group changes by folder
	collapsed:      map[string]struct{}, // Status tree: folded folder paths (owned keys)
	arena:          virtual.Arena, // row text built with fmt
	arena_ready:    bool,
	list_state:     tui.List_State,
	loaded:         bool, // the list was loaded at least once
	loading:        bool, // a list load is in flight
	list_seq:       int, // newest requested list load; older results are dropped
	list_ref:       string, // owned; Commits only: the ref whose log this view shows
	filter:         string, // owned; only rows containing this text (any case) are listed
	limit:          int, // Commits only: how many commits are requested (grows as you scroll down)
	exhausted:      bool, // Commits only: the log has no more commits than were loaded

	detail:         tui.Paragraph_Lines,
	detail_text:    string, // owned; the detail's spans slice into it
	detail_scroll:  int,
	detail_hunk:    int, // 1 + the landmark row (file / hunk header) j/k parked on; 0 = none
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
	delete(v.filter)
	for k in v.collapsed { delete(k) }
	delete(v.collapsed)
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
	delete(v.src)
	v.src = nil
	delete(v.folders)
	v.folders = nil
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
	if v.reset_scroll { v.detail_scroll, v.detail_hunk, v.reset_scroll = 0, 0, false }
	// A reload of the same diff keeps the hunk if that row is still a landmark.
	if v.detail_hunk > 0 && (v.detail_hunk > len(lines.lines) || !detail_is_stop(lines.lines, v.detail_hunk - 1)) { v.detail_hunk = 0 }
}

// view_reset empties the view (list, detail, selection) as if never loaded.
view_reset :: proc(v: ^View) {
	delete(v.filter)
	v.filter = ""
	view_free_source(v)
	view_free_detail(v)
	delete(v.detail_key)
	v.detail_key = ""
	v.list_state = {}
	v.detail_scroll, v.detail_hunk = 0, 0
	v.loaded = false
	v.limit, v.exhausted = 0, false
}

view_len :: proc(v: ^View) -> int { return len(v.items) }

// view_src maps a list row to its index in the source data (-1 for headers).
view_src :: proc(v: ^View, row: int) -> int {
	if row < 0 || row >= len(v.items) { return -1 }
	if v.src == nil { return row }
	return v.src[row]
}

// view_row_of_src is the inverse of view_src.
view_row_of_src :: proc(v: ^View, src: int) -> int {
	if v.src == nil { return src }
	for s, row in v.src { if s == src { return row } }
	return -1
}

// view_folder is the folder path of a tree folder row ("" for any other row).
view_folder :: proc(v: ^View, row: int) -> string {
	if v.folders == nil || row < 0 || row >= len(v.folders) { return "" }
	return v.folders[row]
}

view_selected_folder :: proc(v: ^View) -> string { return view_folder(v, v.list_state.selected) }

// view_toggle_folder folds or unfolds a tree folder and rebuilds the rows.
view_toggle_folder :: proc(v: ^View, path: string) {
	if path in v.collapsed {
		key, _ := delete_key(&v.collapsed, path)
		delete(key)
	} else {
		if v.collapsed == nil { v.collapsed = make(map[string]struct{}) }
		v.collapsed[strings.clone(path)] = {}
	}
	view_rebuild(v)
}

// view_selected_src is the source index of the selected row (-1 if none).
view_selected_src :: proc(v: ^View) -> int { return view_src(v, v.list_state.selected) }

// view_key is the stable identity of row `i`, used to keep the selection
// across reloads and to detect when the detail must be re-requested.
view_key :: proc(v: ^View, row: int, allocator := context.temp_allocator) -> string {
	if folder := view_folder(v, row); folder != "" { return fmt.aprintf("dir|%s", folder, allocator = allocator) }
	i := view_src(v, row)
	if i < 0 { return "" }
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
	v.source = src
	v.loaded = true
	rebuild_rows(v, prev_key)
}

// view_rebuild rebuilds the rows from the current source (after a display
// option such as a folded folder changed), keeping the selection.
view_rebuild :: proc(v: ^View) {
	prev_key := strings.clone(view_key(v, v.list_state.selected), context.temp_allocator)
	rebuild_rows(v, prev_key)
}

@(private = "file")
rebuild_rows :: proc(v: ^View, prev_key: string) {
	if !v.arena_ready {
		_ = virtual.arena_init_growing(&v.arena)
		v.arena_ready = true
	}
	virtual.arena_free_all(&v.arena)
	delete(v.items)
	delete(v.src)
	delete(v.folders)
	v.items, v.src, v.folders = nil, nil, nil
	build_rows(v)
	apply_filter(v)

	v.list_state.selected = tui.list_snap(v.items, v.list_state.selected)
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
		if v.tree {
			build_status_tree(v, s, alloc)
			return
		}
		v.items = make([]tui.List_Item, len(s.entries))
		for e, i in s.entries {
			text: string
			if e.kind == .Renamed {
				text = fmt.aprintf("%c%c %s → %s", e.x, e.y, printable(e.orig_path, alloc), printable(e.path, alloc), allocator = alloc)
			} else {
				text = fmt.aprintf("%c%c %s", e.x, e.y, printable(e.path, alloc), allocator = alloc)
			}
			v.items[i] = {text = text, style = status_style(e)}
		}
	case git.Commit_List:
		v.items = make([]tui.List_Item, len(s.commits))
		for c, i in s.commits {
			text := fmt.aprintf("%s %-4s %s", git.commit_short(c), age_string(now - c.time), printable(c.subject, alloc), allocator = alloc)
			v.items[i] = {text = text, style = S.commit_row if c.refs != "" else tui.STYLE_DEFAULT}
		}
	case git.Stash_List:
		v.items = make([]tui.List_Item, len(s.stashes))
		for st, i in s.stashes {
			text := fmt.aprintf("%s %-4s %s", st.ref, age_string(now - st.time), printable(st.message, alloc), allocator = alloc)
			v.items[i] = {text = text, style = tui.STYLE_DEFAULT}
		}
	case git.Ref_List:
		build_ref_rows(v, s, alloc)
	}
}

// build_ref_rows lists branches or tags: local branches get a marker column
// ("* " for the checked-out one) and their upstream state, remote branches are
// shown in their own colour, tags are plain names.
// track_arrows is how far a branch is from its upstream: " ↑1" (commits to push),
// " ↓2" (commits to pull), " ↑1 ↓2" (both) or " gone" (the upstream was deleted).
// Nothing for a branch that is in sync or has no upstream. Temp-allocated.
track_arrows :: proc(r: git.Ref) -> string {
	if r.gone { return " gone" }
	sb := strings.builder_make(context.temp_allocator)
	if r.ahead > 0 { fmt.sbprintf(&sb, " ↑%d", r.ahead) }
	if r.behind > 0 { fmt.sbprintf(&sb, " ↓%d", r.behind) }
	return strings.to_string(sb)
}

@(private = "file")
build_ref_rows :: proc(v: ^View, s: git.Ref_List, alloc: runtime.Allocator) {
	v.items = make([]tui.List_Item, len(s.refs))
	for r, i in s.refs {
		switch {
		case git.ref_is_remote(r):
			v.items[i] = {text = printable(r.name, alloc), style = S.remote}
		case strings.has_prefix(r.full, "refs/heads/"):
			text := fmt.aprintf("%s%s%s", "* " if r.current else "  ", printable(r.name, alloc), track_arrows(r), allocator = alloc)
			v.items[i] = {text = text, style = S.branch_current if r.current else tui.STYLE_DEFAULT}
		case:
			v.items[i] = {text = printable(r.name, alloc), style = tui.STYLE_DEFAULT}
		}
	}
}

@(private = "file")
status_style :: proc(e: git.Entry) -> tui.Style {
	switch {
	case e.kind == .Unmerged: return S.conflict
	case e.kind == .Untracked: return S.untracked
	case git.entry_is_unstaged(e): return S.changed
	}
	return S.staged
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

// ── Status as a folder tree ─────────────────────────────────────────────────

@(private = "file")
Folder_Info :: struct {
	count:    int, // changed files below the folder
	unstaged: bool, // any of them has unstaged (or untracked) changes
}

@(private = "file")
INDENT_SPACES := "                                                                "

@(private = "file")
indent_for :: proc(depth: int) -> string { return INDENT_SPACES[:min(depth * 2, len(INDENT_SPACES))] }

// path_less orders entries folders-first, then alphabetically, component by
// component, so each folder's rows are contiguous.
@(private = "file")
path_less :: proc(i, j: int, data: rawptr) -> bool {
	s := (^git.Status)(data)
	a, b := s.entries[i].path, s.entries[j].path
	for {
		as, bs := next_component(a), next_component(b)
		if as.name != bs.name {
			if as.is_dir != bs.is_dir { return as.is_dir } // folders before files
			return as.name < bs.name
		}
		if !as.is_dir || !bs.is_dir { return len(a) < len(b) }
		a, b = a[len(as.name) + 1:], b[len(bs.name) + 1:]
	}
}

@(private = "file")
Component :: struct {
	name:   string,
	is_dir: bool, // more path follows
}

@(private = "file")
next_component :: proc(p: string) -> Component {
	if i := strings.index_byte(p, '/'); i >= 0 { return {p[:i], true} }
	return {p, false}
}

@(private = "file")
build_status_tree :: proc(v: ^View, s: git.Status, alloc: runtime.Allocator) {
	order := make([]int, len(s.entries), context.temp_allocator)
	for i in 0 ..< len(order) { order[i] = i }
	s_copy := s
	slice.sort_by_with_data(order, path_less, &s_copy)

	// Per-folder totals (keys slice into the entry paths).
	info := make(map[string]Folder_Info, 64, context.temp_allocator)
	for e in s.entries {
		for j in 0 ..< len(e.path) {
			if e.path[j] != '/' { continue }
			fi := info[e.path[:j]]
			fi.count += 1
			fi.unstaged ||= git.entry_is_unstaged(e)
			info[e.path[:j]] = fi
		}
	}

	items := make([dynamic]tui.List_Item, 0, len(s.entries) * 2)
	src := make([dynamic]int, 0, len(s.entries) * 2)
	folders := make([dynamic]string, 0, len(s.entries) * 2)

	prev := ""
	for idx in order {
		e := s.entries[idx]
		p := e.path
		depth := 0
		hidden := false
		for j in 0 ..< len(p) {
			if p[j] != '/' { continue }
			dir := p[:j]
			shared := len(prev) > j && prev[j] == '/' && prev[:j] == dir
			folded := dir in v.collapsed && v.filter == "" // a filter shows every match, folded or not
			if !shared {
				name := dir[strings.last_index_byte(dir, '/') + 1:]
				fi := info[dir]
				text := fmt.aprintf(
					"   %s%s %s/ (%d)",
					indent_for(depth),
					"▸" if folded else "▾",
					name,
					fi.count,
					allocator = alloc,
				)
				append(&items, tui.List_Item{text = text, style = S.changed if fi.unstaged else S.staged})
				append(&src, -1)
				append(&folders, dir)
			}
			if folded {
				hidden = true
				break
			}
			depth += 1
		}
		prev = p
		if hidden { continue }

		name := p[strings.last_index_byte(p, '/') + 1:]
		indent := indent_for(depth)
		text: string
		if e.kind == .Renamed {
			text = fmt.aprintf("%c%c %s%s → %s", e.x, e.y, indent, printable(e.orig_path, alloc), printable(name, alloc), allocator = alloc)
		} else {
			text = fmt.aprintf("%c%c %s%s", e.x, e.y, indent, printable(name, alloc), allocator = alloc)
		}
		append(&items, tui.List_Item{text = text, style = status_style(e)})
		append(&src, idx)
		append(&folders, "")
	}
	v.items, v.src, v.folders = items[:], src[:], folders[:]
}

// COMMITS_PAGE is how many commits the Commits pane loads at first and then
// each time you scroll near the end of what it has.
COMMITS_PAGE :: 300

// COMMITS_PREFETCH is how close to the last loaded row the selection must be
// before the next page is requested.
COMMITS_PREFETCH :: 20

// commits_want_more says whether the next page of history should be requested:
// the log is loaded, may have more, and the selection is near its end.
commits_want_more :: proc(v: ^View) -> bool {
	if !v.loaded || v.loading || v.exhausted || len(v.items) == 0 { return false }
	if v.filter != "" { return false } // few rows are listed: that must not page the whole history in
	return v.list_state.selected >= len(v.items) - COMMITS_PREFETCH
}

// printable makes text from the repository safe and visible. Control characters
// would otherwise vanish from the screen (so "new\nline.txt" reads "newline.txt")
// or, worse, be acted on by the terminal: they are shown as their Unicode
// "control picture" instead (ESC is "␛", newline "␊", tab "␉"). Text without
// control characters is returned as it is, without allocating.
printable :: proc(s: string, allocator: runtime.Allocator) -> string {
	needs := false
	for r in s {
		if r < 0x20 || r == 0x7f || (r >= 0x80 && r <= 0x9f) {
			needs = true
			break
		}
	}
	if !needs { return s }
	sb := strings.builder_make(allocator)
	for r in s {
		switch {
		case r < 0x20: strings.write_rune(&sb, 0x2400 + r)
		case r == 0x7f: strings.write_rune(&sb, 0x2421)
		case r >= 0x80 && r <= 0x9f: strings.write_rune(&sb, 0xFFFD) // C1 controls (8-bit CSI ...)
		case: strings.write_rune(&sb, r)
		}
	}
	return strings.to_string(sb)
}

// view_set_filter lists only the rows that contain `text` (any case); "" lists all.
view_set_filter :: proc(v: ^View, text: string) {
	if text == v.filter { return }
	delete(v.filter)
	v.filter = strings.clone(text)
	view_rebuild(v)
}

// filter_text is what a filter is matched against for source item `i`, lowercase.
@(private = "file")
filter_text :: proc(v: ^View, i: int) -> string {
	text: string
	switch &s in v.source {
	case git.Status: text = fmt.tprintf("%s %s", s.entries[i].path, s.entries[i].orig_path)
	case git.Commit_List: text = fmt.tprintf("%s %s %s %s", s.commits[i].hash, s.commits[i].author, s.commits[i].subject, s.commits[i].refs)
	case git.Stash_List: text = fmt.tprintf("%s %s", s.stashes[i].ref, s.stashes[i].message)
	case git.Ref_List: text = s.refs[i].name
	}
	return strings.to_lower(text, context.temp_allocator)
}

// apply_filter drops the rows that do not match v.filter after they were built.
// In the Status tree a folder stays when something under it matches, and folders
// containing a match are shown open (see build_status_tree).
@(private = "file")
apply_filter :: proc(v: ^View) {
	needle := strings.to_lower(strings.trim_space(v.filter), context.temp_allocator)
	if needle == "" { return }
	n := len(v.items)
	keep := make([]bool, n, context.temp_allocator)
	open_dirs := make(map[string]struct{}, 16, context.temp_allocator)
	status, is_status := v.source.(git.Status)
	for row in 0 ..< n {
		i := view_src(v, row)
		if i < 0 || !strings.contains(filter_text(v, i), needle) { continue }
		keep[row] = true
		if is_status { // mark the folders above a match
			path := status.entries[i].path
			for j in 0 ..< len(path) { if path[j] == '/' { open_dirs[path[:j]] = {} } }
		}
	}
	if v.folders != nil {
		for row in 0 ..< n { if v.folders[row] != "" && v.folders[row] in open_dirs { keep[row] = true } }
	}

	items := make([dynamic]tui.List_Item, 0, n)
	src := make([dynamic]int, 0, n)
	folders: [dynamic]string
	if v.folders != nil { folders = make([dynamic]string, 0, n) }
	for row in 0 ..< n {
		if !keep[row] { continue }
		append(&items, v.items[row])
		append(&src, view_src(v, row))
		if v.folders != nil { append(&folders, v.folders[row]) }
	}
	delete(v.items)
	delete(v.src)
	delete(v.folders)
	v.items, v.src = items[:], src[:]
	v.folders = folders[:] if v.folders != nil || len(folders) > 0 else nil
}
