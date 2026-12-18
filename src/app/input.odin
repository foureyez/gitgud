package app

import "core:strings"

import "../tui"

// A one-line text dialog (the name of a new branch ...). It is a form like the
// commit form: the typed text is kept when the job fails, with git's reason shown
// under the field.

// open_input shows the dialog. On Enter the trimmed text becomes the job's
// `path` and `key`, and the job runs.
open_input :: proc(state: ^App_State, title, body, label: string, job: Job) {
	modal_close(state)
	state.confirm_modal = Modal{kind = .Input, title = title, body = strings.clone(body), job = job_clone(job), input_label = label}
}

handle_input_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {
	m := &state.confirm_modal
	if ke.key == .Char && ke.char == 'c' && ke.mods == {.Ctrl} { return true }
	if m.input_busy { return false } // git is running

	switch {
	case ke.key == .Escape && ke.mods == {}:
		modal_close(state)
	case ke.key == .Enter && ke.mods == {}:
		submit_input(state)
	case:
		if tui.text_edit_key(&m.input, ke) {
			delete(m.input_error)
			m.input_error = ""
		}
	}
	return false
}

@(private = "file")
submit_input :: proc(state: ^App_State) {
	m := &state.confirm_modal
	text := tui.text_edit_string(&m.input, context.temp_allocator)
	name := strings.trim_space(text)
	delete(m.input_error)
	m.input_error = ""
	if name == "" {
		m.input_error = strings.clone("Type a name first")
		return
	}
	job := m.job
	job.path, job.key = name, name // job_clone copies them
	m.input_busy = true
	if !run_job(state, job) {
		m.input_busy = false // another change is running: keep the text, say why
		m.input_error = strings.clone("Another change is still running: try again in a moment")
	}
}

paint_input_form :: proc(state: ^App_State, buf: ^tui.Buffer, area: tui.Rect) {
	m := &state.confirm_modal
	width := clamp(u16(64), 30, max(area.width, 4) - 2)
	inner_w := int(width) - 4
	body := word_wrap(m.body, inner_w)
	body_lines := tui.paragraph_index({tui.Span{body, tui.STYLE_DEFAULT}}, inner_w, context.temp_allocator)
	err_lines: tui.Paragraph_Lines
	if m.input_error != "" {
		err_lines = tui.paragraph_index({tui.Span{word_wrap(m.input_error, inner_w), S.untracked}}, inner_w, context.temp_allocator)
	}
	body_h, err_h := min(len(body_lines.lines), 5), min(len(err_lines.lines), 4)
	height := min(u16(2 + body_h + 3 + err_h + 1 + 1), max(area.height, 3) - 2)
	popup := tui.rect_centered(area, width, height)
	tui.buffer_clear(buf, popup)

	outer := tui.Block{title = m.title, title_style = S.title, border_style = .Rounded, border_color = S.border, focused = true, focus_color = S.accent}
	tui.block_render(outer, buf, popup)
	inner := tui.block_inner(outer, popup)
	if inner.height < 5 { return }

	text_rect := tui.Rect{inner.x + 1, inner.y, inner.width - 2, u16(body_h)}
	tui.paragraph_render(tui.Paragraph{lines = body_lines.lines}, buf, text_rect)
	field_rect := tui.Rect{inner.x, inner.y + u16(body_h), inner.width, 3}
	field := commit_field_block(m.input_label, !m.input_busy)
	tui.block_render(field, buf, field_rect)
	tui.text_edit_render(&m.input, buf, tui.block_inner(field, field_rect), tui.STYLE_DEFAULT, !m.input_busy)
	if err_h > 0 {
		tui.paragraph_render(tui.Paragraph{lines = err_lines.lines}, buf, tui.Rect{inner.x + 1, field_rect.y + 3, inner.width - 2, u16(err_h)})
	}
	hint := "Working…" if m.input_busy else "Enter create  Esc cancel"
	tui.buffer_set_string_truncated(buf, inner.x + 1, tui.rect_bottom(inner) - 1, hint, S.key, inner.width - 1)
}
