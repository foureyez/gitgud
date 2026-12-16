package app

import "../tui"

// The `/` filter: type to keep only the rows of the focused list that contain
// the text (any case). It is per list and stays after Enter; Esc clears it.
// Rows are dropped in view.odin's apply_filter, so everything else (selection,
// detail, the Status tree) works on the filtered rows.

// list_view_of is the list shown for a pane.
list_view_of :: proc(state: ^App_State, p: Panel) -> (id: View_Id, ok: bool) {
	#partial switch p {
	case .Status: return .Status, true
	case .Branches: return ref_view_id(state), true
	case .Commits: return .Commits, true
	case .Stash: return .Stashes, true
	}
	return {}, false
}

// focused_list_filter is the filter text of the list you are looking at ("" if none).
focused_list_filter :: proc(state: ^App_State) -> string {
	id, ok := list_view_of(state, context_pane(state))
	if !ok { return "" }
	return state.views[id].filter
}

// start_filter opens the filter prompt for the focused list.
start_filter :: proc(state: ^App_State) {
	id, ok := list_view_of(state, context_pane(state))
	if !ok { return }
	state.filtering, state.filter_view = true, id
	tui.text_edit_clear(&state.filter_edit)
	tui.text_edit_insert_string(&state.filter_edit, state.views[id].filter) // edit the current filter, if any
}

// clear_filter removes the focused list's filter; it reports whether there was one.
clear_filter :: proc(state: ^App_State) -> bool {
	id, ok := list_view_of(state, context_pane(state))
	if !ok || state.views[id].filter == "" { return false }
	view_set_filter(&state.views[id], "")
	return true
}

// handle_filter_key edits the filter while the prompt is open. The list
// follows every keystroke; Up / Down still move through it.
handle_filter_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	v := &state.views[state.filter_view]
	switch {
	case ke.key == .Char && ke.char == 'c' && ke.mods == {.Ctrl}: return true
	case ke.key == .Enter && ke.mods == {}: state.filtering = false // keep the filter
	case ke.key == .Escape && ke.mods == {}:
		view_set_filter(v, "")
		state.filtering = false
	case ke.key == .Down && ke.mods == {}: apply_action(state, .Down)
	case ke.key == .Up && ke.mods == {}: apply_action(state, .Up)
	case ke.key == .Page_Down: apply_action(state, .Page_Down)
	case ke.key == .Page_Up: apply_action(state, .Page_Up)
	case:
		if tui.text_edit_key(&state.filter_edit, ke) {
			text := tui.text_edit_string(&state.filter_edit, context.temp_allocator)
			view_set_filter(v, text)
		}
	}
	return false
}
