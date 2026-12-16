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

FOCUS_NAMES := [Panel]string {
	.List    = "  List ",
	.Commits = "  Commits ",
	.Detail  = "  Detail ",
}

// ── Rendering ────────────────────────────────────────────────────────────────

// Frame is the computed geometry of one frame: every rect, block and derived
// value a paint step needs. compute_frame produces it; render_frame paints it.
Frame :: struct {
	// Rects: where things go.
	area:              tui.Rect,
	tab_rect:          tui.Rect,
	subtab_rect:       tui.Rect, // Refs / Tags bar inside the list pane (Branches tab only)
	list_rect:         tui.Rect, // outer rect of the main list pane
	list_inner_rect:   tui.Rect, // where the list rows are drawn
	commits_rect:      tui.Rect, // Branches tab only; empty elsewhere
	commits_inner_rect: tui.Rect,
	detail_rect:       tui.Rect,
	status_rect:       tui.Rect,

	// Blocks: border + title for the panes that have one.
	outer_block:       tui.Block,
	list_block:        tui.Block,
	commits_block:     tui.Block,
	detail_block:      tui.Block,

	diff_height:       int, // visible rows of the detail pane
	sb_state:          tui.Scrollbar_State,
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
	tab := active_tab(state)

	// ── Outer frame (title + border)
	f.outer_block = tui.Block {
		title        = state.title if state.title != "" else " gitgud ",
		title_style  = STYLE_TITLE,
		border_style = .Rounded,
		border_color = STYLE_BORDER,
	}
	inner := tui.block_inner(f.outer_block, area)

	// ── Vertical split: tab bar | content | status bar
	v_rects := tui.layout_split(
		tui.layout_vertical({tui.Length(1), tui.Fill(1), tui.Length(1)}),
		inner,
		context.temp_allocator,
	)
	f.tab_rect = v_rects[0]
	content := v_rects[1]
	f.status_rect = v_rects[2]

	// ── Horizontal split: left column | detail
	//   Branches tab:  left = refs (top) over commits (bottom)
	//   other tabs:    left = the list
	h_rects := tui.layout_split(
		tui.layout_horizontal([]tui.Constraint{tui.Percentage(38), tui.Fill(1)}),
		content,
		context.temp_allocator,
	)
	left := h_rects[0]
	f.detail_rect = h_rects[1]
	if tab == .Branches {
		l_rects := tui.layout_split(
			tui.layout_vertical([]tui.Constraint{tui.Percentage(40), tui.Fill(1)}),
			left,
			context.temp_allocator,
		)
		f.list_rect, f.commits_rect = l_rects[0], l_rects[1]
	} else {
		f.list_rect = left
	}

	// ── Blocks (focused panes draw a thick cyan border)
	lid, did := list_view_id(state), detail_view_id(state)
	list_title := LIST_TITLES[lid]
	f.list_block = pane_block(list_title, state.focus == .List)
	f.detail_block = pane_block(DETAIL_TITLES[did], state.focus == .Detail)
	if tab == .Branches {
		f.commits_block = pane_block(commits_title(state), state.focus == .Commits)
	}

	// ── Inner rects. The refs pane spends its first row on the Branches / Tags bar.
	f.list_inner_rect = tui.block_inner(f.list_block, f.list_rect)
	if tab == .Branches && f.list_inner_rect.height > 0 {
		f.subtab_rect = tui.Rect{f.list_inner_rect.x, f.list_inner_rect.y, f.list_inner_rect.width, 1}
		f.list_inner_rect.y += 1
		f.list_inner_rect.height -= 1
	}
	if tab == .Branches { f.commits_inner_rect = tui.block_inner(f.commits_block, f.commits_rect) }
	f.diff_height = int(tui.block_inner(f.detail_block, f.detail_rect).height)

	// Keep the scroll offset within the content (also after a resize).
	dv := detail_view(state)
	dv.detail_scroll = clamp(dv.detail_scroll, 0, diff_max_scroll(state))
	f.sb_state = tui.Scrollbar_State {
		content_length = len(dv.detail.lines),
		viewport_size  = f.diff_height,
		position       = dv.detail_scroll,
	}
}

// commits_title names the ref whose log the commit pane shows.
@(private = "file")
commits_title :: proc(state: ^App_State) -> string {
	ref := state.views[.Commits].list_ref
	for prefix in ([]string{"refs/heads/", "refs/remotes/", "refs/tags/"}) {
		if len(ref) > len(prefix) && ref[:len(prefix)] == prefix {
			return fmt.tprintf(" Commits · %s ", ref[len(prefix):])
		}
	}
	return " Commits "
}

// render_frame paints the frame back-to-front. Panes draw disjoint rects, so
// their order is free; where areas overlap later wins, so each pane proc keeps
// its own overlays (the scrollbar over the detail border) and popups paint last.
@(private = "file")
render_frame :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	tui.block_render(f.outer_block, buf, f.area)
	tui.tabs_render(state.tabs, buf, f.tab_rect, &state.tabs_state)

	lid := list_view_id(state)
	paint_list(state, buf, lid, f.list_block, f.list_rect, f.list_inner_rect)
	if active_tab(state) == .Branches {
		tui.tabs_render(state.subtabs, buf, f.subtab_rect, &state.subtabs_state)
		paint_list(state, buf, .Commits, f.commits_block, f.commits_rect, f.commits_inner_rect)
	}
	paint_detail(state, buf)
	paint_status_bar(state, f.status_rect, buf)

	if state.show_help { paint_help_popup(buf, f.area) }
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
		tui.Paragraph{lines = dv.detail.lines, block = f.detail_block, scroll = dv.detail_scroll},
		buf,
		f.detail_rect,
	)
	// The thumb overlays the paragraph's right border column: after it.
	tui.scrollbar_render(tui.scrollbar_default(), f.sb_state, buf, f.detail_rect)
}

@(private = "file")
paint_status_bar :: proc(state: ^App_State, area: tui.Rect, buf: ^tui.Buffer) {
	if tui.rect_is_empty(area) { return }
	tui.buffer_fill(buf, area, ' ', STYLE_STATUS)

	table := hint_bindings(state)
	hints_area := tui.Rect{area.x + 1, area.y, area.width - 1 if area.width > 0 else 0, 1}
	tui.hints_render(table, buf, hints_area, STYLE_KEY, STYLE_STATUS)

	// Right-aligned indicator: busy spinner, last task result, or focused panel.
	focus_str := FOCUS_NAMES[state.focus]
	if state.pending > 0 {
		focus_str = " ⟳ git… "
	} else if state.status != "" {
		focus_str = fmt.tprintf(" %s ", state.status)
	}
	half := area.width / 2
	if tui.string_width(focus_str) > int(half) {
		tui.buffer_fill(buf, tui.Rect{area.x + area.width - half, area.y, half, 1}, ' ', STYLE_STATUS)
		tui.buffer_set_string_truncated(buf, area.x + area.width - half, area.y, focus_str, STYLE_STATUS, half)
		return
	}
	focus_len := u16(tui.string_width(focus_str))
	if focus_len + 2 <= area.width {
		tui.buffer_set_string(
			buf,
			area.x + area.width - focus_len,
			area.y,
			focus_str,
			tui.style_bold(tui.style_fg(STYLE_STATUS, .Cyan)),
		)
	}
}

@(private = "file")
paint_help_popup :: proc(buf: ^tui.Buffer, area: tui.Rect) {
	rows := 0
	for b in BINDINGS { if b.label != "" { rows += 1 } }
	popup := tui.rect_centered(area, 34, u16(rows + 4))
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
	y := inner.y
	for b in BINDINGS {
		if b.label == "" || y >= tui.rect_bottom(inner) { continue }
		tui.buffer_set_string(buf, inner.x + 1, y, b.label, STYLE_KEY, inner.width)
		tui.buffer_set_string(buf, inner.x + 10, y, b.desc, tui.STYLE_DEFAULT, inner.width)
		y += 1
	}
	tui.buffer_set_string(buf, inner.x + 1, tui.rect_bottom(inner) - 1, "Esc to close", STYLE_STATUS, inner.width)
}


// paint_modal draws the centred confirmation / message dialog.
@(private = "file")
paint_modal :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	m := &state.modal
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

// hint_bindings returns the bindings worth advertising right now: a dialog's
// own keys while it is open, otherwise everything except actions that do
// nothing here. Allocated from the frame's temp allocator.
@(private = "file")
hint_bindings :: proc(state: ^App_State) -> []Binding {
	if state.modal.kind != .None || state.show_help { return key_bindings(state) }
	tab := active_tab(state)
	out := make([dynamic]Binding, 0, len(BINDINGS), context.temp_allocator)
	for b in BINDINGS {
		#partial switch b.action {
		case .Sub_Prev, .Sub_Next: if tab != .Branches { continue }
		case .Stage: if tab != .Status { continue }
		case .Activate: if tab != .Branches || state.focus != .List { continue }
		}
		append(&out, b)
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
