package app

import "core:fmt"
import "core:strings"

import "../prof"
import "../tui"

// ── Colour palette ──────────────────────────────────────────────────────────

STYLE_HEADER  :: tui.Style{fg = .Bright_White, mods = {.Bold}}
STYLE_BORDER  :: tui.Style{fg = .Bright_Black}
STYLE_TITLE   :: tui.Style{fg = .Cyan, mods = {.Bold}}
STYLE_STATUS  :: tui.Style{fg = .Bright_Black}
STYLE_KEY     :: tui.Style{fg = .Yellow, mods = {.Bold}}
STYLE_SECTION :: tui.Style{fg = .Blue, mods = {.Bold}}
STYLE_STAGED  :: tui.Style{fg = .Green}
STYLE_CHANGED :: tui.Style{fg = .Yellow}

STYLE_DIFF_ADD  :: tui.Style{fg = .Green}
STYLE_DIFF_REM  :: tui.Style{fg = .Red}
STYLE_DIFF_HDR  :: tui.Style{fg = .Cyan, mods = {.Bold}}
STYLE_DIFF_META :: tui.Style{fg = .Bright_Black}
STYLE_DIFF_HUNK :: tui.Style{fg = .Cyan}
STYLE_COMMIT    :: tui.Style{fg = .Yellow, mods = {.Bold}}
STYLE_COMMIT_ROW :: tui.Style{fg = .Cyan}
STYLE_UNTRACKED :: tui.Style{fg = .Red}
STYLE_BRANCH_CURRENT :: tui.Style{fg = .Green, mods = {.Bold}}
STYLE_REMOTE    :: tui.Style{fg = .Magenta}
STYLE_CONFLICT  :: tui.Style{fg = .Red, mods = {.Bold}}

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

	ref_tab_rects: [Ref_Tab]tui.Rect, // the clickable "Branches · Tags" labels in the Branches title

	diff_height:   int, // visible rows of the detail pane
	sb_state:      tui.Scrollbar_State,
}

// render draws the whole UI for `state` into `buf` in two phases:
// compute geometry/state first (no buffer writes), then paint back-to-front.
render :: proc(state: ^App_State, buf: ^tui.Buffer) {
	prof.scope(#procedure)
	compute_frame(state, buf.area)
	render_frame(state, buf)
}

@(private = "file")
pane_block :: proc(title: string, focused: bool) -> tui.Block {
	return tui.Block {
		title          = title,
		title_style    = STYLE_TITLE,
		border_style   = .Plain,
		border_color   = STYLE_BORDER,
		focused        = focused,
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
		title_style  = STYLE_TITLE,
		border_style = .Rounded,
		border_color = STYLE_BORDER,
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
	// focused list is taller than the others (an accordion, as in lazygit).
	if state.zoom {
		f.rects[.Detail] = content
	} else {
		h_rects := tui.layout_split(
			tui.layout_horizontal([]tui.Constraint{tui.Percentage(u16(clamp(state.left_width, 15, 85))), tui.Fill(1)}),
			content,
			context.temp_allocator,
		)
		f.rects[.Detail] = h_rects[1]
		rows := tui.layout_split(tui.layout_vertical(pane_constraints(state, int(h_rects[0].height))), h_rects[0], context.temp_allocator)
		for p in Panel {
			if p != .Detail { f.rects[p] = rows[int(p)] }
		}
	}

	// ── Blocks (the focused pane draws a thick cyan border) and inner rects.
	did := detail_view_id(state)
	f.blocks[.Status] = pane_block(pane_title(state, .Status, ""), state.focus == .Status)
	f.blocks[.Branches] = pane_block("", state.focus == .Branches) // the title is drawn by paint_refs_title
	f.blocks[.Commits] = pane_block(pane_title(state, .Commits, commits_suffix(state)), state.focus == .Commits)
	f.blocks[.Stash] = pane_block(pane_title(state, .Stash, ""), state.focus == .Stash)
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

// pane_constraints splits the left column's height between the four lists:
// the pane in focus takes what the others leave, and the others get
// `height / (weight + 3)` rows (at least 4: a border pair and two rows).
pane_constraints :: proc(state: ^App_State, height: int) -> []tui.Constraint {
	cs := make([]tui.Constraint, 4, context.temp_allocator)
	if height < 14 { // too short for an accordion: share equally
		for &c in cs { c = tui.Fill(1) }
		return cs
	}
	small := max(height / (clamp(state.focus_weight, 1, 10) + 3), 4)
	if height - 3 * small < 6 { small = max((height - 6) / 3, 3) }
	focused := context_pane(state)
	for &c, i in cs { c = tui.Fill(1) if Panel(i) == focused else tui.Length(u16(small)) }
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

// commits_suffix names the ref whose log the Commits pane shows: " · main".
@(private = "file")
commits_suffix :: proc(state: ^App_State) -> string {
	ref := state.views[.Commits].list_ref
	for prefix in ([]string{"refs/heads/", "refs/remotes/", "refs/tags/"}) {
		if len(ref) > len(prefix) && ref[:len(prefix)] == prefix { return fmt.tprintf(" · %s", ref[len(prefix):]) }
	}
	return ""
}

// layout_refs_title positions the "Branches · Tags" labels drawn into the top
// border of the Branches pane (and stores their rects for mouse clicks).
@(private = "file")
layout_refs_title :: proc(state: ^App_State) {
	f := &state.frame
	rect := f.rects[.Branches]
	if rect.width < 24 || rect.height < 2 { return }
	x := rect.x + 2
	if key := pane_key(state, .Branches); key != "" { x += u16(tui.string_width(key)) + 2 } else { x += 1 }
	for t in Ref_Tab {
		w := u16(tui.string_width(REF_TAB_NAMES[t]))
		f.ref_tab_rects[t] = tui.Rect{x, rect.y, w, 1}
		x += w + 3 // " · "
	}
}

@(private = "file")
REF_TAB_NAMES := [Ref_Tab]string {
	.Branches = "Branches",
	.Tags     = "Tags",
}

// paint_refs_title writes " 2 Branches · Tags " into the Branches border, the
// active tab highlighted: tabs live in the title, so they cost no row.
@(private = "file")
paint_refs_title :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	rect := f.rects[.Branches]
	if rect.width < 24 || rect.height < 2 { return }
	// Same position as a Block title: a space after the corner, then " title ".
	x := tui.buffer_set_string(buf, rect.x + 1, rect.y, "  ", STYLE_BORDER)
	if key := pane_key(state, .Branches); key != "" {
		x = tui.buffer_set_string(buf, x, rect.y, key, STYLE_TITLE)
		x = tui.buffer_set_string(buf, x, rect.y, " ", STYLE_BORDER)
	}
	for t in Ref_Tab {
		style := STYLE_TITLE if t == state.refs_tab else STYLE_STATUS
		x = tui.buffer_set_string(buf, x, rect.y, REF_TAB_NAMES[t], style)
		if t != max(Ref_Tab) { x = tui.buffer_set_string(buf, x, rect.y, " · ", STYLE_STATUS) }
	}
	tui.buffer_set_string(buf, x, rect.y, " ", STYLE_BORDER)
}

// render_frame paints the frame back-to-front. Panes draw disjoint rects, so
// their order is free; where areas overlap later wins, so each pane proc keeps
// its own overlays (the scrollbar over the diff border) and popups paint last.
@(private = "file")
render_frame :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	tui.block_render(f.outer_block, buf, f.area)
	for p in Panel {
		if p == .Detail { continue }
		paint_list(state, buf, pane_view_id(state, p), f.blocks[p], f.rects[p], f.inners[p])
	}
	paint_refs_title(state, buf)
	paint_detail(state, buf)
	paint_status_bar(state, f.status_rect, buf)

	if state.show_help { paint_help_popup(state, buf, f.area) }
	if state.modal.kind != .None { paint_modal(state, buf, f.area) }
}

// paint_list draws one list pane: its border, rows and the empty / loading note.
@(private = "file")
paint_list :: proc(state: ^App_State, buf: ^tui.Buffer, id: View_Id, block: tui.Block, rect, inner: tui.Rect) {
	v := &state.views[id]
	tui.block_render(block, buf, rect)
	tui.list_render(tui.list_new(v.items), buf, inner, &v.list_state)

	if len(v.items) == 0 && !tui.rect_is_empty(inner) {
		msg := EMPTY_TEXT[id] if v.loaded else "Loading…"
		tui.buffer_set_string_truncated(buf, inner.x + 1, inner.y, msg, STYLE_STATUS, max(inner.width, 1) - 1)
	}
}

@(private = "file")
paint_detail :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	dv := detail_view(state)
	tui.paragraph_render(
		tui.Paragraph{lines = dv.detail.lines, block = f.blocks[.Detail], scroll = dv.detail_scroll},
		buf,
		f.rects[.Detail],
	)
	// The thumb overlays the paragraph's right border column: after it.
	tui.scrollbar_render(tui.scrollbar_default(), f.sb_state, buf, f.rects[.Detail])
}

@(private = "file")
paint_status_bar :: proc(state: ^App_State, area: tui.Rect, buf: ^tui.Buffer) {
	if tui.rect_is_empty(area) { return }
	tui.buffer_fill(buf, area, ' ', STYLE_STATUS)

	table := hint_bindings(state)
	hints_area := tui.Rect{area.x + 1, area.y, area.width - 1 if area.width > 0 else 0, 1}
	tui.hints_render(table, buf, hints_area, STYLE_KEY, STYLE_STATUS)

	// Right side: what the app is busy with (or else the last result), then the version.
	version := fmt.tprintf(" %s ", version_label())
	version_w := tui.string_width(version)
	msg, msg_style := "", STYLE_STATUS
	if label := activity_label(state); label != "" {
		msg, msg_style = fmt.tprintf(" %s ", label), tui.style_bold(tui.style_fg(STYLE_STATUS, .Cyan))
	} else if state.status != "" {
		msg = fmt.tprintf(" %s ", state.status)
	}

	// The message may take up to half the bar, leaving the left half for hints.
	room := max(int(area.width) / 2 - version_w, 0)
	msg_w := min(tui.string_width(msg), room)
	right_w := version_w + msg_w
	if right_w >= int(area.width) { return }
	right_x := area.x + area.width - u16(right_w)
	tui.buffer_fill(buf, tui.Rect{right_x, area.y, u16(right_w), 1}, ' ', STYLE_STATUS)
	if msg_w > 0 { tui.buffer_set_string_truncated(buf, right_x, area.y, msg, msg_style, u16(msg_w)) }
	tui.buffer_set_string(buf, right_x + u16(msg_w), area.y, version, STYLE_STATUS)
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
	}
	if len(state.activity) > 1 { return fmt.tprintf("⟳ %s… +%d", text, len(state.activity) - 1) }
	return fmt.tprintf("⟳ %s…", text)
}

// User-visible actions outrank background loads when choosing the label.
@(private = "file")
activity_priority :: proc(k: Task_Kind) -> int {
	switch k {
	case .Commit, .Push, .Pull: return 4
	case .Checkout, .Stage: return 3
	case .List: return 2
	case .Detail: return 1
	case .None, .Root: return 0
	}
	return 0
}

@(private = "file")
LIST_NOUNS := [View_Id]string {
	.Status   = "changes",
	.Branches = "branches",
	.Tags     = "tags",
	.Commits  = "commits",
	.Stashes  = "stashes",
}

@(private = "file")
DETAIL_NOUNS := [View_Id]string {
	.Status   = "diff",
	.Branches = "commit",
	.Tags     = "commit",
	.Commits  = "commit",
	.Stashes  = "stash",
}

@(private = "file")
paint_help_popup :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	rows := keymap_help_rows(&state.keymap)
	label_w := 0
	for row in rows { label_w = max(label_w, tui.string_width(row[0])) }
	width := clamp(u16(label_w + 2 + 36), 30, max(area.width, 4) - 2)
	popup := tui.rect_centered(area, width, min(u16(len(rows) + 4), max(area.height, 3) - 2))
	tui.buffer_clear(buf, popup)
	block := tui.Block {
		title        = " Keybindings ",
		title_style  = STYLE_TITLE,
		border_style = .Rounded,
		border_color = STYLE_BORDER,
		focused      = true,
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
		tui.buffer_set_string(buf, inner.x + 1, y, row[0], STYLE_KEY, inner.width)
		tui.buffer_set_string(buf, inner.x + 1 + u16(label_w) + 2, y, row[1], tui.STYLE_DEFAULT, inner.width)
	}
	footer := "Esc close  ·  keys are set in the config file"
	if len(rows) > visible { footer = fmt.tprintf("↑/↓ scroll (%d-%d of %d)  ·  Esc close", state.help_scroll + 1, min(state.help_scroll + visible, len(rows)), len(rows)) }
	tui.buffer_set_string_truncated(buf, inner.x + 1, tui.rect_bottom(inner) - 1, footer, STYLE_STATUS, inner.width - 1)
}

// paint_modal draws the centred confirmation / message dialog.
@(private = "file")
paint_modal :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	m := &state.modal
	if m.kind == .Commit {
		paint_commit_form(state, buf, area)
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
		title_style    = STYLE_TITLE,
		border_style   = .Rounded,
		border_color   = STYLE_BORDER,
		focused        = true,
	}
	tui.block_render(block, buf, popup)
	inner := tui.block_inner(block, popup)
	if inner.height < 2 { return }
	body := tui.Rect{inner.x + 1, inner.y, max(inner.width, 2) - 2, inner.height - 1}
	tui.paragraph_render(tui.Paragraph{lines = lines.lines}, buf, body)
	hint := "y/Enter yes   n/Esc no" if m.kind == .Confirm else "Enter ok"
	tui.buffer_set_string(buf, inner.x + 1, tui.rect_bottom(inner) - 1, hint, STYLE_KEY, inner.width)
}

// COMMIT_HINTS are shown in the status bar while the commit form is open.
@(private = "file")
COMMIT_HINTS := []Binding {
	{label = "Enter", desc = "commit"},
	{label = "Alt+Enter", desc = "newline"},
	{label = "Tab", desc = "switch field"},
	{label = "Esc", desc = "cancel"},
}

// hint_bindings returns the bindings worth advertising right now: a dialog's
// own keys while it is open, otherwise the configured hints that apply here
// (the same test apply_action uses). Allocated from the frame's temp allocator.
@(private = "file")
hint_bindings :: proc(state: ^App_State) -> []Binding {
	if state.modal.kind == .Commit { return COMMIT_HINTS }
	if state.modal.kind != .None || state.show_help { return key_bindings(state) }
	out := make([dynamic]Binding, 0, len(state.keymap.hints), context.temp_allocator)
	for h_ in state.keymap.hints {
		h := h_
		if !action_available(state, h.action) { continue }
		if h.action == .Activate { h.desc = "stage" if context_pane(state) == .Status else "checkout" }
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
	form := &state.modal.form
	width := clamp(u16(72), 30, max(area.width, 4) - 2)
	inner_w := int(width) - 4

	err_lines: tui.Paragraph_Lines
	if form.error != "" {
		err_lines = tui.paragraph_index({tui.Span{word_wrap(form.error, inner_w), STYLE_UNTRACKED}}, inner_w, context.temp_allocator)
	}
	err_h := min(len(err_lines.lines), 4)
	height := min(u16(2 + 3 + 7 + err_h + 1), max(area.height, 3) - 2)
	popup := tui.rect_centered(area, width, height)
	tui.buffer_clear(buf, popup)

	outer := tui.Block{title = state.modal.title, title_style = STYLE_TITLE, border_style = .Rounded, border_color = STYLE_BORDER, focused = true}
	tui.block_render(outer, buf, popup)
	inner := tui.block_inner(outer, popup)
	if inner.height < 5 { return }

	// subject (3 rows) | description (rest) | error | hint
	hint_h := u16(1)
	subject_rect := tui.Rect{inner.x, inner.y, inner.width, 3}
	body_h := inner.height - 3 - hint_h - u16(err_h)
	body_rect := tui.Rect{inner.x, inner.y + 3, inner.width, max(body_h, 3)}
	err_rect := tui.Rect{inner.x + 1, body_rect.y + body_rect.height, inner.width - 2, u16(err_h)}
	hint_y := tui.rect_bottom(inner) - 1

	subject_block := commit_field_block(" Subject ", form.field == .Subject && !form.busy)
	subject_block.subtitle = fmt.tprintf(" %d ", len(form.subject.text))
	subject_block.subtitle_style = STYLE_STATUS
	body_block := commit_field_block(" Description ", form.field == .Body && !form.busy)
	tui.block_render(subject_block, buf, subject_rect)
	tui.block_render(body_block, buf, body_rect)
	tui.text_edit_render(&form.subject, buf, tui.block_inner(subject_block, subject_rect), tui.STYLE_DEFAULT, form.field == .Subject && !form.busy)
	tui.text_edit_render(&form.body, buf, tui.block_inner(body_block, body_rect), tui.STYLE_DEFAULT, form.field == .Body && !form.busy)

	if err_h > 0 { tui.paragraph_render(tui.Paragraph{lines = err_lines.lines}, buf, err_rect) }
	hint := "Committing…" if form.busy else "Enter commit  Alt+Enter newline  Tab switch  Esc cancel"
	tui.buffer_set_string_truncated(buf, inner.x + 1, hint_y, hint, STYLE_KEY, inner.width - 1)
}

@(private = "file")
commit_field_block :: proc(title: string, focused: bool) -> tui.Block {
	return tui.Block {
		title          = title,
		title_style    = STYLE_TITLE,
		border_style   = .Plain,
		border_color   = STYLE_BORDER,
		focused        = focused,
		focused_border = .Thick,
	}
}
