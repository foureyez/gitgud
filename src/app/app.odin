package app

import "core:log"

import "../prof"
import "../tui"

// TRACE_FILE is where a -define:PROFILE=true build writes its Spall trace.
TRACE_FILE :: #config(PROFILE_FILE, "gitgud.spall")

run :: proc() {

	// Restore the terminal before printing a panic / failed assertion.
	context.assertion_failure_proc = tui.assertion_failure_proc

	// context is scoped: assigning logger here persists for run() and its callees.
	logger, log_ok := logging_init()
	context.logger = logger
	defer if log_ok { logging_shutdown(logger) }

	log.info("gitgud started")
	defer log.info("gitgud quit")

	prof.init(TRACE_FILE)
	defer prof.shutdown()

	term := tui.init()
	defer tui.destroy(&term)

	state := state_init()

	for {
		{
			prof.scope("frame")
			render(&state, &term.current)
			tui.flush(&term)
			free_all(context.temp_allocator)
		}

		// Resize_Event needs no handling: poll_event already resized the
		// terminal and the next render fills the new size.
		ke, is_key := tui.poll_event(&term).(tui.Key_Event)
		if is_key && handle_key(&state, ke) { return }
	}
}
