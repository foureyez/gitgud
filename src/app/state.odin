package app

import "core:fmt"
import "core:log"
import "core:strings"

import "../tui"

// Panel tracks which panel has keyboard focus.
Panel :: enum {
	Files,
	Diff,
}

// Action is what a key binding does; handle_key dispatches on it.
Action :: enum {
	Quit,
	Tab_1,
	Tab_2,
	Tab_3,
	Tab_4,
	Focus_Next,
	Up,
	Down,
	Page_Up,
	Page_Down,
	Top,
	Bottom,
	Refresh,
	Suspend,
	Help,
	Close_Popup,
}

Binding :: tui.Binding(Action)

// Bindings are data: this table drives dispatch and the generated help bar.
// Entries sharing a label+desc are aliases and show once in the help bar.
BINDINGS := []Binding {
	{{key = .Char, char = '1'}, "1-4", "tab", .Tab_1},
	{{key = .Char, char = '2'}, "", "", .Tab_2},
	{{key = .Char, char = '3'}, "", "", .Tab_3},
	{{key = .Char, char = '4'}, "", "", .Tab_4},
	{{key = .Tab}, "Tab", "focus", .Focus_Next},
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

WHEEL_LINES :: 3

App_State :: struct {
	tabs:        tui.Tabs,
	tabs_state:  tui.Tabs_State,
	files_list:  tui.List,
	files_state: tui.List_State,
	diff:        tui.Paragraph_Lines,
	diff_scroll: int,
	focus:       Panel,
	status:      string, // owned; "" when none
	busy:        bool, // a background task is running
	show_help:   bool,
	want_suspend: bool, // set by the Suspend action; the loop calls tui.suspend

	// frame holds the geometry of the last rendered frame (from compute_frame).
	// Event handlers use it for mouse hit-testing and page-size scrolling.
	frame: Frame,
}

TAB_TITLES := []string{"  Status ", " Log ", " Files ", " Stashing "}

// state_init builds the initial state from the Phase 1 mock data.
app_init :: proc() -> App_State {
	state := App_State {
		tabs       = tui.tabs_new(TAB_TITLES),
		files_list = tui.list_new(FILE_ITEMS),
		focus      = .Files,
	}
	state_set_diff(&state, DIFF_SPANS)
	// Skip section headers in list navigation by default.
	state.files_state.selected = 1
	return state
}

app_destroy :: proc(state: ^App_State) {
	tui.paragraph_lines_free(&state.diff)
	delete(state.status)
}

// state_set_diff replaces the diff content, indexing it once so per-frame
// rendering and scroll limits are O(visible rows).
state_set_diff :: proc(state: ^App_State, spans: []tui.Span) {
	tui.paragraph_lines_free(&state.diff)
	state.diff = tui.paragraph_index(spans)
	state.diff_scroll = 0
}

state_set_status :: proc(state: ^App_State, format: string, args: ..any) {
	delete(state.status)
	state.status = fmt.aprintf(format, ..args)
}

diff_max_scroll :: proc(state: ^App_State) -> int {
	return max(len(state.diff.lines) - state.frame.diff_height, 0)
}

diff_scroll_by :: proc(state: ^App_State, delta: int) {
	state.diff_scroll = clamp(state.diff_scroll + delta, 0, diff_max_scroll(state))
}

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

// handle_key applies one key press to the state. Returns true to quit.
handle_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	log.debugf("key %v", ke)
	// Raw mode disables SIGINT; Ctrl+C is a normal binding.
	table := POPUP_BINDINGS if state.show_help else BINDINGS
	action, ok := tui.binding_find(table, ke)
	if !ok { return false }
	return apply_action(state, action)
}

apply_action :: proc(state: ^App_State, action: Action) -> (quit: bool) {
	switch action {
	case .Quit:
		return true
	case .Tab_1, .Tab_2, .Tab_3, .Tab_4:
		state.tabs_state.selected = int(action) - int(Action.Tab_1)
	case .Focus_Next:
		state.focus = .Diff if state.focus == .Files else .Files
	case .Up:
		move(state, -1)
	case .Down:
		move(state, 1)
	case .Page_Up:
		move(state, -max(state.frame.diff_height - 1, 1) if state.focus == .Diff else -5)
	case .Page_Down:
		move(state, max(state.frame.diff_height - 1, 1) if state.focus == .Diff else 5)
	case .Top:
		move(state, -max(int))
	case .Bottom:
		move(state, max(int))
	case .Refresh:
		if !state.busy {
			state.busy = true
			git_spawn(.Git_Status, "status", "--porcelain=v1", "--branch")
		}
	case .Suspend:
		state.want_suspend = true
	case .Help:
		state.show_help = true
	case .Close_Popup:
		state.show_help = false
	}
	return false
}

// move scrolls the focused panel by `delta` rows (saturating).
move :: proc(state: ^App_State, delta: int) {
	if state.focus == .Diff {
		diff_scroll_by(state, clamp(delta, -max(int) / 2, max(int) / 2))
		return
	}
	n := len(state.files_list.items)
	state.files_state.selected = clamp(state.files_state.selected + clamp(delta, -n, n), 0, max(n - 1, 0))
}

handle_mouse :: proc(state: ^App_State, m: tui.Mouse_Event) {
	if state.show_help { return }
	in_files := tui.rect_contains(state.frame.files_rect, m.x, m.y)
	in_diff := tui.rect_contains(state.frame.diff_rect, m.x, m.y)
	switch m.kind {
	case .Down:
		if m.button != .Left { return }
		if i, ok := tui.tabs_hit(state.tabs, state.frame.tab_rect, m.x, m.y); ok {
			state.tabs_state.selected = i
		} else if in_files {
			state.focus = .Files
			if tui.rect_contains(state.frame.files_inner_rect, m.x, m.y) {
				row := state.files_state.offset + int(m.y - state.frame.files_inner_rect.y)
				if row < len(state.files_list.items) { state.files_state.selected = row }
			}
		} else if in_diff {
			state.focus = .Diff
		}
	case .Scroll_Up, .Scroll_Down:
		sign := -1 if m.kind == .Scroll_Up else 1
		if in_diff {
			diff_scroll_by(state, sign * WHEEL_LINES)
		} else if in_files {
			state.files_state.selected = clamp(
				state.files_state.selected + sign,
				0,
				max(len(state.files_list.items) - 1, 0),
			)
		}
	case .Up, .Drag, .Move, .Scroll_Left, .Scroll_Right:
	}
}

// handle_custom receives results posted by background tasks.
handle_custom :: proc(state: ^App_State, ce: tui.Custom_Event) {
	switch Task_Kind(ce.kind) {
	case .Git_Status:
		state.busy = false
		res := cast(^Git_Result)ce.data
		defer git_result_free(res)
		if !res.ok {
			state_set_status(state, "git status failed: %s", strings.trim_space(res.stderr))
			return
		}
		changed := 0
		branch := ""
		rest := res.stdout // the iterator advances its input; keep res intact for free
		for line in strings.split_lines_iterator(&rest) {
			if strings.has_prefix(line, "## ") {
				branch = line[3:]
			} else if line != "" {
				changed += 1
			}
		}
		state_set_status(state, "%s: %d changed file(s)", branch, changed)
	case .None:
	}
}
