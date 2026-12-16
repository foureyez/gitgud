package app

import "core:fmt"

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

// ── Rendering ────────────────────────────────────────────────────────────────

// Frame is the computed geometry of one frame: every rect, block and derived
// value a paint step needs. compute_frame produces it; paint consumes it.
Frame :: struct {
	area:              tui.Rect,
	tab_rect:          tui.Rect,
	files_rect:        tui.Rect,
	diff_rect:         tui.Rect,
	status_rect:       tui.Rect,
	files_inner_rect:  tui.Rect,

  // Blocks: If rects need a border + title 
	outer_block:  tui.Block,
	files_block:  tui.Block,
	diff_block:   tui.Block,

	diff_height:  int,
	sb_state:     tui.Scrollbar_State,
}

// render draws the whole UI for `state` into `buf` in two phases:
// compute geometry/state first (no buffer writes), then paint back-to-front.
render :: proc(state: ^App_State, buf: ^tui.Buffer) {
	prof.scope(#procedure)
	compute_frame(state, buf.area)
	render_frame(state, buf)
}

@(private = "file")
compute_frame :: proc(state: ^App_State, area: tui.Rect) {
	f := &state.frame
	f.area = area

	// ── Outer frame (title + border)
	f.outer_block = tui.Block {
		title        = " gitgud ",
		title_style  = STYLE_TITLE,
		border_style = .Rounded,
		border_color = STYLE_BORDER,
	}
	inner := tui.block_inner(f.outer_block, area)

	// ── Vertical split ──
  // | tab-bar (1 row)    | 
  // | main content       | 
  // | status bar (1 row) |
	v_rects := tui.layout_split(
		tui.layout_vertical({tui.Length(1), tui.Fill(1), tui.Length(1)}),
		inner,
		context.temp_allocator,
	)
	f.tab_rect = v_rects[0]
	content_area := v_rects[1]
	f.status_rect = v_rects[2]

	// ── Horizontal split ── 
  // | file list(38%) |     diff view (rest)     |
	h_rects := tui.layout_split(
		tui.layout_horizontal({tui.Percentage(38), tui.Fill(1)}),
		content_area,
		context.temp_allocator,
	)
	f.files_rect = h_rects[0]
	f.diff_rect = h_rects[1]

	// ── Panel geometry + the state readouts used for hit-testing and paging.
	// (Focused blocks draw their border in cyan.)
	f.files_block = tui.Block {
		title          = " Changes ",
		title_style    = STYLE_TITLE,
		border_style   = .Plain,
		border_color   = STYLE_BORDER,
		focused        = state.focus == .Files,
		focused_border = .Thick,
	}
	f.diff_block = tui.Block {
		title          = " Diff ",
		title_style    = STYLE_TITLE,
		border_style   = .Plain,
		border_color   = STYLE_BORDER,
		focused        = state.focus == .Diff,
		focused_border = .Thick,
	}

	f.files_inner_rect = tui.block_inner(f.files_block, f.files_rect)
	f.diff_height = int(tui.block_inner(f.diff_block, f.diff_rect).height)

	// Keep the scroll offset within the content (also after a resize).
	state.diff_scroll = clamp(state.diff_scroll, 0, diff_max_scroll(state))
	f.sb_state = tui.Scrollbar_State {
		content_length = len(state.diff.lines),
		viewport_size  = f.diff_height,
		position       = state.diff_scroll,
	}
	return
}

// paint writes the frame to buf back-to-front. Panel order between siblings
// is free — they draw disjoint rects — but where areas overlap later wins, so
// each panel proc keeps its overlays internal and the popup paints last.
@(private = "file")
render_frame :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	tui.block_render(f.outer_block, buf, f.area)
	tui.tabs_render(state.tabs, buf, f.tab_rect, &state.tabs_state)
	paint_files(state, buf)
	paint_diff(state, buf)
	paint_status_bar(state, f.status_rect, buf)
	if state.show_help { paint_help_popup(buf, f.area) }
}

@(private = "file")
paint_files :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	list := state.files_list
	list.block = f.files_block
	tui.list_render(list, buf, f.files_rect, &state.files_state)
}

@(private = "file")
paint_diff :: proc(state: ^App_State, buf: ^tui.Buffer) {
	f := &state.frame
	tui.paragraph_render(
		tui.Paragraph{lines = state.diff.lines, block = f.diff_block, scroll = state.diff_scroll},
		buf,
		f.diff_rect,
	)
	// The thumb overlays the paragraph's right border column: after it.
	tui.scrollbar_render(tui.scrollbar_default(), f.sb_state, buf, f.diff_rect)
}

@(private = "file")
paint_status_bar :: proc(state: ^App_State, area: tui.Rect, buf: ^tui.Buffer) {
	if tui.rect_is_empty(area) { return }
	tui.buffer_fill(buf, area, ' ', STYLE_STATUS)

	table := POPUP_BINDINGS if state.show_help else BINDINGS
	hints_area := tui.Rect{area.x + 1, area.y, area.width - 1 if area.width > 0 else 0, 1}
	tui.hints_render(table, buf, hints_area, STYLE_KEY, STYLE_STATUS)

	// Right-aligned indicator: busy spinner, last task result, or focused panel.
	focus_str := "  Files " if state.focus == .Files else "  Diff "
	if state.busy {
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
