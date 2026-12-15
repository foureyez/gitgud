package tui

import "core:strings"
import "core:testing"

@(private = "file")
test_terminal :: proc(area: Rect) -> Terminal {
	return Terminal{current = buffer_new(area), previous = buffer_new(area), output = strings.builder_make()}
}

@(private = "file")
destroy_test_terminal :: proc(term: ^Terminal) {
	buffer_free(&term.current)
	buffer_free(&term.previous)
	strings.builder_destroy(&term.output)
}

@(test)
test_render_frame_clears_stale_cells :: proc(t: ^testing.T) {
	term := test_terminal(Rect{0, 0, 5, 1})
	defer destroy_test_terminal(&term)

	buffer_set_string(&term.current, 0, 0, "abc", STYLE_DEFAULT)
	testing.expect(t, strings.contains(render_frame(&term), "abc"))

	// An unchanged frame produces no output...
	buffer_set_string(&term.current, 0, 0, "abc", STYLE_DEFAULT)
	testing.expect_value(t, render_frame(&term), "")

	// ...and must not leave stale content behind for the next frame.
	buffer_set_string(&term.current, 0, 0, "a", STYLE_DEFAULT)
	frame := render_frame(&term)
	testing.expectf(t, strings.contains(frame, "\x1b[1;2H"), "expected cursor move to clear 'bc', got %q", frame)
	testing.expect_value(t, term.previous.content[1].char, ' ')
	testing.expect_value(t, term.current.content[0].char, ' ') // current is cleared after every flush
}

@(test)
test_render_frame_output :: proc(t: ^testing.T) {
	term := test_terminal(Rect{0, 0, 6, 2})
	defer destroy_test_terminal(&term)

	// Consecutive cells share one cursor move and one SGR.
	buffer_set_string(&term.current, 1, 1, "ab", STYLE_DEFAULT)
	testing.expect_value(t, render_frame(&term), "\x1b[2;2H\x1b[0;39;49mab\x1b[0m")

	// A style change emits a new SGR (reset, modifiers, fg, bg) but no cursor move.
	bold_red := Style{fg = .Red, bg = .Blue, mods = {.Bold, .Underline}}
	buffer_set_string(&term.current, 1, 1, "a", STYLE_DEFAULT)
	buffer_set(&term.current, 2, 1, 'b', bold_red)
	testing.expect_value(t, render_frame(&term), "\x1b[2;3H\x1b[0;1;4;31;44mb\x1b[0m")

	// A wide rune advances the cursor by two: no move needed for the next cell.
	buffer_set_string(&term.current, 0, 0, "中x", STYLE_DEFAULT)
	frame := render_frame(&term)
	testing.expect_value(t, strings.count(frame, "H"), 2) // row 0 start + clearing row 1
	testing.expect(t, strings.contains(frame, "中x"))
}
