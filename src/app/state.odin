package app

import "core:log"

import "../tui"

// Panel tracks which panel has keyboard focus.
Panel :: enum {
	Files,
	Diff,
}

App_State :: struct {
	tabs:           tui.Tabs,
	files_list:     tui.List,
	diff_spans:     []tui.Span,
	diff_scroll:    u16,
	focus:          Panel,
	status_message: string,
}

TAB_TITLES := []string{"  Status ", " Log ", " Files ", " Stashing "}

// state_init builds the initial state from the Phase 1 mock data.
state_init :: proc() -> App_State {
	state := App_State {
		tabs       = tui.tabs_new(TAB_TITLES),
		files_list = tui.list_new(FILE_ITEMS),
		diff_spans = DIFF_SPANS,
		focus      = .Files,
	}
	// Skip section headers in list navigation by default.
	state.files_list.selected = 1
	return state
}

// handle_key applies one key press to the state. Returns true to quit.
handle_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	log.debugf("key %v", ke)
	switch {
	// Raw mode disables SIGINT, so handle Ctrl+C explicitly.
	case ke.key == .Char && (ke.char == 'q' || (ke.char == 'c' && .Ctrl in ke.mods)):
		return true

	// Tab switching by number.
	case ke.key == .Char && ke.char >= '1' && ke.char <= '4':
		state.tabs.selected = int(ke.char - '1')

	// Switch focus between panels.
	case ke.key == .Tab:
		state.focus = .Diff if state.focus == .Files else .Files

	// Navigate.
	case ke.key == .Char && ke.char == 'j', ke.key == .Down:
		if state.focus == .Files {
			tui.list_move_down(&state.files_list)
		} else {
			state.diff_scroll += 1
		}
	case ke.key == .Char && ke.char == 'k', ke.key == .Up:
		if state.focus == .Files {
			tui.list_move_up(&state.files_list)
		} else if state.diff_scroll > 0 {
			state.diff_scroll -= 1
		}
	}
	return false
}
