package app

import "core:fmt"
import "core:strings"

import "../prof"
import "../tui"

// ── Rendering ────────────────────────────────────────────────────────────────

// Frame is the computed geometry of one frame: every rect, block and derived
// value a paint step needs. compute_frame produces it; render_frame paints it.
Frame :: struct {
	area:          tui.Rect,
	status_rect:   tui.Rect, // the key-hint bar at the bottom

	// Per pane: outer rect, where its rows go, and its border + title.
	// Left panes are empty while the diff is zoomed.
	rects:         [Panel]tui.Rect,
	inners:        [Panel]tui.Rect,
	blocks:        [Panel]tui.Block,
	outer_block:   tui.Block,

	ref_tab_rects: [Ref_Tab]tui.Rect, // the clickable "Local · Remote · Tags" labels in the Branches title

	diff_height:   int, // visible rows of the detail pane
	sb_state:      tui.Scrollbar_State,
}

app_render :: proc(state: ^App_State, buf: ^tui.Buffer) {
	prof.scope(#procedure)
	compute_frame(state, buf.area)
	render_frame(state, buf)
}

@(private = "file")
pane_block :: proc(title: string, focused: bool) -> tui.Block {
	return tui.Block {
		title          = title,
		title_style    = S.title,
		border_style   = .Plain,
		border_color   = S.border,
		focused        = focused,
		focus_color    = S.accent,
		focused_border = .Thick,
	}
}

@(private = "file")
compute_frame :: proc(state: ^App_State, area: tui.Rect) {
	f := &state.frame
	f^ = {}
	f.area = area

	// ── Outer frame (title + border)
	f.outer_block = tui.Block {
		title        = state.title if state.title != "" else " gitgud ",
		title_style  = S.title,
		border_style = .Rounded,
		border_color = S.border,
	}
	inner := tui.block_inner(f.outer_block, area)

	// ── Vertical split: content | key-hint bar
	v_rects := tui.layout_split(
		tui.layout_vertical({tui.Fill(1), tui.Length(1)}),
		inner,
		context.temp_allocator,
	)
	content := v_rects[0]
	f.status_rect = v_rects[1]

	// ── Content: four stacked lists on the left, the diff on the right. The
	// lists keep fixed heights (only Stash grows, when it is focused); `.` lets
	// the focused list take the whole column instead.
	if state.zoom {
		f.rects[.Detail] = content
	} else {
		h_rects := tui.layout_split(
			tui.layout_horizontal([]tui.Constraint{tui.Percentage(u16(clamp(state.cfg.left_width, 15, 85))), tui.Fill(1)}),
			content,
			context.temp_allocator,
		)
		f.rects[.Detail] = h_rects[1]
		if state.maximized {
			f.rects[context_pane(state)] = h_rects[0]
		} else {
			rows := tui.layout_split(tui.layout_vertical(pane_constraints(state, int(h_rects[0].height))), h_rects[0], context.temp_allocator)
			for p in Panel {
				if p != .Detail { f.rects[p] = rows[int(p)] }
			}
		}
	}

	// ── Blocks (the focused pane draws a thick cyan border) and inner rects.
	did := detail_view_id(state)
	f.blocks[.Status] = pane_block(pane_title(state, .Status, filter_suffix(state, .Status)), state.focus == .Status)
	f.blocks[.Branches] = pane_block("", state.focus == .Branches) // the title is drawn by paint_refs_title
	f.blocks[.Commits] = pane_block(pane_title(state, .Commits, fmt.tprintf("%s%s", commits_suffix(state), filter_suffix(state, .Commits))), state.focus == .Commits)
	f.blocks[.Stash] = pane_block(pane_title(state, .Stash, fmt.tprintf("%s%s", stash_suffix(state), filter_suffix(state, .Stashes))), state.focus == .Stash)
	f.blocks[.Detail] = pane_block(DETAIL_TITLES[did], state.focus == .Detail)
	for p in Panel { f.inners[p] = tui.block_inner(f.blocks[p], f.rects[p]) }
	f.diff_height = int(f.inners[.Detail].height)
	layout_refs_title(state)

	// Keep the scroll offset within the content (also after a resize).
	dv := detail_view(state)
	dv.detail_scroll = clamp(dv.detail_scroll, 0, diff_max_scroll(state))
	f.sb_state = tui.Scrollbar_State {
		content_length = len(dv.detail.lines),
		viewport_size  = f.diff_height,
		position       = dv.detail_scroll,
	}
}

// STASH_COLLAPSED is the height of the Stash pane when it is not focused: a
// border pair around a single row (the selected stash).
STASH_COLLAPSED :: 3

// pane_constraints splits the left column's height between the four lists.
// Status, Branches and Commits share what is left equally and never change
// with focus; Stash is one line, and grows to a third of the column (never
// squeezing the others below 4 rows) while it is focused.
pane_constraints :: proc(state: ^App_State, height: int) -> []tui.Constraint {
	cs := make([]tui.Constraint, 4, context.temp_allocator)
	for &c in cs { c = tui.Fill(1) }
	stash := STASH_COLLAPSED
	if context_pane(state) == .Stash { stash = clamp(height / 3, 6, max(height - 3 * 4, STASH_COLLAPSED)) }
	cs[int(Panel.Stash)] = tui.Length(u16(stash))
	return cs
}

// pane_title is " <jump key> Name<suffix> "; the key is whatever pane_N is
// bound to, so the title always shows how to reach the pane.
@(private = "file")
pane_title :: proc(state: ^App_State, p: Panel, suffix: string) -> string {
	if key := pane_key(state, p); key != "" { return fmt.tprintf(" %s %s%s ", key, PANE_NAMES[p], suffix) }
	return fmt.tprintf(" %s%s ", PANE_NAMES[p], suffix)
}

@(private = "file")
pane_key :: proc(state: ^App_State, p: Panel) -> string {
	if p == .Detail { return "" }
	keys := state.keymap.keys[Action(int(Action.Pane_1) + int(p))]
	return key_display(keys[0]) if len(keys) > 0 else ""
}

// filter_suffix marks a filtered list in its title: " · /text".
@(private = "file")
filter_suffix :: proc(state: ^App_State, id: View_Id) -> string {
	if f := state.views[id].filter; f != "" { return fmt.tprintf(" · /%s", f) }
	return ""
}

// stash_suffix shows how many stashes there are, since a collapsed Stash pane
// only has room for one of them: " · 3".
@(private = "file")
stash_suffix :: proc(state: ^App_State) -> string {
	n := len(state.views[.Stashes].items)
	return fmt.tprintf(" · %d", n) if n > 0 else ""
}

// commits_suffix names the ref whose log the Commits pane shows: " · main".
@(private = "file")
commits_suffix :: proc(state: ^App_State) -> string {
	ref := state.views[.Commits].list_ref
	for prefix in ([]string{"refs/heads/", "refs/remotes/", "refs/tags/"}) {
		if len(ref) > len(prefix) && ref[:len(prefix)] == prefix { return fmt.tprintf(" · %s", ref[len(prefix):]) }
	}
	return ""
}

// layout_refs_title positions the "Local · Remote · Tags" labels drawn into the
// top border of the Branches pane (and stores their rects for mouse clicks).
// A pane too narrow for all three shows only the active tab, which cannot be clicked.
@(private = "file")
layout_refs_title :: proc(state: ^App_State) {
	f := &state.frame
	rect := f.rects[.Branches]
	if rect.height < 2 { return }
	if !refs_title_fits(state, rect) { return }
	x := rect.x + 3
	if key := pane_key(state, .Branches); key != "" { x += u16(tui.string_width(key)) + 1 }
	for t in Ref_Tab {
		w := u16(tui.string_width(REF_TAB_NAMES[t]))
		f.ref_tab_rects[t] = tui.Rect{x, rect.y, w, 1}
		x += w + 3 // " · "
	}
}

// refs_title_fits says whether " 2 Local · Remote · Tags " fits the pane's top border.
@(private = "file")
refs_title_fits :: proc(state: ^App_State, rect: tui.Rect) -> bool {
	need := 2 + 2 + 1 + 2 // corners, offset, trailing space, a little margin
	if key := pane_key(state, .Branches); key != "" { need += tui.string_width(key) + 1 }
	for t in Ref_Tab { need += tui.string_width(REF_TAB_NAMES[t]) }
	need += 3 * (len(Ref_Tab) - 1)
	return int(rect.width) >= need
}

@(private = "file")
REF_TAB_NAMES := [Ref_Tab]string {
	.Local  = "Local",
	.Remote = "Remote",
	.Tags   = "Tags",
}

// paint_refs_title writes " 2 Local · Remote · Tags " into the Branches border,
// the active tab highlighted (like lazygit): tabs live in the title, so they cost no row.
@(private = "file")
paint_refs_title :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	rect := f.rects[.Branches]
	if rect.width < 12 || rect.height < 2 { return }
	// Same position as a Block title: a space after the corner, then " title ".
	x := tui.buffer_set_string(buf, rect.x + 1, rect.y, "  ", S.border)
	if key := pane_key(state, .Branches); key != "" {
		x = tui.buffer_set_string(buf, x, rect.y, key, S.title)
		x = tui.buffer_set_string(buf, x, rect.y, " ", S.border)
	}
	if !refs_title_fits(state, rect) { // too narrow for every tab: show the active one
		x = tui.buffer_set_string(buf, x, rect.y, REF_TAB_NAMES[state.refs_tab], S.title)
		tui.buffer_set_string(buf, x, rect.y, " ", S.border)
		return
	}
	for t in Ref_Tab {
		style := S.title if t == state.refs_tab else S.status
		x = tui.buffer_set_string(buf, x, rect.y, REF_TAB_NAMES[t], style)
		if t != max(Ref_Tab) { x = tui.buffer_set_string(buf, x, rect.y, " · ", S.status) }
	}
	tui.buffer_set_string(buf, x, rect.y, " ", S.border)
}

// render_frame paints the frame back-to-front. Panes draw disjoint rects, so
// their order is free; where areas overlap later wins, so each pane proc keeps
// its own overlays (the scrollbar over the diff border) and popups paint last.
@(private = "file")
render_frame :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	tui.block_render(f.outer_block, buf, f.area)
	paint_title_activity(state, buf)
	for p in Panel {
		if p == .Detail { continue }
		paint_list(state, buf, pane_view_id(state, p), f.blocks[p], f.rects[p], f.inners[p])
	}
	paint_refs_title(state, buf)
	paint_detail(state, buf)
	paint_status_bar(state, f.status_rect, buf)

	if state.show_help { paint_help_popup(state, buf, f.area) }
	if state.confirm_modal.kind != .None { paint_modal(state, buf, f.area) }
}

// paint_list draws one list pane: its border, rows and the empty / loading note.
@(private = "file")
paint_list :: proc(state: ^App_State, buf: ^tui.Buffer, id: View_Id, block: tui.Block, rect, inner: tui.Rect) {
	v := &state.views[id]
	tui.block_render(block, buf, rect)
	list := tui.list_new(v.items)
	list.highlight_style = S.selection
	tui.list_render(list, buf, inner, &v.list_state)

	if len(v.items) == 0 && !tui.rect_is_empty(inner) {
		if state.repo == .Failed {
			paint_repo_failure(state, buf, inner, id == .Status)
			return
		}
		msg := EMPTY_TEXT[id] if v.loaded else "Loading…"
		if v.filter != "" { msg = fmt.tprintf("Nothing matches \"%s\"", v.filter) }
		tui.buffer_set_string_truncated(buf, inner.x + 1, inner.y, msg, S.status, max(inner.width, 1) - 1)
	}
}

// paint_repo_failure explains, in the Status pane, why no repository is shown and
// what to do about it; the other lists just say there is none.
@(private = "file")
paint_repo_failure :: proc(state: ^App_State, buf: ^tui.Buffer, inner: tui.Rect, main_pane: bool) {
	w := max(inner.width, 1) - 1
	if !main_pane {
		tui.buffer_set_string_truncated(buf, inner.x + 1, inner.y, "No repository", S.status, w)
		return
	}
	y := u16(0)
	for line, i in repo_failure_lines(state) {
		style := S.header if i == 0 else S.status
		wrapped := word_wrap(line, int(w)) if line != "" else "\n"
		rest := wrapped
		for part in strings.split_lines_iterator(&rest) { // long sentences wrap to the pane instead of being cut off
			if y >= inner.height { return }
			tui.buffer_set_string_truncated(buf, inner.x + 1, inner.y + y, part, style, w)
			y += 1
		}
	}
}

@(private = "file")
paint_detail :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	dv := detail_view(state)
	para := tui.Paragraph{lines = dv.detail.lines, block = f.blocks[.Detail], scroll = dv.detail_scroll}
	if state.focus == .Detail {
		para.mark = detail_mark_range(dv) // the hunk the scroll is parked on
		para.mark_style = S.selection
	}
	tui.paragraph_render(para, buf, f.rects[.Detail])
	// The thumb overlays the paragraph's right border column: after it.
	scrollbar := tui.scrollbar_default()
	scrollbar.thumb_style = tui.style_fg(tui.STYLE_DEFAULT, S.accent)
	scrollbar.track_style = S.border
	tui.scrollbar_render(scrollbar, f.sb_state, buf, f.rects[.Detail])
}

// paint_title_activity writes what the app is busy with ("⟳ Pushing…") into the top
// border, at its right end: a fixed spot that does not move with the branch name.
// It is dropped when the border has no room left after the title.
@(private = "file")
paint_title_activity :: proc(state: ^App_State, buf: ^tui.Buffer) {
	label := activity_label(state)
	if label == "" { return }
	f := &state.frame
	title_end := int(f.area.x) + 2 + tui.string_width(f.outer_block.title)
	last := int(f.area.x) + int(f.area.width) - 2 // the last column before the corner
	w := tui.string_width(label)
	x := last - w // the label ends one column before `last`, which keeps a space before the corner
	if x - 1 <= title_end + 1 { return } // not even a gap of dashes after the title
	tui.buffer_set_string(buf, u16(x - 1), f.area.y, " ", S.border)
	tui.buffer_set_string(buf, u16(x), f.area.y, label, S.activity)
	tui.buffer_set_string(buf, u16(x + w), f.area.y, " ", S.border)
}

@(private = "file")
paint_status_bar :: proc(state: ^App_State, area: tui.Rect, buf: ^tui.Buffer) {
	if tui.rect_is_empty(area) { return }
	tui.buffer_fill(buf, area, ' ', S.status)

	// Right side: the last result, then the version. (What is running is in the title bar.)
	version := fmt.tprintf(" %s ", version_label())
	version_w := tui.string_width(version)
	msg := fmt.tprintf(" %s ", state.status) if state.status != "" else ""
	msg_style := S.status

	// The message may take up to half the bar, leaving the left half for hints.
	room := max(int(area.width) / 2 - version_w, 0)
	msg_w := min(tui.string_width(msg), room)
	right_w := version_w + msg_w
	if right_w >= int(area.width) { right_w = 0 }

	// The hints get what is left, so they are never drawn under the right-hand label.
	hints_width := max(int(area.width) - 1 - right_w, 0)
	if state.filtering {
		// The filter prompt takes the place of the hints: "/text".
		tui.buffer_set_string(buf, area.x + 1, area.y, "/", S.key, 1)
		prompt := tui.Rect{area.x + 2, area.y, u16(max(hints_width - 1, 0)), 1}
		tui.text_edit_render(&state.filter_edit, buf, prompt, S.status, true)
	} else {
		tui.hints_render(hint_bindings(state), buf, tui.Rect{area.x + 1, area.y, u16(hints_width), 1}, S.key, S.status)
	}
	if right_w == 0 { return }

	right_x := area.x + area.width - u16(right_w)
	tui.buffer_fill(buf, tui.Rect{right_x, area.y, u16(right_w), 1}, ' ', S.status)
	if msg_w > 0 { tui.buffer_set_string_truncated(buf, right_x, area.y, msg, msg_style, u16(msg_w)) }
	tui.buffer_set_string(buf, right_x + u16(msg_w), area.y, version, S.status)
}

// activity_label describes the most important running background job, with
// "+N" when others run too ("⟳ Pushing… +2"); "" when idle.
activity_label :: proc(state: ^App_State) -> string {
	if len(state.activity) == 0 { return "" }
	best := state.activity[0]
	for a in state.activity[1:] {
		if activity_priority(a.kind) > activity_priority(best.kind) { best = a }
	}

	text: string
	switch best.kind {
	case .None, .Root: text = "Opening repository"
	case .List: text = fmt.tprintf("Loading %s", LIST_NOUNS[best.view])
	case .Detail: text = fmt.tprintf("Loading %s", DETAIL_NOUNS[best.view])
	case .Stage: text = "Staging"
	case .Checkout: text = "Checking out"
	case .Commit: text = "Committing"
	case .Push: text = "Pushing"
	case .Pull: text = "Pulling"
	case .Discard: text = "Discarding changes"
	case .Init: text = "Creating the repository"
	case .Stash: text = "Working on a stash"
	case .Fetch: text = "Fetching"
	case .Last_Message: text = "Reading the last commit"
	case .Copy: text = "Copying"
	case .Branch: text = "Updating branches"
	}
	if len(state.activity) > 1 { return fmt.tprintf("⟳ %s… +%d", text, len(state.activity) - 1) }
	return fmt.tprintf("⟳ %s…", text)
}

// User-visible actions outrank background loads when choosing the label.
@(private = "file")
activity_priority :: proc(k: Task_Kind) -> int {
	switch k {
	case .Commit, .Push, .Pull, .Fetch: return 4
	case .Checkout, .Stage, .Discard, .Init, .Stash, .Branch: return 3
	case .List: return 2
	case .Detail, .Last_Message, .Copy: return 1
	case .None, .Root: return 0
	}
	return 0
}

@(private = "file")
LIST_NOUNS := [View_Id]string {
	.Status   = "changes",
	.Local    = "local branches",
	.Remote   = "remote branches",
	.Tags     = "tags",
	.Commits  = "commits",
	.Stashes  = "stashes",
}

@(private = "file")
DETAIL_NOUNS := [View_Id]string {
	.Status   = "diff",
	.Local    = "commit",
	.Remote   = "commit",
	.Tags     = "commit",
	.Commits  = "commit",
	.Stashes  = "stash",
}

@(private = "file")
paint_help_popup :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	rows := keymap_help_rows(&state.keymap)
	label_w, desc_w := 0, 0
	for row in rows {
		label_w = max(label_w, tui.string_width(row[0]))
		desc_w = max(desc_w, tui.string_width(row[1]))
	}
	width := clamp(u16(label_w + 2 + desc_w + 4), 30, max(area.width, 4) - 2) // fits the longest line when the terminal allows
	popup := tui.rect_centered(area, width, min(u16(len(rows) + 4), max(area.height, 3) - 2))
	tui.buffer_clear(buf, popup)
	block := tui.Block {
		title        = " Keybindings ",
		title_style  = S.title,
		border_style = .Rounded,
		border_color = S.border,
		focused      = true,
		focus_color  = S.accent,
	}
	tui.block_render(block, buf, popup)
	inner := tui.block_inner(block, popup)
	if inner.height < 2 { return }

	// The last inner row is a footer; the rest shows `visible` rows from help_scroll.
	visible := int(inner.height) - 1
	state.help_scroll = clamp(state.help_scroll, 0, max(len(rows) - visible, 0))
	for i in 0 ..< min(visible, len(rows) - state.help_scroll) {
		row := rows[state.help_scroll + i]
		y := inner.y + u16(i)
		tui.buffer_set_string(buf, inner.x + 1, y, row[0], S.key, inner.width)
		tui.buffer_set_string(buf, inner.x + 1 + u16(label_w) + 2, y, row[1], tui.STYLE_DEFAULT, inner.width)
	}
	footer := "Esc close  ·  keys are set in the config file"
	if len(rows) > visible { footer = fmt.tprintf("↑/↓ scroll (%d-%d of %d)  ·  Esc close", state.help_scroll + 1, min(state.help_scroll + visible, len(rows)), len(rows)) }
	tui.buffer_set_string_truncated(buf, inner.x + 1, tui.rect_bottom(inner) - 1, footer, S.status, inner.width - 1)
}

// paint_modal draws the centred confirmation / message dialog.
@(private = "file")
paint_modal :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	m := &state.confirm_modal
	if m.kind == .Commit {
		paint_commit_form(state, buf, area)
		return
	}
	if m.kind == .Palette {
		paint_palette(state, buf, area)
		return
	}
	if m.kind == .Input {
		paint_input_form(state, buf, area)
		return
	}
	width := clamp(u16(64), 24, max(area.width, 4) - 2)
	text_w := int(width) - 4
	wrapped := word_wrap(m.body, text_w)
	lines := tui.paragraph_index({tui.Span{wrapped, tui.STYLE_DEFAULT}}, text_w, context.temp_allocator)
	height := min(u16(len(lines.lines)) + 4, max(area.height, 3) - 2)
	popup := tui.rect_centered(area, width, height)
	tui.buffer_clear(buf, popup)
	block := tui.Block {
		title          = m.title,
		title_style    = S.title,
		border_style   = .Rounded,
		border_color   = S.border,
		focused        = true,
		focus_color    = S.accent,
	}
	tui.block_render(block, buf, popup)
	inner := tui.block_inner(block, popup)
	if inner.height < 2 { return }
	body := tui.Rect{inner.x + 1, inner.y, max(inner.width, 2) - 2, inner.height - 1}
	tui.paragraph_render(tui.Paragraph{lines = lines.lines}, buf, body)
	hint := "Enter ok"
	if m.kind == .Confirm { hint = "y yes   n/Esc no" if m.strict else "y/Enter yes   n/Esc no" }
	tui.buffer_set_string(buf, inner.x + 1, tui.rect_bottom(inner) - 1, hint, S.key, inner.width)
}

// COMMIT_HINTS are shown in the status bar while the commit form is open.
@(private = "file")
STRICT_CONFIRM_HINTS := []Binding {
	{label = "y", desc = "yes"},
	{label = "n/Esc", desc = "no"},
}

INPUT_HINTS := []Binding {
	{label = "Enter", desc = "create"},
	{label = "Esc", desc = "cancel"},
}

AMEND_HINTS := []Binding {
	{label = "Enter", desc = "amend"},
	{label = "Alt+Enter", desc = "newline"},
	{label = "Tab", desc = "switch field"},
	{label = "Esc", desc = "cancel"},
}

COMMIT_HINTS := []Binding {
	{label = "Enter", desc = "commit"},
	{label = "Alt+Enter", desc = "newline"},
	{label = "Tab", desc = "switch field"},
	{label = "Esc", desc = "cancel"},
}

// hint_bindings returns the bindings worth advertising right now: a dialog's
// own keys while it is open, otherwise the configured hints that apply here
// (the same test apply_action uses). Allocated from the frame's temp allocator.
hint_bindings :: proc(state: ^App_State) -> []Binding {
	if state.confirm_modal.kind == .Commit { return AMEND_HINTS if state.confirm_modal.form.amend else COMMIT_HINTS }
	if state.confirm_modal.kind == .Palette { return PALETTE_HINTS }
	if state.confirm_modal.kind == .Input { return INPUT_HINTS }
	if state.confirm_modal.kind == .Confirm && state.confirm_modal.strict { return STRICT_CONFIRM_HINTS }
	if state.confirm_modal.kind != .None || state.show_help { return key_bindings(state) }
	out := make([dynamic]Binding, 0, len(state.keymap.hints) + 1, context.temp_allocator)
	if focused_list_filter(state) != "" { append(&out, Binding{label = "Esc", desc = "clear filter"}) } // first: it is what Esc does now
	for h_ in state.keymap.hints {
		h := h_
		if !action_available(state, h.action) { continue }
		if h.action == .Activate {
			#partial switch context_pane(state) {
			case .Status: h.desc = "stage"
			case .Stash: h.desc = "apply"
			case: h.desc = "checkout"
			}
		}
		if h.action == .Copy {
			#partial switch context_pane(state) {
			case .Status: h.desc = "copy path"
			case .Stash: h.desc = "copy name"
			case .Branches: h.desc = "copy name"
			case: h.desc = "copy hash"
			}
		}
		if h.action == .Delete {
			#partial switch context_pane(state) {
			case .Status: h.desc = "discard"
			case .Stash: h.desc = "drop"
			case: h.desc = "delete"
			}
		}
		if h.action == .Branch_New && context_pane(state) != .Branches { continue }
		if h.action == .Maximize && state.maximized { h.desc = "restore" }
		append(&out, h)
	}
	return out[:]
}

// word_wrap breaks text into lines of at most `width` columns at spaces.
// Existing newlines are kept; a word longer than a line is left for the
// paragraph's hard wrap. The result is allocated from the temp allocator.
word_wrap :: proc(text: string, width: int) -> string {
	sb := strings.builder_make(context.temp_allocator)
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		col := 0
		for word in strings.split(line, " ", context.temp_allocator) {
			w := tui.string_width(word)
			if col > 0 && col + 1 + w > width {
				strings.write_byte(&sb, '\n')
				col = 0
			} else if col > 0 {
				strings.write_byte(&sb, ' ')
				col += 1
			}
			strings.write_string(&sb, word)
			col += w
		}
		strings.write_byte(&sb, '\n')
	}
	return strings.to_string(sb)
}

// paint_commit_form draws the commit overlay: subject, description, errors
// and a one-line key hint.
@(private = "file")
paint_commit_form :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	form := &state.confirm_modal.form
	width := clamp(u16(72), 30, max(area.width, 4) - 2)
	inner_w := int(width) - 4

	err_lines: tui.Paragraph_Lines
	if form.error != "" {
		err_lines = tui.paragraph_index({tui.Span{word_wrap(form.error, inner_w), S.untracked}}, inner_w, context.temp_allocator)
	}
	err_h := min(len(err_lines.lines), 4)
	note_h := 1 if form.note != "" else 0
	height := min(u16(2 + 3 + 7 + err_h + 1 + note_h), max(area.height, 3) - 2)
	popup := tui.rect_centered(area, width, height)
	tui.buffer_clear(buf, popup)

	outer := tui.Block{title = state.confirm_modal.title, title_style = S.title, border_style = .Rounded, border_color = S.border, focused = true, focus_color = S.accent}
	tui.block_render(outer, buf, popup)
	inner := tui.block_inner(outer, popup)
	if inner.height < 5 { return }

	// subject (3 rows) | description (rest) | error | hint
	hint_h := u16(1)
	subject_rect := tui.Rect{inner.x, inner.y, inner.width, 3}
	body_h := inner.height - 3 - hint_h - u16(err_h) - u16(note_h)
	body_rect := tui.Rect{inner.x, inner.y + 3, inner.width, max(body_h, 3)}
	err_rect := tui.Rect{inner.x + 1, body_rect.y + body_rect.height, inner.width - 2, u16(err_h)}
	hint_y := tui.rect_bottom(inner) - 1

	subject_block := commit_field_block(" Subject ", form.field == .Subject && !form.busy)
	subject_block.subtitle = fmt.tprintf(" %d ", len(form.subject.text))
	subject_block.subtitle_style = S.status
	body_block := commit_field_block(" Description ", form.field == .Body && !form.busy)
	tui.block_render(subject_block, buf, subject_rect)
	tui.block_render(body_block, buf, body_rect)
	tui.text_edit_render(&form.subject, buf, tui.block_inner(subject_block, subject_rect), tui.STYLE_DEFAULT, form.field == .Subject && !form.busy)
	tui.text_edit_render(&form.body, buf, tui.block_inner(body_block, body_rect), tui.STYLE_DEFAULT, form.field == .Body && !form.busy)

	if err_h > 0 { tui.paragraph_render(tui.Paragraph{lines = err_lines.lines}, buf, err_rect) }
	verb, doing := "commit", "Committing…"
	if form.amend { verb, doing = "amend", "Amending…" }
	hint := doing if form.busy else fmt.tprintf("Enter %s  Alt+Enter newline  Tab switch  Esc cancel", verb)
	tui.buffer_set_string_truncated(buf, inner.x + 1, hint_y, hint, S.key, inner.width - 1)
	if form.note != "" && hint_y > inner.y {
		tui.buffer_set_string_truncated(buf, inner.x + 1, hint_y - 1, form.note, S.activity, inner.width - 1)
	}
}

commit_field_block :: proc(title: string, focused: bool) -> tui.Block {
	return tui.Block {
		title          = title,
		title_style    = S.title,
		border_style   = .Plain,
		border_color   = S.border,
		focused        = focused,
		focus_color    = S.accent,
		focused_border = .Thick,
	}
}
