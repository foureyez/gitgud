package tui

import "core:strings"
import "core:testing"

@(test)
test_terminal_render_clears_stale_cells :: proc(t: ^testing.T) {
	term := terminal_create(Rect{0, 0, 5, 1})
	defer terminal_free(&term)

	buffer_set_string(&term.current, 0, 0, "abc", STYLE_DEFAULT)
	testing.expect(t, strings.contains(terminal_render(&term), "abc"))

	// An unchanged frame produces no output...
	buffer_set_string(&term.current, 0, 0, "abc", STYLE_DEFAULT)
	testing.expect_value(t, terminal_render(&term), "")

	// ...and must not leave stale content behind for the next frame.
	buffer_set_string(&term.current, 0, 0, "a", STYLE_DEFAULT)
	frame := terminal_render(&term)
	testing.expectf(t, strings.contains(frame, "\x1b[1;2H"), "expected cursor move to clear 'bc', got %q", frame)
	testing.expect_value(t, term.previous.content[1].char, ' ')
	testing.expect_value(t, term.current.content[0].char, ' ') // current is cleared after every flush
}

@(test)
test_terminal_render_output :: proc(t: ^testing.T) {
	term := terminal_create(Rect{0, 0, 6, 2})
	defer terminal_free(&term)

	// Consecutive cells share one cursor move and one SGR.
	buffer_set_string(&term.current, 1, 1, "ab", STYLE_DEFAULT)
	testing.expect_value(t, terminal_render(&term), "\x1b[2;2H\x1b[0;39;49mab\x1b[0m")

	// A style change emits a new SGR (reset, modifiers, fg, bg) but no cursor move.
	bold_red := Style{fg = .Red, bg = .Blue, mods = {.Bold, .Underline}}
	buffer_set_string(&term.current, 1, 1, "a", STYLE_DEFAULT)
	buffer_set(&term.current, 2, 1, 'b', bold_red)
	testing.expect_value(t, terminal_render(&term), "\x1b[2;3H\x1b[0;1;4;31;44mb\x1b[0m")

	// A wide rune advances the cursor by two: no move needed for the next cell.
	buffer_set_string(&term.current, 0, 0, "中x", STYLE_DEFAULT)
	frame := terminal_render(&term)
	testing.expect_value(t, strings.count(frame, "H"), 2) // row 0 start + clearing row 1
	testing.expect(t, strings.contains(frame, "中x"))
}

@(test)
test_focus_reporting_is_switched_on_and_off :: proc(t: ^testing.T) {
	testing.expect(t, strings.contains(ENTER_SEQ, "\x1b[?1004h"), "focus reporting is enabled on entry")
	testing.expect(t, strings.contains(LEAVE_SEQ, "\x1b[?1004l"), "and disabled on exit, or the shell would receive ESC [ I")
}
