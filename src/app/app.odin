package app

import "core:log"

import "../git"
import "../prof"
import "../tui"

// TRACE_FILE is where a -define:PROFILE=true build writes its Spall trace.
TRACE_FILE :: #config(PROFILE_FILE, "gitgud.spall")

run :: proc() {

	// Restore the terminal before printing a panic / failed assertion.
	context.assertion_failure_proc = tui.assertion_failure_proc

	// context is scoped: assigning logger here persists for run() and its callees.
	cfg := config_init()
	defer config_destroy(&cfg)
	logger, log_ok := logging_init(cfg)
	context.logger = logger
	defer if log_ok { logging_shutdown(logger) }

	log.info("gitgud started")
	defer log.info("gitgud quit")

	prof.init(TRACE_FILE)
	defer prof.shutdown()

	git.init()

	term := tui.init()
	defer tui.destroy(&term)

	app_state := app_init()
	app_apply_config(&app_state, &cfg)
	defer app_destroy(&app_state)

	app_tick(&app_state) // starts the first async loads

	// Redraw only when something happened; between events the loop blocks in
	// poll_event (no idle repaints). Posted events and SIGWINCH wake it.
	for {
		{
			prof.scope("frame")
			render(&app_state, &term.current)
			tui.flush(&term)
			free_all(context.temp_allocator)
		}

		// Drain every pending event before the next frame so key repeat and
		// bursts of worker results cost one repaint.
		ev := tui.poll_event(&term, -1)
		for ev != nil {
			if handle_event(&app_state, ev) { return }
			if app_state.want_suspend {
				app_state.want_suspend = false
				tui.suspend(&term)
			}
			ev = tui.poll_event(&term, 0)
		}
		app_tick(&app_state) // start loads the new state calls for (coalesced per burst)
	}
}
