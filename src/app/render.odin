package app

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

// render draws the whole UI for `state` into `buf`.
render :: proc(state: ^App_State, buf: ^tui.Buffer) {
	prof.scope(#procedure)
	area := buf.area

	// ── Outer frame (title + border)
	outer_block := tui.Block {
		title        = " gitgud ",
		title_style  = STYLE_TITLE,
		border_style = .Rounded,
		border_color = STYLE_BORDER,
	}
	tui.block_render(outer_block, buf, area)
	inner := tui.block_inner(outer_block, area)

	// ── Vertical split: tab-bar (1 row) | main content | status bar (1 row)
	v_rects := tui.layout_split(
		tui.layout_vertical({tui.Length(1), tui.Fill(1), tui.Length(1)}),
		inner,
		context.temp_allocator,
	)
	tab_area := v_rects[0]
	content_area := v_rects[1]
	status_area := v_rects[2]

	// ── Tab bar
	tui.tabs_render(state.tabs, buf, tab_area)

	// ── Horizontal split: file list (38%) | diff view (rest)
	h_rects := tui.layout_split(
		tui.layout_horizontal({tui.Percentage(38), tui.Fill(1)}),
		content_area,
		context.temp_allocator,
	)
	files_area := h_rects[0]
	diff_area := h_rects[1]

	// ── File list panel (focused blocks draw their border in cyan)
	state.files_list.block = tui.Block {
		title        = " Changes ",
		title_style  = STYLE_TITLE,
		border_style = .Plain,
		border_color = STYLE_BORDER,
		focused      = state.focus == .Files,
	}
	tui.list_render(&state.files_list, buf, files_area)

	// ── Diff view panel
	diff_block := tui.Block {
		title        = " Diff ",
		title_style  = STYLE_TITLE,
		border_style = .Plain,
		border_color = STYLE_BORDER,
		focused      = state.focus == .Diff,
	}
	// Keep the scroll offset within the content (also after a resize).
	diff_inner := tui.block_inner(diff_block, diff_area)
	diff_lines := tui.paragraph_line_count(state.diff_spans)
	state.diff_scroll = min(state.diff_scroll, u16(max(diff_lines - int(diff_inner.height), 0)))

	diff_para := tui.Paragraph {
		spans  = state.diff_spans,
		block  = diff_block,
		scroll = state.diff_scroll,
	}
	tui.paragraph_render(diff_para, buf, diff_area)

	// ── Scrollbar on the diff panel
	sb_state := tui.Scrollbar_State {
		content_length = diff_lines,
		viewport_size  = int(diff_inner.height),
		position       = int(state.diff_scroll),
	}
	tui.scrollbar_render(tui.scrollbar_default(), sb_state, buf, diff_area)

	// ── Status / keybind bar
	render_status_bar(state, buf, status_area)
}

render_status_bar :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	if tui.rect_is_empty(area) { return }

	// Fill background.
	tui.buffer_fill(buf, area, ' ', STYLE_STATUS)

	hints := " [1-4] Tab  [Tab] Focus  [j/k] Navigate  [q] Quit"
	tui.buffer_set_string_truncated(buf, area.x, area.y, hints, STYLE_STATUS, area.width)

	// Right-align the focus indicator.
	focus_str := "  Files " if state.focus == .Files else "  Diff "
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
