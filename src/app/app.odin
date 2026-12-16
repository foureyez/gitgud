// Package app wires the TUI library into the gitgud application:
// state, key handling, rendering and the main loop.
package app

import "../prof"
import "../tui"

// TRACE_FILE is where a -define:PROFILE=true build writes its Spall trace.
TRACE_FILE :: #config(PROFILE_FILE, "gitgud.spall")

// run starts the application and returns when the user quits.
run :: proc() {
	// Restore the terminal before printing a panic / failed assertion.
	context.assertion_failure_proc = tui.assertion_failure_proc

	prof.init(TRACE_FILE)
	defer prof.shutdown()

	term := tui.terminal_init()
	defer tui.terminal_destroy(&term)

	state := state_init()

	for {
		{
			prof.scope("frame")
			render(&state, &term.current)
			tui.terminal_flush(&term)
			free_all(context.temp_allocator)
		}

		// Resize_Event needs no handling: poll_event already resized the
		// terminal and the next render fills the new size.
		ke, is_key := tui.poll_event(&term).(tui.Key_Event)
		if is_key && handle_key(&state, ke) { return }
	}
}
