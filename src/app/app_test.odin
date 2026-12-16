package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(test)
test_colorize_diff :: proc(t: ^testing.T) {
	text := "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+new\n ctx\ncommit abc\n"
	spans := colorize_diff(text)
	defer delete(spans)
	testing.expect_value(t, len(spans), 8)
	testing.expect_value(t, spans[0].style, STYLE_DIFF_META)
	testing.expect_value(t, spans[1].style, STYLE_DIFF_HDR)
	testing.expect_value(t, spans[3].style, STYLE_DIFF_HUNK)
	testing.expect_value(t, spans[4].style, STYLE_DIFF_REM)
	testing.expect_value(t, spans[5].style, STYLE_DIFF_ADD)
	testing.expect_value(t, spans[6].style, tui.STYLE_DEFAULT)
	testing.expect_value(t, spans[7].style, STYLE_COMMIT)
	// The text is not copied and keeps its newlines.
	testing.expect_value(t, spans[5].text, "+new\n")
}

@(test)
test_age_string :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect_value(t, age_string(5), "now")
	testing.expect_value(t, age_string(300), "5m")
	testing.expect_value(t, age_string(3 * 3600), "3h")
	testing.expect_value(t, age_string(2 * 86400), "2d")
	testing.expect_value(t, age_string(14 * 86400), "2w")
	testing.expect_value(t, age_string(400 * 86400), "1y")
}

@(test)
test_view_keeps_selection_across_reload :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	v: View
	defer view_destroy(&v)

	load :: proc(raw: string) -> git.Status {
		return git.status_parse(strings.clone(raw))
	}
	view_set_source(&v, load("1 .M N... 1 1 1 a b a.txt\x001 .M N... 1 1 1 a b b.txt\x001 .M N... 1 1 1 a b c.txt\x00"))
	testing.expect_value(t, len(v.items), 3)
	testing.expect_value(t, v.items[1].text, " M b.txt")
	v.list_state.selected = 2 // c.txt

	// a.txt disappears: c.txt moves to row 1 and stays selected.
	view_set_source(&v, load("1 .M N... 1 1 1 a b b.txt\x001 .M N... 1 1 1 a b c.txt\x00"))
	testing.expect_value(t, v.list_state.selected, 1)
	testing.expect_value(t, v.items[v.list_state.selected].text, " M c.txt")

	// The selected file vanishes: selection clamps into range.
	view_set_source(&v, load("1 .M N... 1 1 1 a b b.txt\x00"))
	testing.expect_value(t, v.list_state.selected, 0)
}

@(test)
test_word_wrap :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	testing.expect_value(t, word_wrap("aaa bbb ccc", 7), "aaa bbb\nccc\n")
	testing.expect_value(t, word_wrap("one\n\ntwo", 10), "one\n\ntwo\n")
	testing.expect_value(t, word_wrap("averyveryverylongword x", 5), "averyveryverylongword\nx\n")
}

@(test)
test_local_name :: proc(t: ^testing.T) {
	testing.expect_value(t, local_name("origin/main"), "main")
	testing.expect_value(t, local_name("origin/feature/login"), "feature/login")
	testing.expect_value(t, local_name("noslash"), "noslash")
}
