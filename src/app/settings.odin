package app

import "core:fmt"
import "core:log"
import "core:strings"

import "../git"
import "../tui"

// Settings that can be changed while the app runs (from the command palette).
// Each settings_apply_* changes the running app immediately; the palette then
// saves the value to the config file with config_save.

// style_generation increases whenever the active theme changes. A detail view
// that a worker coloured with an older generation is recoloured when applied.
style_generation: int

// restyle_detail colours a view's diff again from its saved text (after a theme
// change the spans of the old theme are still in it).
restyle_detail :: proc(v: ^View) {
	if v.detail_text == "" { return }
	shown := v.detail_text[:min(len(v.detail_text), MAX_DETAIL_BYTES)]
	spans := colorize_diff(shown)
	defer delete(spans)
	tui.paragraph_lines_free(&v.detail)
	v.detail = tui.paragraph_index(spans)
}

// settings_apply_theme selects theme `index`. The styles are global, so the
// change itself happens in settings_flush, between frames on the main thread:
// the UI thread is the only writer of S, and nothing else has to be locked.
settings_apply_theme :: proc(state: ^App_State, index: int) {
	state.theme = clamp(index, 0, len(THEMES) - 1)
	state.theme_dirty = true
}

// settings_flush applies what the settings procs asked for: a new theme
// (global styles, the colours baked into list rows and diffs) and the
// terminal's background / colour depth. The main loop calls it before each frame.
settings_flush :: proc(state: ^App_State, term: ^tui.Terminal) {
	if state.theme_dirty {
		state.theme_dirty = false
		theme_apply(&THEMES[state.theme])
		style_generation += 1
		restyle_views(state)
		state.term_dirty = true
	}
	if state.term_dirty && term != nil { terminal_settings(term, state) }
	if state.pending_osc52 != "" { // a clipboard write for the terminal
		if term != nil { tui.write_raw(state.pending_osc52) }
		delete(state.pending_osc52)
		state.pending_osc52 = ""
	}
}

// restyle_views rebuilds every list row and recolours every diff, because both
// carry the styles they were built with.
restyle_views :: proc(state: ^App_State) {
	for &v in state.views {
		view_rebuild(&v)
		restyle_detail(&v)
	}
}

settings_apply_colors :: proc(state: ^App_State, mode: Color_Mode) {
	state.colors = mode
	state.term_dirty = true
}

settings_apply_status_view :: proc(state: ^App_State, tree: bool) {
	v := &state.views[.Status]
	v.tree = tree
	view_rebuild(v)
}

settings_apply_left_width :: proc(state: ^App_State, percent: int) {
	state.left_width = clamp(percent, 15, 85)
}

// terminal_settings pushes the theme and colour depth to the terminal. The
// main loop calls it when state.term_dirty is set.
terminal_settings :: proc(term: ^tui.Terminal, state: ^App_State) {
	depth: tui.Color_Depth
	switch state.colors {
	case .Auto: depth = tui.color_depth_detect()
	case .True_Color: depth = .True_Color
	case .Ansi256: depth = .Ansi256
	case .Ansi16: depth = .Ansi16
	}
	tui.terminal_set_color_depth(term, depth)
	tui.terminal_set_base(term, theme_base(&THEMES[state.theme]))
	state.term_dirty = false
}

// ── Names used by the palette and the config file ────────────────────────────

color_mode_name :: proc(m: Color_Mode) -> string {
	switch m {
	case .Auto: return "auto"
	case .True_Color: return "truecolor"
	case .Ansi256: return "256"
	case .Ansi16: return "16"
	}
	return "auto"
}

pull_strategy_name :: proc(s: git.Pull_Strategy) -> string {
	switch s {
	case .FF_Only: return "ff-only"
	case .Merge: return "merge"
	case .Rebase: return "rebase"
	}
	return "ff-only"
}

log_level_name :: proc(enabled: bool, level: log.Level) -> string {
	if !enabled { return "off" }
	switch level {
	case .Debug: return "debug"
	case .Info: return "info"
	case .Warning: return "warn"
	case .Error: return "error"
	case .Fatal: return "error"
	}
	return "info"
}

// ── Shortcuts ────────────────────────────────────────────────────────────────

// shortcut_is_protected: actions the user must always keep a key for, or they
// could lock themselves out of the app (quit) or out of this very editor.
shortcut_is_protected :: proc(a: Action) -> bool {
	return a == .Quit || a == .Palette
}

// keymap_reload rebuilds the key table from the saved overrides, so a changed
// shortcut works at once (the status-bar hints and the `?` popup follow).
keymap_reload :: proc(state: ^App_State) {
	keymap_destroy(&state.keymap)
	state.keymap = keymap_build(state.key_override, state.key_has)
	for w in state.keymap.warnings { log.warnf("config: %s", w) }
}

@(private = "file")
override_set :: proc(state: ^App_State, a: Action, spec: string) {
	delete(state.key_override[a])
	state.key_override[a] = strings.clone(spec)
	state.key_has[a] = true
}

@(private = "file")
override_clear :: proc(state: ^App_State, a: Action) {
	delete(state.key_override[a])
	state.key_override[a] = ""
	state.key_has[a] = false
}

@(private = "file")
keys_without :: proc(keys: []tui.Key_Event, drop: tui.Key_Event) -> []tui.Key_Event {
	out := make([dynamic]tui.Key_Event, context.temp_allocator)
	for k in keys { if k != drop { append(&out, k) } }
	return out[:]
}

@(private = "file")
keys_contain :: proc(keys: []tui.Key_Event, ke: tui.Key_Event) -> bool {
	for k in keys { if k == ke { return true } }
	return false
}

// shortcut_assign binds `ke` to action `a`: it replaces the action's keys, or
// with `add` is one more of them. A key that another action already uses is
// taken away from it (so nothing is bound twice and no warnings are needed);
// the change is saved to the config file. Returns a one-line message and
// whether anything changed.
shortcut_assign :: proc(state: ^App_State, a: Action, ke: tui.Key_Event, add: bool) -> (message: string, ok: bool) {
	if KEY_INFO[a].name == "" || ke.key == .None { return "That key cannot be used", false }

	edits := make([dynamic]Config_Edit, context.temp_allocator)
	moved_from := ""
	for b in Action {
		if b == a || KEY_INFO[b].name == "" || !keys_contain(state.keymap.keys[b], ke) { continue }
		rest := keys_without(state.keymap.keys[b], ke)
		if len(rest) == 0 && shortcut_is_protected(b) {
			return fmt.tprintf("%s is the only shortcut for '%s'; give it another one first", key_display(ke), KEY_INFO[b].name), false
		}
		append(&edits, Config_Edit{name = fmt.tprintf("key.%s", KEY_INFO[b].name), value = key_list_spec(rest)})
		moved_from = KEY_INFO[b].name
	}

	mine := make([dynamic]tui.Key_Event, context.temp_allocator)
	if add {
		append(&mine, ..state.keymap.keys[a])
		if !keys_contain(mine[:], ke) { append(&mine, ke) }
	} else {
		append(&mine, ke)
	}
	append(&edits, Config_Edit{name = fmt.tprintf("key.%s", KEY_INFO[a].name), value = key_list_spec(mine[:])})

	if err := config_save(edits[:], state.config_path); err != "" { return err, false }
	for e in edits {
		b, _ := action_by_name(e.name[len("key."):])
		override_set(state, b, e.value)
	}
	keymap_reload(state)

	message = fmt.tprintf("%s: %s", KEY_INFO[a].name, key_display(ke))
	if moved_from != "" { message = fmt.tprintf("%s (taken from '%s')", message, moved_from) }
	return message, true
}

// shortcut_reset puts an action's keys back to their defaults (the setting is
// removed from the config file).
shortcut_reset :: proc(state: ^App_State, a: Action) -> (message: string, ok: bool) {
	if err := config_save({{name = fmt.tprintf("key.%s", KEY_INFO[a].name), remove = true}}, state.config_path); err != "" { return err, false }
	override_clear(state, a)
	keymap_reload(state)
	return fmt.tprintf("%s: back to the default (%s)", KEY_INFO[a].name, KEY_INFO[a].keys), true
}

// shortcut_unbind removes every key of an action.
shortcut_unbind :: proc(state: ^App_State, a: Action) -> (message: string, ok: bool) {
	if shortcut_is_protected(a) { return fmt.tprintf("'%s' must keep a shortcut", KEY_INFO[a].name), false }
	if err := config_save({{name = fmt.tprintf("key.%s", KEY_INFO[a].name), value = "none"}}, state.config_path); err != "" { return err, false }
	override_set(state, a, "none")
	keymap_reload(state)
	return fmt.tprintf("%s: no shortcut", KEY_INFO[a].name), true
}
