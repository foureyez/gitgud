package main

import "tui"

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

// ── Mock data ────────────────────────────────────────────────────────────────

FILE_ITEMS := []tui.List_Item {
	{"── Unstaged Changes ──────────────", STYLE_SECTION},
	{" src/main.odin                 M", STYLE_CHANGED},
	{" src/tui/buffer.odin           M", STYLE_CHANGED},
	{" src/tui/terminal.odin         M", STYLE_CHANGED},
	{"── Staged Changes ────────────────", STYLE_SECTION},
	{" README.md                     M", STYLE_STAGED},
	{" build.sh                      A", STYLE_STAGED},
}

DIFF_SPANS := []tui.Span {
	{"── src/main.odin ──────────────\n", STYLE_DIFF_HDR},
	{"@@ -1,5 +1,12 @@\n", STYLE_DIFF_META},
	{" package main\n", tui.STYLE_DEFAULT},
	{" \n", tui.STYLE_DEFAULT},
	{"+import \"core:fmt\"\n", STYLE_DIFF_ADD},
	{"+import \"core:os\"\n", STYLE_DIFF_ADD},
	{"+import \"tui\"\n", STYLE_DIFF_ADD},
	{" \n", tui.STYLE_DEFAULT},
	{"-func main() {\n", STYLE_DIFF_REM},
	{"+main :: proc() {\n", STYLE_DIFF_ADD},
	{" \n", tui.STYLE_DEFAULT},
	{"+\tterm := tui.terminal_init()\n", STYLE_DIFF_ADD},
	{"+\tdefer tui.terminal_destroy(&term)\n", STYLE_DIFF_ADD},
	{" \n", tui.STYLE_DEFAULT},
	{" \tfor {\n", tui.STYLE_DEFAULT},
	{"-\t\t// TODO\n", STYLE_DIFF_REM},
	{"+\t\ttui.terminal_flush(&term)\n", STYLE_DIFF_ADD},
	{" \t}\n", tui.STYLE_DEFAULT},
	{" }\n", tui.STYLE_DEFAULT},
}

// ── Rendering ────────────────────────────────────────────────────────────────

render :: proc(state: ^App_State, buf: ^tui.Buffer) {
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

// ── Main loop ────────────────────────────────────────────────────────────────

main :: proc() {
	// Restore the terminal before printing a panic / failed assertion.
	context.assertion_failure_proc = tui.assertion_failure_proc

	term := tui.terminal_init()
	defer tui.terminal_destroy(&term)

	state := App_State {
		tabs       = tui.tabs_new([]string{"  Status ", " Log ", " Files ", " Stashing "}),
		files_list = tui.list_new(FILE_ITEMS),
		diff_spans = DIFF_SPANS,
		focus      = .Files,
	}
	// Skip section headers in list navigation by default.
	state.files_list.selected = 1

	for {
		render(&state, &term.current)
		tui.terminal_flush(&term)
		free_all(context.temp_allocator)

		// Resize_Event needs no handling: poll_event already resized the
		// terminal and the next render fills the new size.
		ke, is_key := tui.poll_event(&term).(tui.Key_Event)
		if !is_key { continue }

		switch {
		// Raw mode disables SIGINT, so handle Ctrl+C explicitly.
		case ke.key == .Char && (ke.char == 'q' || (ke.char == 'c' && .Ctrl in ke.mods)):
			return

		// Tab switching by number.
		case ke.key == .Char && ke.char >= '1' && ke.char <= '4':
			state.tabs.selected = int(ke.char - '1')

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
			} else if state.diff_scroll > 0 {
				state.diff_scroll -= 1
			}
		}
	}
}
