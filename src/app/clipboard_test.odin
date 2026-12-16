package app

import "core:strings"
import "core:testing"

import "../git"
import "../tui"

@(test)
test_osc52_sequence :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// ESC ] 52 ; c ; <base64> BEL
	testing.expect_value(t, osc52_sequence("hello"), "\x1b]52;c;aGVsbG8=\a")
	testing.expect_value(t, osc52_sequence(""), "\x1b]52;c;\a")
	testing.expect_value(t, osc52_sequence("a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2"), "\x1b]52;c;YTFiMmMzZDRlNWY2YTFiMmMzZDRlNWY2YTFiMmMzZDRlNWY2YTFiMg==\a")
	testing.expect_value(t, osc52_sequence("ünï"), "\x1b]52;c;w7xuw68=\a") // UTF-8 bytes, not code points
}

@(test)
test_clipboard_tool_choice :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Over ssh a tool would fill the remote machine's clipboard: none is used, the terminal does the copying.
	testing.expect_value(t, len(clipboard_commands(false, true)), 0)
	testing.expect_value(t, len(clipboard_commands(true, true)), 0)

	local := clipboard_commands(false, false)
	testing.expect(t, len(local) >= 1)
	when ODIN_OS == .Darwin {
		testing.expect_value(t, local[0][0], "pbcopy")
	} else when ODIN_OS == .Windows {
		testing.expect_value(t, local[0][0], "clip")
	} else {
		testing.expect_value(t, local[0][0], "xclip")
		testing.expect_value(t, clipboard_commands(true, false)[0][0], "wl-copy") // Wayland prefers wl-copy
		testing.expect(t, len(local) >= 2, "several tools are tried")
	}
}

@(test)
test_what_each_pane_copies :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)
	state.repo = .Ready
	state.views[.Status].tree = false
	view_set_source(&state.views[.Status], git.status_parse(strings.clone("1 .M N... 100644 100644 100644 a b src/app/state.odin\x00")))
	view_set_source(&state.views[.Local], git.refs_parse(strings.clone("refs/heads/feature/x\x1ffeature/x\x1fa1\x1f*\x1f\x1f\x1f2\x1fs\n")))
	view_set_source(&state.views[.Commits], git.log_parse(strings.clone("0123456789abcdef0123456789abcdef01234567\x1fAda\x1f1700000000\x1f\x1fsubject\x00")))
	view_set_source(&state.views[.Stashes], git.stash_parse(strings.clone("stash@{0}\x1f1700000000\x1fWIP\x1faaaa\x00")))

	for c in ([]struct{ pane: Panel, text, label: string }{
		{.Status, "src/app/state.odin", "src/app/state.odin"},
		{.Branches, "feature/x", "feature/x"},
		{.Commits, "0123456789abcdef0123456789abcdef01234567", "0123456"}, // the whole hash is copied, the short one is shown
		{.Stash, "stash@{0}", "stash@{0}"},
	}) {
		set_focus(&state, c.pane)
		text, label := copy_target(&state)
		testing.expectf(t, text == c.text && label == c.label, "%v: %q / %q", c.pane, text, label)
	}

	// Nothing selected: nothing to copy, nothing started.
	empty := app_init()
	defer app_destroy(&empty)
	empty.repo = .Ready
	apply_action(&empty, .Copy)
	testing.expect_value(t, len(empty.activity), 0)
}

@(test)
test_copy_result_asks_the_terminal_when_no_tool_worked :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	state := app_init()
	defer app_destroy(&state)

	// A local tool did it: just the status line.
	done := new(Result)
	done.kind, done.text = .Copy, strings.clone("Copied 0123456")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Copy), done})
	testing.expect_value(t, state.status, "Copied 0123456")
	testing.expect_value(t, state.pending_osc52, "")

	// No tool (or over ssh): the text comes back and is queued as an OSC 52 sequence for the main loop to send.
	fallback := new(Result)
	fallback.kind, fallback.text, fallback.aux = .Copy, strings.clone("Copied main (sent to the terminal)"), strings.clone("main")
	handle_custom(&state, tui.Custom_Event{int(Task_Kind.Copy), fallback})
	testing.expect_value(t, state.pending_osc52, "\x1b]52;c;bWFpbg==\a")
	settings_flush(&state, nil) // no terminal in a test: the queue is emptied without writing
	testing.expect_value(t, state.pending_osc52, "")
}
