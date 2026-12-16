package app

import "core:fmt"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

import "../tui"

// Key_Info describes one configurable action: its config name
// (`key.<name> = ...`), help text and default keys.
Key_Info :: struct {
	name: string, // "" = not configurable (dialog-only actions)
	desc: string,
	keys: string, // default key list, same syntax as the config file
}

KEY_INFO := #partial [Action]Key_Info {
	.Quit        = {"quit", "quit", "q, ctrl+c"},
	.Pane_1      = {"pane_1", "focus pane 1 (Status)", "1"},
	.Pane_2      = {"pane_2", "focus pane 2 (Branches)", "2"},
	.Pane_3      = {"pane_3", "focus pane 3 (Commits)", "3"},
	.Pane_4      = {"pane_4", "focus pane 4 (Stash)", "4"},
	.Pane_Next   = {"pane_next", "focus the next pane", "tab"},
	.Pane_Prev   = {"pane_prev", "focus the previous pane", "backtab"},
	.Zoom        = {"zoom", "toggle the full-screen diff", "z"},
	.Maximize    = {"maximize", "maximize the focused list (Tab / 1-4 then switch lists, still maximized)", "."},
	.Focus_In    = {"focus_in", "move focus inward (Branches: to its commits, then the diff)", "enter"},
	.Focus_Out   = {"focus_out", "move focus back out (or leave maximize)", "esc"},
	.Sub_Prev    = {"refs_prev", "Branches pane: previous tab (local / remote / tags)", "["},
	.Sub_Next    = {"refs_next", "Branches pane: next tab (local / remote / tags)", "]"},
	.Up          = {"up", "move up", "k, up"},
	.Down        = {"down", "move down", "j, down"},
	.Page_Up     = {"page_up", "page up", "pgup"},
	.Page_Down   = {"page_down", "page down", "pgdn"},
	.Top         = {"top", "jump to top", "g, home"},
	.Bottom      = {"bottom", "jump to bottom", "G, end"},
	.Refresh     = {"refresh", "reload every list", "r"},
	.Init        = {"init", "create a git repository in this folder (offered when there is none)", "i"},
	.Delete      = {"delete", "delete the selected item, asking first: discard changes (Status), drop a stash (Stash)", "d"},
	.Discard     = {"discard", "discard all changes to the selected file or folder (Status pane, asks first)", ""},
	.Filter      = {"filter", "filter the focused list: type to keep only rows containing the text (Enter keeps it, Esc clears it)", "/"},
	.Copy        = {"copy", "copy to the clipboard: commit hash (Commits), branch / tag name (Branches), file path (Status), stash name (Stash)", "y"},
	.Amend       = {"amend", "amend the last commit: edit its message and add what is staged", "A"},
	.Fetch       = {"fetch", "fetch all remotes and forget branches deleted there", "f"},
	.Branch_New  = {"branch_new", "create a branch (from the selected ref in the Branches pane, else from HEAD) and switch to it", "n"},
	.Branch_Delete = {"branch_delete", "delete the selected branch, tag or remote branch (Branches pane, asks first)", ""},
	.Stash_Apply = {"stash_apply", "apply the selected stash, keeping it (Stash pane; Space does this too)", ""},
	.Stash_Pop   = {"stash_pop", "apply the selected stash and drop it (Stash pane, asks first)", "u"},
	.Stash_Drop  = {"stash_drop", "delete the selected stash (Stash pane, asks first)", ""},
	.Stage_All   = {"stage_all", "stage / unstage all changes", "a"},
	.Stage       = {"stage", "stage / unstage the selected change or folder (from any pane)", "s"},
	.Checkout    = {"checkout", "check out the selected branch / tag (from any pane)", "o"},
	.Activate    = {"activate", "stage (Status pane) or check out (Branches pane) the selection here", "space"},
	.Fold        = {"fold", "fold the selected folder (Status tree view)", "left"},
	.Unfold      = {"unfold", "unfold the selected folder (Status tree view)", "right"},
	.Commit      = {"commit", "commit the staged changes (opens the commit form)", "c"},
	.Push        = {"push", "push the checked-out branch", "P"},
	.Pull        = {"pull", "pull into the checked-out branch", "p"},
	.Suspend     = {"suspend", "suspend to the shell", "ctrl+z"},
	.Help        = {"help", "show this help", "?"},
	.Palette     = {"palette", "open the command palette (commands, settings, shortcuts)", "ctrl+p"},
}

// Hint_Group is one entry of the status-bar help: the first key of each
// action joined by `sep` (e.g. "j/k"), plus a description.
Hint_Group :: struct {
	actions: []Action,
	desc:    string,
	sep:     string,
}

// Ordered by importance: the bar is clipped on narrow terminals.
HINT_GROUPS := []Hint_Group {
	{{.Help}, "help", ""},
	{{.Quit}, "quit", ""},
	{{.Palette}, "palette", ""},
	{{.Init}, "git init", ""},
	{{.Pane_1, .Pane_4}, "pane", "-"},
	{{.Down, .Up}, "move", "/"},
	{{.Focus_In}, "open", ""},
	{{.Focus_Out}, "back", ""},
	{{.Activate}, "checkout", ""}, // description follows the pane (see hint_bindings)
	{{.Stage_All}, "stage all", ""},
	{{.Delete}, "discard", ""}, // description follows the pane (see hint_bindings)
	{{.Stash_Pop}, "pop", ""},
	{{.Branch_New}, "new branch", ""}, // only while the Branches pane is focused (see hint_bindings)
	{{.Commit}, "commit", ""},
	{{.Amend}, "amend", ""},
	{{.Push}, "push", ""},
	{{.Pull}, "pull", ""},
	{{.Fetch}, "fetch", ""},
	{{.Filter}, "filter", ""},
	{{.Copy}, "copy", ""}, // description follows the pane (see hint_bindings)
	{{.Fold, .Unfold}, "fold", "/"},
	{{.Sub_Prev, .Sub_Next}, "tab", " "},
	{{.Maximize}, "maximize", ""}, // reads "restore" while maximized (see hint_bindings)
	{{.Zoom}, "zoom", ""},
	{{.Refresh}, "refresh", ""},
}

// Keymap is the key → action table built from the defaults and the config.
Keymap :: struct {
	bindings: []Binding, // dispatch order; first match wins
	keys:     [Action][]tui.Key_Event, // per action, for the help popup
	hints:    []Binding, // status-bar hints (label = configured keys)
	warnings: [dynamic]string, // problems found while building (owned)
}

// keymap_build merges the defaults with the user's overrides. `override[a]`
// is the raw value of `key.<name>` when `has[a]` is set; "none" unbinds. A key
// claimed by an override is skipped when a default would also use it.
keymap_build :: proc(override: [Action]string, has: [Action]bool) -> (km: Keymap) {
	taken := make([dynamic]tui.Key_Event, context.temp_allocator)
	owner := make([dynamic]Action, context.temp_allocator)

	claim :: proc(km: ^Keymap, taken: ^[dynamic]tui.Key_Event, owner: ^[dynamic]Action, a: Action, ke: tui.Key_Event, from_user: bool) {
		for t, i in taken^ {
			if t != ke { continue }
			msg := fmt.aprintf("key '%s' is bound to '%s', so it is not used for '%s'", key_display(ke), KEY_INFO[owner[i]].name, KEY_INFO[a].name)
			append(&km.warnings, msg)
			return
		}
		append(taken, ke)
		append(owner, a)
		km.keys[a] = append_key(km.keys[a], ke)
	}

	// User overrides first so they win conflicts with defaults.
	for pass in 0 ..< 2 {
		for a in Action {
			info := KEY_INFO[a]
			if info.name == "" || has[a] != (pass == 0) { continue }
			spec := override[a] if pass == 0 else info.keys
			keys, ok := keys_parse_list(spec, context.temp_allocator)
			if pass == 0 && !ok {
				append(&km.warnings, fmt.aprintf("key.%s = %s: not a valid key list, using the default", info.name, spec))
				keys, _ = keys_parse_list(info.keys, context.temp_allocator)
			}
			for ke in keys { claim(&km, &taken, &owner, a, ke, pass == 0) }
		}
	}

	bindings := make([dynamic]Binding)
	for a in Action {
		for ke in km.keys[a] { append(&bindings, Binding{key = ke, desc = KEY_INFO[a].desc, action = a}) }
	}
	km.bindings = bindings[:]

	hints := make([dynamic]Binding)
	for g in HINT_GROUPS {
		label := hint_label(&km, g)
		if label == "" { continue }
		append(&hints, Binding{label = label, desc = g.desc, action = g.actions[0]})
	}
	km.hints = hints[:]
	return
}

keymap_destroy :: proc(km: ^Keymap) {
	for ks in km.keys { delete(ks) }
	for h in km.hints { delete(h.label) }
	delete(km.hints)
	delete(km.bindings)
	for w in km.warnings { delete(w) }
	delete(km.warnings)
	km^ = {}
}

@(private = "file")
append_key :: proc(list: []tui.Key_Event, ke: tui.Key_Event) -> []tui.Key_Event {
	out := make([]tui.Key_Event, len(list) + 1)
	copy(out, list)
	out[len(list)] = ke
	delete(list)
	return out
}

// hint_label is the display text for a group ("" if any action is unbound).
@(private = "file")
hint_label :: proc(km: ^Keymap, g: Hint_Group) -> string {
	parts := make([dynamic]string, context.temp_allocator)
	for a in g.actions {
		if len(km.keys[a]) == 0 { return "" }
		append(&parts, key_display(km.keys[a][0]))
	}
	if len(parts) > 1 && parts[0] == parts[1] { return strings.clone(parts[0]) }
	return strings.join(parts[:], g.sep)
}

// keymap_help_rows returns "keys  description" pairs for the help popup.
keymap_help_rows :: proc(km: ^Keymap, allocator := context.temp_allocator) -> [][2]string {
	rows := make([dynamic][2]string, allocator)
	for a in Action {
		if KEY_INFO[a].name == "" { continue }
		label := "(unbound)"
		if len(km.keys[a]) > 0 {
			shown := make([dynamic]string, context.temp_allocator)
			for ke in km.keys[a] { append(&shown, key_display(ke)) }
			label = strings.join(shown[:], ", ", allocator)
		}
		append(&rows, [2]string{label, KEY_INFO[a].desc})
	}
	return rows[:]
}

// action_by_name finds the action configured as `key.<name>`.
action_by_name :: proc(name: string) -> (Action, bool) {
	for a in Action { if KEY_INFO[a].name != "" && KEY_INFO[a].name == name { return a, true } }
	return {}, false
}

// ── Key specs ────────────────────────────────────────────────────────────────

@(private = "file")
Named_Key :: struct {
	name: string,
	key:  tui.Key,
}

@(private = "file")
NAMED_KEYS := [?]Named_Key {
	{"enter", .Enter}, {"return", .Enter}, {"esc", .Escape}, {"escape", .Escape}, {"tab", .Tab},
	{"backtab", .Back_Tab}, {"backspace", .Backspace}, {"delete", .Delete}, {"del", .Delete},
	{"insert", .Insert}, {"up", .Up}, {"down", .Down}, {"left", .Left}, {"right", .Right},
	{"pgup", .Page_Up}, {"pageup", .Page_Up}, {"pgdn", .Page_Down}, {"pagedown", .Page_Down},
	{"home", .Home}, {"end", .End},
	{"f1", .F1}, {"f2", .F2}, {"f3", .F3}, {"f4", .F4}, {"f5", .F5}, {"f6", .F6},
	{"f7", .F7}, {"f8", .F8}, {"f9", .F9}, {"f10", .F10}, {"f11", .F11}, {"f12", .F12},
}

// key_parse reads one key: a character ("j", "G", "?"), a name ("enter",
// "pgdn", "space", "comma", "plus", "f5") and optional "ctrl+", "alt+",
// "shift+" prefixes. Letters with ctrl are matched case-insensitively.
key_parse :: proc(spec: string) -> (ke: tui.Key_Event, ok: bool) {
	s := strings.trim_space(spec)
	parts := strings.split(s, "+", context.temp_allocator)
	name := parts[len(parts) - 1]
	if name == "" { return }

	mods: tui.Modifier_Keys
	for m in parts[:len(parts) - 1] {
		switch strings.to_lower(m, context.temp_allocator) {
		case "ctrl", "control": mods += {.Ctrl}
		case "alt", "meta": mods += {.Alt}
		case "shift": mods += {.Shift}
		case: return
		}
	}

	lower := strings.to_lower(name, context.temp_allocator)
	switch lower {
	case "space": return tui.Key_Event{key = .Char, char = ' ', mods = mods}, true
	case "comma": return tui.Key_Event{key = .Char, char = ',', mods = mods}, true
	case "plus": return tui.Key_Event{key = .Char, char = '+', mods = mods}, true
	}
	for nk in NAMED_KEYS {
		if nk.name != lower { continue }
		k := nk.key
		if k == .Tab && .Shift in mods { k = .Back_Tab } // shift+tab is its own key on terminals
		if k == .Back_Tab { mods += {.Shift} } // and terminals report it with Shift set
		return tui.Key_Event{key = k, mods = mods}, true
	}

	if utf8.rune_count_in_string(name) != 1 { return }
	r, _ := utf8.decode_rune_in_string(name)
	if .Ctrl in mods { r = unicode.to_lower(r) }
	if .Shift in mods { // shift+g is the character 'G'
		if !unicode.is_letter(r) { return }
		r = unicode.to_upper(r)
		mods -= {.Shift}
	}
	return tui.Key_Event{key = .Char, char = r, mods = mods}, true
}

// keys_parse_list reads "j, down, ctrl+n". "none" or an empty list means
// unbound. ok is false when any entry is not a valid key.
keys_parse_list :: proc(spec: string, allocator := context.allocator) -> (keys: []tui.Key_Event, ok: bool) {
	out := make([dynamic]tui.Key_Event, allocator)
	s := strings.trim_space(spec)
	if s == "" || strings.equal_fold(s, "none") { return out[:], true }
	for tok in strings.split(s, ",", context.temp_allocator) {
		ke, valid := key_parse(tok)
		if !valid { return out[:], false }
		append(&out, ke)
	}
	return out[:], true
}

// key_display renders a key for the help bar and popup ("j", "Space", "Ctrl+z", "↓").
key_display :: proc(ke: tui.Key_Event, allocator := context.temp_allocator) -> string {
	sb := strings.builder_make(allocator)
	if .Ctrl in ke.mods { strings.write_string(&sb, "Ctrl+") }
	if .Alt in ke.mods { strings.write_string(&sb, "Alt+") }
	if .Shift in ke.mods && ke.key != .Back_Tab { strings.write_string(&sb, "Shift+") }
	switch ke.key {
	case .None: strings.write_string(&sb, "?")
	case .Char:
		if ke.char == ' ' { strings.write_string(&sb, "Space") } else { strings.write_rune(&sb, ke.char) }
	case .Enter: strings.write_string(&sb, "Enter")
	case .Backspace: strings.write_string(&sb, "Bksp")
	case .Delete: strings.write_string(&sb, "Del")
	case .Insert: strings.write_string(&sb, "Ins")
	case .Escape: strings.write_string(&sb, "Esc")
	case .Tab: strings.write_string(&sb, "Tab")
	case .Back_Tab: strings.write_string(&sb, "S-Tab")
	case .Up: strings.write_string(&sb, "↑")
	case .Down: strings.write_string(&sb, "↓")
	case .Left: strings.write_string(&sb, "←")
	case .Right: strings.write_string(&sb, "→")
	case .Page_Up: strings.write_string(&sb, "PgUp")
	case .Page_Down: strings.write_string(&sb, "PgDn")
	case .Home: strings.write_string(&sb, "Home")
	case .End: strings.write_string(&sb, "End")
	case .F1, .F2, .F3, .F4, .F5, .F6, .F7, .F8, .F9, .F10, .F11, .F12:
		fmt.sbprintf(&sb, "F%d", int(ke.key) - int(tui.Key.F1) + 1)
	}
	return strings.to_string(sb)
}

// key_spec writes a key the way the config file spells it, so that
// key_parse(key_spec(k)) == k: "ctrl+k", "alt+enter", "pgdn", "space", "comma".
// It is how a key pressed in the command palette is saved.
key_spec :: proc(ke: tui.Key_Event, allocator := context.temp_allocator) -> string {
	sb := strings.builder_make(allocator)
	mods := ke.mods
	if ke.key == .Back_Tab { mods -= {.Shift} } // "backtab" already means shift+tab
	if ke.key == .Char && ke.char != ' ' && unicode.is_letter(ke.char) && unicode.is_upper(ke.char) { mods -= {.Shift} } // "G"
	if .Ctrl in mods { strings.write_string(&sb, "ctrl+") }
	if .Alt in mods { strings.write_string(&sb, "alt+") }
	if .Shift in mods { strings.write_string(&sb, "shift+") }
	switch ke.key {
	case .Char:
		switch ke.char {
		case ' ': strings.write_string(&sb, "space")
		case ',': strings.write_string(&sb, "comma")
		case '+': strings.write_string(&sb, "plus")
		case: strings.write_rune(&sb, ke.char)
		}
	case .None: strings.write_string(&sb, "none")
	case .Enter: strings.write_string(&sb, "enter")
	case .Escape: strings.write_string(&sb, "esc")
	case .Tab: strings.write_string(&sb, "tab")
	case .Back_Tab: strings.write_string(&sb, "backtab")
	case .Backspace: strings.write_string(&sb, "backspace")
	case .Delete: strings.write_string(&sb, "delete")
	case .Insert: strings.write_string(&sb, "insert")
	case .Up: strings.write_string(&sb, "up")
	case .Down: strings.write_string(&sb, "down")
	case .Left: strings.write_string(&sb, "left")
	case .Right: strings.write_string(&sb, "right")
	case .Page_Up: strings.write_string(&sb, "pgup")
	case .Page_Down: strings.write_string(&sb, "pgdn")
	case .Home: strings.write_string(&sb, "home")
	case .End: strings.write_string(&sb, "end")
	case .F1, .F2, .F3, .F4, .F5, .F6, .F7, .F8, .F9, .F10, .F11, .F12:
		fmt.sbprintf(&sb, "f%d", int(ke.key) - int(tui.Key.F1) + 1)
	}
	return strings.to_string(sb)
}

// key_list_spec joins keys as a `key.<action>` value: "k, up", or "none" when empty.
key_list_spec :: proc(keys: []tui.Key_Event, allocator := context.temp_allocator) -> string {
	if len(keys) == 0 { return "none" }
	parts := make([dynamic]string, context.temp_allocator)
	for ke in keys { append(&parts, key_spec(ke, context.temp_allocator)) }
	return strings.join(parts[:], ", ", allocator)
}
