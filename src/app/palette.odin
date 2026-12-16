package app

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

import "../git"
import "../tui"

// The command palette (Ctrl+P): one overlay to run any command and to change
// the app's settings, theme and shortcuts. It is a stack of pages. The root
// page lists settings and commands and filters them as you type; choosing a
// setting opens a page of its values (the theme and the column width preview
// live while you move through them); "Keyboard shortcuts" opens an editor that
// captures the next key you press. Values are applied at once and saved to the
// config file (config_write.odin).

Palette_Page :: enum {
	Root,
	Theme,
	Colors,
	Status_View,
	Left_Width,
	Pull_Strategy,
	Log_Level,
	Auto_Refresh,
	Shortcuts, // every action with its keys
	Shortcut, // the menu for one action: change, add, reset, unbind
}

Palette_Kind :: enum {
	Open_Page, // go to `page`
	Run_Action, // close the palette and run `action`
	Choose, // pick `value` on a settings page
	Pick_Shortcut, // open the shortcut menu for `action`
	Shortcut_Replace,
	Shortcut_Add,
	Shortcut_Reset,
	Shortcut_Unbind,
}

Palette_Entry :: struct {
	label:   string, // owned
	detail:  string, // owned; shown dimmed at the right edge
	kind:    Palette_Kind,
	page:    Palette_Page,
	action:  Action,
	value:   int,
	current: bool, // the value in use now (marked with a check)
}

Capture :: enum {
	None,
	Replace, // the next key replaces the action's shortcuts
	Add, // the next key is added to them
}

Palette :: struct {
	page:         Palette_Page,
	back:         [dynamic]Palette_Page, // pages to return to with Esc
	query:        tui.Text_Edit,
	last_query:   string, // owned; the query the shown list was filtered with
	entries:      [dynamic]Palette_Entry, // everything on this page
	shown:        [dynamic]int, // indices into entries that match the query
	list:         tui.List_State,
	target:       Action, // the Shortcut page: which action is being edited
	capture:      Capture,
	notice:       string, // owned; one line under the list
	origin_theme: int, // restored when a theme preview is cancelled
	origin_width: int, // ... and a column-width preview
	previewing:   bool,
}

// What the root page offers besides the settings. Labels are "Group: action" so
// typing the group ("git", "view") narrows the list.
@(private = "file")
Palette_Command :: struct {
	action: Action,
	label:  string,
}

@(private = "file")
PALETTE_COMMANDS := [?]Palette_Command {
	{.Init, "Git: Create a repository here (git init)…"},
	{.Commit, "Git: Commit staged changes…"},
	{.Amend, "Git: Amend the last commit…"},
	{.Stage, "Git: Stage / unstage the selected change"},
	{.Stage_All, "Git: Stage / unstage all changes"},
	{.Discard, "Git: Discard changes to the selected file or folder…"},
	{.Stash_Apply, "Git: Apply the selected stash"},
	{.Stash_Pop, "Git: Pop the selected stash (apply and drop)…"},
	{.Stash_Drop, "Git: Drop the selected stash…"},
	{.Checkout, "Git: Check out the selected branch or tag"},
	{.Branch_New, "Git: New branch…"},
	{.Branch_Delete, "Git: Delete the selected branch, tag or remote branch…"},
	{.Push, "Git: Push the current branch"},
	{.Pull, "Git: Pull into the current branch"},
	{.Fetch, "Git: Fetch all remotes"},
	{.Filter, "Edit: Filter the focused list…"},
	{.Copy, "Edit: Copy the selected hash / name / path"},
	{.Refresh, "View: Refresh all lists"},
	{.Zoom, "View: Toggle the full-screen diff"},
	{.Maximize, "View: Toggle the maximized list"},
	{.Sub_Next, "View: Next Branches tab (Local / Remote / Tags)"},
	{.Sub_Prev, "View: Previous Branches tab"},
	{.Fold, "View: Fold the selected folder"},
	{.Unfold, "View: Unfold the selected folder"},
	{.Pane_1, "Go to: Status"},
	{.Pane_2, "Go to: Branches"},
	{.Pane_3, "Go to: Commits"},
	{.Pane_4, "Go to: Stash"},
	{.Help, "Help: Show all keys"},
	{.Suspend, "App: Suspend to the shell"},
	{.Quit, "App: Quit"},
}

LEFT_WIDTH_CHOICES :: [?]int{25, 30, 33, 38, 42, 45, 50, 60, 70}

PALETTE_HINTS := []Binding {
	{label = "↑/↓", desc = "move"},
	{label = "Enter", desc = "select"},
	{label = "Esc", desc = "back"},
}

// ── Lifecycle ────────────────────────────────────────────────────────────────

palette_open :: proc(state: ^App_State) {
	if state.modal.kind != .None { return }
	state.show_help = false
	state.modal.kind = .Palette
	p := &state.palette
	p^ = {}
	p.query.multiline = false
	p.origin_theme, p.origin_width = state.theme, state.left_width
	palette_go(state, .Root, push = false)
}

palette_destroy :: proc(p: ^Palette) {
	palette_free_entries(p)
	delete(p.entries)
	delete(p.shown)
	delete(p.back)
	delete(p.last_query)
	delete(p.notice)
	tui.text_edit_destroy(&p.query)
	p^ = {}
}

// palette_close closes the overlay. A theme or width that was only being
// previewed goes back to what it was (unless `keep`, after a value was chosen).
palette_close :: proc(state: ^App_State, keep := false) {
	if !keep { palette_revert(state) }
	palette_destroy(&state.palette)
	state.modal = {}
}

@(private = "file")
palette_revert :: proc(state: ^App_State) {
	p := &state.palette
	if !p.previewing { return }
	if state.theme != p.origin_theme { settings_apply_theme(state, p.origin_theme) }
	state.left_width = p.origin_width
	p.previewing = false
}

@(private = "file")
palette_free_entries :: proc(p: ^Palette) {
	for e in p.entries {
		delete(e.label)
		delete(e.detail)
	}
	clear(&p.entries)
	clear(&p.shown)
}

@(private = "file")
palette_set_notice :: proc(p: ^Palette, format: string, args: ..any) {
	delete(p.notice)
	p.notice = fmt.aprintf(format, ..args)
}

// ── Pages ────────────────────────────────────────────────────────────────────

// palette_go shows `page`, remembering the current one for Esc.
@(private = "file")
palette_go :: proc(state: ^App_State, page: Palette_Page, push := true) {
	p := &state.palette
	if push { append(&p.back, p.page) }
	p.page = page
	tui.text_edit_clear(&p.query)
	delete(p.last_query)
	p.last_query = ""
	delete(p.notice)
	p.notice = ""
	palette_rebuild(state)
	palette_select_current(p)
	palette_preview(state)
}

@(private = "file")
palette_add :: proc(p: ^Palette, e: Palette_Entry) {
	e := e
	e.label = strings.clone(e.label)
	e.detail = strings.clone(e.detail)
	append(&p.entries, e)
}

// action_title is how an action is named in the palette: the command list's
// label, or its description with a capital letter.
@(private = "file")
action_title :: proc(a: Action) -> string {
	for c in PALETTE_COMMANDS { if c.action == a { return c.label } }
	desc := KEY_INFO[a].desc
	if desc == "" { return KEY_INFO[a].name }
	r, n := utf8.decode_rune_in_string(desc)
	return fmt.tprintf("%c%s", unicode.to_upper(r), desc[n:])
}

// action_short_title is action_title without its "Git: " style group prefix.
@(private = "file")
action_short_title :: proc(a: Action) -> string {
	title := action_title(a)
	if i := strings.index(title, ": "); i >= 0 { return title[i + 2:] }
	return title
}

@(private = "file")
keys_label :: proc(km: ^Keymap, a: Action) -> string {
	if len(km.keys[a]) == 0 { return "(none)" }
	parts := make([dynamic]string, context.temp_allocator)
	for ke in km.keys[a] { append(&parts, key_display(ke)) }
	return strings.join(parts[:], ", ", context.temp_allocator)
}

// palette_rebuild fills `entries` for the current page and applies the query.
palette_rebuild :: proc(state: ^App_State) {
	p := &state.palette
	palette_free_entries(p)

	switch p.page {
	case .Root:
		palette_add(p, {label = "Settings: Theme", detail = THEMES[state.theme].name, kind = .Open_Page, page = .Theme})
		palette_add(p, {label = "Settings: Colours", detail = color_mode_name(state.colors), kind = .Open_Page, page = .Colors})
		palette_add(p, {label = "Settings: Status view", detail = "tree" if state.views[.Status].tree else "flat", kind = .Open_Page, page = .Status_View})
		palette_add(p, {label = "Settings: Left column width", detail = fmt.tprintf("%d%%", state.left_width), kind = .Open_Page, page = .Left_Width})
		palette_add(p, {label = "Settings: Pull strategy", detail = pull_strategy_name(state.pull_strategy), kind = .Open_Page, page = .Pull_Strategy})
		palette_add(p, {label = "Settings: Auto refresh", detail = "on" if state.auto_refresh else "off", kind = .Open_Page, page = .Auto_Refresh})
		palette_add(p, {label = "Settings: Log level", detail = log_level_name(state.log_enabled, state.log_level), kind = .Open_Page, page = .Log_Level})
		palette_add(p, {label = "Settings: Keyboard shortcuts", detail = "edit", kind = .Open_Page, page = .Shortcuts})
		for c in PALETTE_COMMANDS {
			if !action_available(state, c.action) { continue }
			palette_add(p, {label = c.label, detail = keys_label(&state.keymap, c.action), kind = .Run_Action, action = c.action})
		}
	case .Theme:
		for t, i in THEMES {
			kind := "terminal colours" if i == 0 else ("dark" if t.dark else "light")
			palette_add(p, {label = t.name, detail = kind, kind = .Choose, value = i, current = i == state.theme})
		}
	case .Colors:
		for m in Color_Mode {
			label: string
			switch m {
			case .Auto: label = "Auto (detect the terminal)"
			case .True_Color: label = "True colour (24-bit)"
			case .Ansi256: label = "256 colours"
			case .Ansi16: label = "16 colours"
			}
			palette_add(p, {label = label, detail = color_mode_name(m), kind = .Choose, value = int(m), current = m == state.colors})
		}
	case .Status_View:
		tree := state.views[.Status].tree
		palette_add(p, {label = "Tree: grouped by folder", detail = "tree", kind = .Choose, value = 1, current = tree})
		palette_add(p, {label = "Flat: one row per file", detail = "flat", kind = .Choose, value = 0, current = !tree})
	case .Left_Width:
		widths := make([dynamic]int, context.temp_allocator)
		choices := LEFT_WIDTH_CHOICES
		inserted := false
		for w in choices {
			if !inserted && state.left_width < w && state.left_width != w {
				append(&widths, state.left_width)
				inserted = true
			}
			if w == state.left_width { inserted = true }
			append(&widths, w)
		}
		if !inserted { append(&widths, state.left_width) }
		for w in widths {
			palette_add(p, {label = fmt.tprintf("%d%% of the screen", w), detail = "", kind = .Choose, value = w, current = w == state.left_width})
		}
	case .Pull_Strategy:
		for s in ([]git.Pull_Strategy{.FF_Only, .Merge, .Rebase}) {
			desc: string
			switch s {
			case .FF_Only: desc = "fast-forward or fail (never creates merges)"
			case .Merge: desc = "merge the upstream into the branch"
			case .Rebase: desc = "rebase local commits onto the upstream"
			}
			palette_add(p, {label = pull_strategy_name(s), detail = desc, kind = .Choose, value = int(s), current = s == state.pull_strategy})
		}
	case .Auto_Refresh:
		palette_add(p, {label = "On: reload when the window regains focus or git's files change", detail = "on", kind = .Choose, value = 1, current = state.auto_refresh})
		palette_add(p, {label = "Off: only reload when you press r", detail = "off", kind = .Choose, value = 0, current = !state.auto_refresh})
	case .Log_Level:
		levels := [?]string{"off", "debug", "info", "warn", "error"}
		now := log_level_name(state.log_enabled, state.log_level)
		for l, i in levels { palette_add(p, {label = l, detail = "next start", kind = .Choose, value = i, current = l == now}) }
	case .Shortcuts:
		for a in Action {
			if KEY_INFO[a].name == "" { continue }
			palette_add(p, {label = action_title(a), detail = keys_label(&state.keymap, a), kind = .Pick_Shortcut, action = a})
		}
	case .Shortcut:
		a := p.target
		palette_add(p, {label = "Change the shortcut…", detail = keys_label(&state.keymap, a), kind = .Shortcut_Replace, action = a})
		palette_add(p, {label = "Add another shortcut…", kind = .Shortcut_Add, action = a})
		palette_add(p, {label = "Reset to the default", detail = KEY_INFO[a].keys, kind = .Shortcut_Reset, action = a})
		if !shortcut_is_protected(a) { palette_add(p, {label = "Remove all shortcuts", kind = .Shortcut_Unbind, action = a}) }
	}
	palette_filter(p)
}

// palette_matches: every character of the query appears in the text, in order,
// ignoring case ("thm" finds "Settings: Theme").
palette_matches :: proc(query, text: string) -> bool {
	q := strings.to_lower(strings.trim_space(query), context.temp_allocator)
	if q == "" { return true }
	t := strings.to_lower(text, context.temp_allocator)
	qi := 0
	for r in t {
		qr, n := utf8.decode_rune_in_string(q[qi:])
		if r == qr {
			qi += n
			if qi >= len(q) { return true }
		}
	}
	return false
}

// palette_filter lists the entries that match the query, best first: text that
// contains the query as typed comes before text that merely contains its letters
// in order ("theme" finds "Settings: Theme" before "Toggle the maximized"), and
// among those the earlier the match starts in the label the better ("commit"
// lists "Git: Commit ..." before "Go to: Commits").
@(private = "file")
palette_filter :: proc(p: ^Palette) {
	query := tui.text_edit_string(&p.query, context.temp_allocator)
	lower := strings.to_lower(strings.trim_space(query), context.temp_allocator)
	clear(&p.shown)
	Match :: struct {
		pos, index: int,
	}
	exact := make([dynamic]Match, context.temp_allocator)
	loose := make([dynamic]int, context.temp_allocator)
	for e, i in p.entries {
		if lower == "" {
			append(&exact, Match{0, i})
			continue
		}
		label_pos := strings.index(strings.to_lower(e.label, context.temp_allocator), lower)
		text := strings.concatenate({e.label, " ", e.detail}, context.temp_allocator)
		switch {
		case label_pos >= 0: append(&exact, Match{label_pos, i})
		case strings.contains(strings.to_lower(text, context.temp_allocator), lower): append(&exact, Match{1 << 20, i}) // only the value matched
		case palette_matches(query, text): append(&loose, i)
		}
	}
	slice.stable_sort_by(exact[:], proc(a, b: Match) -> bool { return a.pos < b.pos })
	for m in exact { append(&p.shown, m.index) }
	append(&p.shown, ..loose[:])
	delete(p.last_query)
	p.last_query = strings.clone(query)
	p.list.selected = clamp(p.list.selected, 0, max(len(p.shown) - 1, 0))
	p.list.offset = 0
}

// palette_select_current starts a settings page on the value in use.
@(private = "file")
palette_select_current :: proc(p: ^Palette) {
	p.list = {}
	for idx, row in p.shown {
		if p.entries[idx].current {
			p.list.selected = row
			return
		}
	}
}

@(private = "file")
palette_selected :: proc(p: ^Palette) -> (^Palette_Entry, bool) {
	if p.list.selected < 0 || p.list.selected >= len(p.shown) { return nil, false }
	return &p.entries[p.shown[p.list.selected]], true
}

// palette_preview applies the highlighted theme / width without saving it, so
// moving through the list shows what each would look like.
@(private = "file")
palette_preview :: proc(state: ^App_State) {
	p := &state.palette
	e, ok := palette_selected(p)
	if !ok || e.kind != .Choose { return }
	switch p.page {
	case .Theme:
		p.previewing = true
		if state.theme != e.value { settings_apply_theme(state, e.value) }
	case .Left_Width:
		p.previewing = true
		state.left_width = e.value
	case .Root, .Colors, .Status_View, .Pull_Strategy, .Log_Level, .Auto_Refresh, .Shortcuts, .Shortcut:
	}
}

// ── Choosing ─────────────────────────────────────────────────────────────────

// palette_save writes edits to the config file and reports the outcome.
@(private = "file")
palette_save :: proc(state: ^App_State, edits: []Config_Edit, done: string) {
	if err := config_save(edits, state.config_path); err != "" {
		state_set_status(state, "Not saved: %s", err)
		return
	}
	state_set_status(state, "%s", done)
}

// palette_activate acts on the highlighted entry. Returns true to quit the app.
@(private = "file")
palette_activate :: proc(state: ^App_State) -> (quit: bool) {
	p := &state.palette
	e, ok := palette_selected(p)
	if !ok { return false }
	entry := e^ // the page may be rebuilt below

	switch entry.kind {
	case .Open_Page:
		palette_go(state, entry.page)
	case .Run_Action:
		palette_close(state)
		return apply_action(state, entry.action)
	case .Pick_Shortcut:
		p.target = entry.action
		palette_go(state, .Shortcut)
	case .Shortcut_Replace, .Shortcut_Add:
		p.capture = .Replace if entry.kind == .Shortcut_Replace else .Add
		palette_set_notice(p, "")
	case .Shortcut_Reset:
		msg, _ := shortcut_reset(state, entry.action)
		palette_set_notice(p, "%s", msg)
		palette_rebuild(state)
	case .Shortcut_Unbind:
		msg, _ := shortcut_unbind(state, entry.action)
		palette_set_notice(p, "%s", msg)
		palette_rebuild(state)
	case .Choose:
		palette_choose(state, entry)
	}
	return false
}

@(private = "file")
palette_choose :: proc(state: ^App_State, entry: Palette_Entry) {
	p := &state.palette
	page := p.page
	switch page {
	case .Theme:
		settings_apply_theme(state, entry.value)
		palette_close(state, keep = true)
		palette_save(state, {{name = "theme", value = THEMES[entry.value].name}}, fmt.tprintf("Theme: %s", THEMES[entry.value].name))
	case .Colors:
		mode := Color_Mode(entry.value)
		settings_apply_colors(state, mode)
		palette_close(state)
		palette_save(state, {{name = "colors", value = color_mode_name(mode)}}, fmt.tprintf("Colours: %s", color_mode_name(mode)))
	case .Status_View:
		settings_apply_status_view(state, entry.value == 1)
		palette_close(state)
		name := "tree" if entry.value == 1 else "flat"
		palette_save(state, {{name = "status_view", value = name}}, fmt.tprintf("Status view: %s", name))
	case .Left_Width:
		settings_apply_left_width(state, entry.value)
		palette_close(state, keep = true)
		palette_save(state, {{name = "left_width", value = fmt.tprintf("%d", entry.value)}}, fmt.tprintf("Left column width: %d%%", entry.value))
	case .Pull_Strategy:
		state.pull_strategy = git.Pull_Strategy(entry.value)
		name := pull_strategy_name(state.pull_strategy)
		palette_close(state)
		palette_save(state, {{name = "pull_strategy", value = name}}, fmt.tprintf("Pull strategy: %s", name))
	case .Auto_Refresh:
		state.auto_refresh = entry.value == 1
		name := "true" if state.auto_refresh else "false"
		palette_close(state)
		palette_save(state, {{name = "auto_refresh", value = name}}, fmt.tprintf("Auto refresh: %s", "on" if state.auto_refresh else "off"))
	case .Log_Level:
		levels := [?]string{"off", "debug", "info", "warn", "error"}
		name := levels[entry.value]
		palette_close(state)
		palette_save(state, {{name = "log_level", value = name}}, fmt.tprintf("Log level: %s (applies on the next start)", name))
	case .Root, .Shortcuts, .Shortcut:
	}
}

// ── Keys ─────────────────────────────────────────────────────────────────────

@(private = "file")
palette_back :: proc(state: ^App_State) {
	p := &state.palette
	if len(p.back) == 0 {
		palette_close(state)
		return
	}
	// A page that previews (theme, width) goes back to the value in use.
	palette_revert(state)
	page := pop(&p.back)
	p.page = page
	tui.text_edit_clear(&p.query)
	delete(p.notice)
	p.notice = ""
	palette_rebuild(state)
	palette_select_current(p)
}

// palette_move changes the highlighted row, wrapping around.
@(private = "file")
palette_move :: proc(state: ^App_State, delta: int) {
	p := &state.palette
	n := len(p.shown)
	if n == 0 { return }
	p.list.selected = (p.list.selected + delta % n + n) % n
	palette_preview(state)
}

handle_palette_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	p := &state.palette

	// Waiting for a key to bind.
	if p.capture != .None {
		if ke.key == .Escape && ke.mods == {} {
			p.capture = .None
			palette_set_notice(p, "Cancelled")
			return false
		}
		if ke.key == .None { return false }
		msg, _ := shortcut_assign(state, p.target, ke, add = p.capture == .Add)
		p.capture = .None
		palette_set_notice(p, "%s", msg)
		palette_rebuild(state)
		return false
	}

	ctrl_c := ke.key == .Char && ke.char == 'c' && ke.mods == {.Ctrl}
	if ctrl_c { // Ctrl+C closes the overlay; it must not quit the app from here
		palette_close(state)
		return false
	}
	// The palette's own shortcut toggles it.
	if bound, ok := tui.binding_find(state.keymap.bindings, ke); ok && bound == .Palette {
		palette_close(state)
		return false
	}

	switch {
	case ke.key == .Escape && ke.mods == {}:
		if p.query.cursor > 0 || len(p.query.text) > 0 {
			tui.text_edit_clear(&p.query)
			palette_filter(p)
			palette_preview(state)
		} else {
			palette_back(state)
		}
	case ke.key == .Enter && ke.mods == {}:
		return palette_activate(state)
	case ke.key == .Down && ke.mods == {}: palette_move(state, 1)
	case ke.key == .Up && ke.mods == {}: palette_move(state, -1)
	case ke.key == .Page_Down: palette_move(state, 8)
	case ke.key == .Page_Up: palette_move(state, -8)
	case ke.key == .Tab && ke.mods == {}: palette_move(state, 1)
	case ke.key == .Back_Tab: palette_move(state, -1)
	case:
		if tui.text_edit_key(&p.query, ke) {
			now := tui.text_edit_string(&p.query, context.temp_allocator)
			if now != p.last_query {
				p.list.selected = 0
				palette_filter(p)
				palette_preview(state)
			}
		}
	}
	return false
}

palette_paste :: proc(state: ^App_State, text: string) {
	p := &state.palette
	if p.capture != .None { return }
	tui.text_edit_insert_string(&p.query, text)
	p.list.selected = 0
	palette_filter(p)
	palette_preview(state)
}

// ── Painting ─────────────────────────────────────────────────────────────────

@(private = "file")
palette_title :: proc(p: ^Palette, state: ^App_State) -> string {
	switch p.page {
	case .Root: return " Command Palette "
	case .Theme: return " Command Palette › Theme "
	case .Colors: return " Command Palette › Colours "
	case .Status_View: return " Command Palette › Status view "
	case .Left_Width: return " Command Palette › Left column width "
	case .Pull_Strategy: return " Command Palette › Pull strategy "
	case .Log_Level: return " Command Palette › Log level "
	case .Auto_Refresh: return " Command Palette › Auto refresh "
	case .Shortcuts: return " Command Palette › Keyboard shortcuts "
	case .Shortcut: return fmt.tprintf(" Command Palette › Shortcuts › %s ", KEY_INFO[p.target].name)
	}
	return " Command Palette "
}

paint_palette :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	p := &state.palette
	if area.width < 24 || area.height < 8 { return }
	width := clamp(area.width * 6 / 10, min(u16(52), area.width - 2), min(u16(90), area.width - 2))
	height := clamp(area.height * 7 / 10, min(u16(10), area.height - 2), area.height - 2)
	top := area.y + min(max(area.height / 8, 1), area.height - height - 1)
	popup := tui.Rect{area.x + (area.width - width) / 2, top, width, height}
	tui.buffer_clear(buf, popup)

	block := tui.Block {
		title        = palette_title(p, state),
		title_style  = S.title,
		border_style = .Rounded,
		border_color = S.border,
		focused      = true,
		focus_color  = S.accent,
	}
	tui.block_render(block, buf, popup)
	inner := tui.block_inner(block, popup)
	if inner.height < 5 { return }

	// Row 0: the query. Row 1: a rule. Last row: notice or hints. Between: the list.
	tui.buffer_set_string(buf, inner.x + 1, inner.y, "›", S.key, 1)
	query_area := tui.Rect{inner.x + 3, inner.y, max(inner.width, 4) - 4, 1}
	tui.text_edit_render(&p.query, buf, query_area, tui.STYLE_DEFAULT, p.capture == .None)
	tui.buffer_fill(buf, tui.Rect{inner.x, inner.y + 1, inner.width, 1}, '─', S.border)
	footer_y := tui.rect_bottom(inner) - 1
	list_area := tui.Rect{inner.x, inner.y + 2, inner.width, max(footer_y, inner.y + 3) - inner.y - 2}

	if p.capture != .None {
		a := p.target
		verb := "new shortcut" if p.capture == .Replace else "extra shortcut"
		tui.buffer_set_string_truncated(buf, list_area.x + 2, list_area.y + 1, fmt.tprintf("Press the %s for “%s”", verb, action_short_title(a)), S.header, list_area.width - 4)
		tui.buffer_set_string_truncated(buf, list_area.x + 2, list_area.y + 3, fmt.tprintf("now: %s", keys_label(&state.keymap, a)), S.status, list_area.width - 4)
		tui.buffer_set_string_truncated(buf, list_area.x + 2, list_area.y + 5, "A key that another shortcut uses moves here.", S.status, list_area.width - 4)
		tui.buffer_set_string_truncated(buf, list_area.x + 2, list_area.y + 6, "Esc cancels.", S.status, list_area.width - 4)
	} else if len(p.shown) == 0 {
		tui.buffer_set_string(buf, list_area.x + 2, list_area.y, "No matches", S.status, list_area.width - 2)
	} else {
		items := make([]tui.List_Item, len(p.shown), context.temp_allocator)
		for idx, row in p.shown {
			e := p.entries[idx]
			items[row] = {text = fmt.tprintf("%s%s", "✓ " if e.current else "", e.label), style = S.header if e.current else tui.STYLE_DEFAULT}
		}
		list := tui.list_new(items)
		list.highlight_style = S.selection
		tui.list_render(list, buf, list_area, &p.list)

		// The dimmed detail, right-aligned on each visible row.
		for row in 0 ..< int(list_area.height) {
			i := p.list.offset + row
			if i >= len(p.shown) { break }
			detail := p.entries[p.shown[i]].detail
			if detail == "" { continue }
			w := tui.string_width(detail)
			label_w := tui.string_width(items[i].text) + 3
			x := int(tui.rect_right(list_area)) - 1 - w
			if x < int(list_area.x) + label_w { continue } // no room: the label wins
			style := S.status
			if i == p.list.selected { // keep the highlight band behind the value
				style = S.selection if .Reverse in S.selection.mods else tui.style_patch(S.status, S.selection)
			}
			tui.buffer_set_string(buf, u16(x), list_area.y + u16(row), detail, style, u16(w))
		}
	}

	if p.notice != "" {
		tui.buffer_set_string_truncated(buf, inner.x + 1, footer_y, p.notice, S.activity, inner.width - 2)
	} else {
		hint := fmt.tprintf("↑↓ move   Enter select   Esc back   %s close", keys_label(&state.keymap, .Palette))
		tui.buffer_set_string_truncated(buf, inner.x + 1, footer_y, hint, S.status, inner.width - 2)
	}
}
