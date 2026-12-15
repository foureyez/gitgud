package main

import tui "src:tui"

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

// ── Colour palette ──────────────────────────────────────────────────────────

STYLE_HEADER  :: tui.Style{fg = .Bright_White,  mods = {.Bold}}
STYLE_BORDER  :: tui.Style{fg = .Bright_Black}
STYLE_TITLE   :: tui.Style{fg = .Cyan,          mods = {.Bold}}
STYLE_STATUS  :: tui.Style{fg = .Bright_Black}
STYLE_KEY     :: tui.Style{fg = .Yellow,         mods = {.Bold}}
STYLE_SECTION :: tui.Style{fg = .Blue,           mods = {.Bold}}
STYLE_STAGED  :: tui.Style{fg = .Green}
STYLE_CHANGED :: tui.Style{fg = .Yellow}

STYLE_DIFF_ADD  :: tui.Style{fg = .Green}
STYLE_DIFF_REM  :: tui.Style{fg = .Red}
STYLE_DIFF_HDR  :: tui.Style{fg = .Cyan,  mods = {.Bold}}
STYLE_DIFF_META :: tui.Style{fg = .Bright_Black}

// ── Mock data ────────────────────────────────────────────────────────────────

make_file_items :: proc() -> []tui.List_Item {
	items := make([]tui.List_Item, 7)
	items[0] = {text = "── Unstaged Changes ──────────────", style = STYLE_SECTION}
	items[1] = {text = " src/main.odin                 M",  style = STYLE_CHANGED}
	items[2] = {text = " src/tui/buffer.odin           M",  style = STYLE_CHANGED}
	items[3] = {text = " src/tui/terminal.odin         M",  style = STYLE_CHANGED}
	items[4] = {text = "── Staged Changes ────────────────", style = STYLE_SECTION}
	items[5] = {text = " README.md                     M",  style = STYLE_STAGED}
	items[6] = {text = " build.sh                      A",  style = STYLE_STAGED}
	return items
}

make_diff_spans :: proc() -> []tui.Span {
	spans := make([]tui.Span, 20)
	spans[0]  = {text = "── src/main.odin ────────────────────────────────────\n", style = STYLE_DIFF_HDR}
	spans[1]  = {text = "@@ -1,5 +1,12 @@\n",                                     style = STYLE_DIFF_META}
	spans[2]  = {text = " package main\n",                                          style = tui.STYLE_DEFAULT}
	spans[3]  = {text = " \n",                                                      style = tui.STYLE_DEFAULT}
	spans[4]  = {text = "+import \"core:fmt\"\n",                                   style = STYLE_DIFF_ADD}
	spans[5]  = {text = "+import \"core:os\"\n",                                    style = STYLE_DIFF_ADD}
	spans[6]  = {text = "+import tui \"tui:\"\n",                                   style = STYLE_DIFF_ADD}
	spans[7]  = {text = " \n",                                                      style = tui.STYLE_DEFAULT}
	spans[8]  = {text = "-func main() {\n",                                         style = STYLE_DIFF_REM}
	spans[9]  = {text = "+main :: proc() {\n",                                      style = STYLE_DIFF_ADD}
	spans[10] = {text = " \n",                                                      style = tui.STYLE_DEFAULT}
	spans[11] = {text = "+\tterm := tui.terminal_new()\n",                          style = STYLE_DIFF_ADD}
	spans[12] = {text = "+\tdefer tui.terminal_free(&term)\n",                      style = STYLE_DIFF_ADD}
	spans[13] = {text = " \n",                                                      style = tui.STYLE_DEFAULT}
	spans[14] = {text = " \tfor {\n",                                               style = tui.STYLE_DEFAULT}
	spans[15] = {text = "-\t\t// TODO\n",                                           style = STYLE_DIFF_REM}
	spans[16] = {text = "+\t\ttui.terminal_flush(&term)\n",                         style = STYLE_DIFF_ADD}
	spans[17] = {text = " \t}\n",                                                   style = tui.STYLE_DEFAULT}
	spans[18] = {text = " }\n",                                                     style = tui.STYLE_DEFAULT}
	spans[19] = {text = "",                                                          style = tui.STYLE_DEFAULT}
	return spans
}

// ── Rendering ────────────────────────────────────────────────────────────────

render :: proc(state: ^App_State, buf: ^tui.Buffer) {
	area := buf.area

	// ── Outer frame (title + border)
	outer_block := tui.Block{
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
	tab_area    := v_rects[0]
	content_area := v_rects[1]
	status_area := v_rects[2]

	// ── Tab bar
	tui.tabs_render(state.tabs, buf, tab_area)

	// ── Horizontal divider between tabs and content (simple line)
	for x := inner.x; x < inner.x + inner.width; x += 1 {
		tui.buffer_set(buf, x, tab_area.y + 1, '─', STYLE_BORDER)
	}
	// Fix corners into T-junctions.
	tui.buffer_set(buf, inner.x - 1,                  tab_area.y + 1, '├', STYLE_BORDER)
	tui.buffer_set(buf, inner.x + inner.width, tab_area.y + 1, '┤', STYLE_BORDER)

	// ── Horizontal split: file list (40%) | diff view (60%)
	h_rects := tui.layout_split(
		tui.layout_horizontal({tui.Percentage(38), tui.Fill(1)}),
		content_area,
		context.temp_allocator,
	)
	files_area := h_rects[0]
	diff_area  := h_rects[1]

	// ── File list panel: set the block first, then render once.
	state.files_list.block = tui.Block{
		title        = " Changes ",
		title_style  = STYLE_TITLE,
		border_style = .Plain,
		border_color = tui.style_fg(STYLE_BORDER, .Cyan) if state.focus == .Files else STYLE_BORDER,
		focused      = state.focus == .Files,
	}
	tui.list_render(&state.files_list, buf, files_area)

	// ── Diff view panel
	diff_block := tui.Block{
		title        = " Diff ",
		title_style  = STYLE_TITLE,
		border_style = .Plain,
		border_color = tui.style_fg(STYLE_BORDER, .Cyan) if state.focus == .Diff else STYLE_BORDER,
		focused      = state.focus == .Diff,
	}
	diff_para := tui.Paragraph{
		spans  = state.diff_spans,
		block  = diff_block,
		scroll = state.diff_scroll,
	}
	tui.paragraph_render(diff_para, buf, diff_area)

	// ── Scrollbar on the diff panel
	diff_inner := tui.block_inner(diff_block, diff_area)
	diff_line_count := len(state.diff_spans)
	sb_state := tui.Scrollbar_State{
		content_length = diff_line_count,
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
	focus_len := u16(0)
	for _ in focus_str { focus_len += 1 }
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

// ── Main loop ────────────────────────────────────────────────────────────────

main :: proc() {
	term := tui.terminal_new()
	defer tui.terminal_free(&term)

	tui.terminal_enter_raw_mode(&term)
	defer tui.terminal_exit_raw_mode(&term)

	tui.terminal_enter_alt_screen(&term)
	defer tui.terminal_exit_alt_screen(&term)

	state := App_State{
		tabs        = tui.tabs_new([]string{"  Status ", " Log ", " Files ", " Stashing "}),
		files_list  = tui.list_new(make_file_items()),
		diff_spans  = make_diff_spans(),
		focus       = .Files,
	}
	// Skip section headers in list navigation by default.
	state.files_list.selected = 1

	for {
		render(&state, &term.current)
		tui.terminal_flush(&term)

		ev := tui.poll_event()
		if ev == nil { continue }

		ke, is_key := ev.(tui.Key_Event)
		if !is_key { continue }

		switch {
		case ke.key == .Char && ke.char == 'q':
			return

		// Tab switching by number.
		case ke.key == .Char && ke.char == '1':
			state.tabs.selected = 0
		case ke.key == .Char && ke.char == '2':
			state.tabs.selected = 1
		case ke.key == .Char && ke.char == '3':
			state.tabs.selected = 2
		case ke.key == .Char && ke.char == '4':
			state.tabs.selected = 3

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
			} else {
				if state.diff_scroll > 0 { state.diff_scroll -= 1 }
			}
		}

		// Resize.
		if _, is_resize := ev.(tui.Resize_Event); is_resize {
			tui.terminal_resize(&term)
		}
	}
}
