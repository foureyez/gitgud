package app

import "core:fmt"
import "core:log"
import "core:os"

import "../git"
import "../prof"
import "../tui"

// TRACE_FILE is where a -define:PROFILE=true build writes its Spall trace.
TRACE_FILE :: #config(PROFILE_FILE, "gitgud.spall")

run :: proc() {
	if handle_args() { return }

	// Restore the terminal before printing a panic / failed assertion.
	context.assertion_failure_proc = tui.assertion_failure_proc

	// context is scoped: assigning logger here persists for run() and its callees.
	cfg := config_init() // ownership moves to the app state in app_init
	logger, log_ok := logging_init(cfg^)
	context.logger = logger
	defer if log_ok { logging_shutdown(logger) }

	log.info("gitgud started")
	defer log.info("gitgud quit")

	prof.init(TRACE_FILE)
	defer prof.shutdown()

	log_config_warnings(cfg)

	git.init()
	term := tui.terminal_init()
	defer tui.terminal_destroy(&term)


	app_state := app_init(cfg) 
	defer app_destroy(&app_state)

	theme_apply(&THEMES[cfg.theme], &term)

	defer {
		tui.terminal_restore() // so a wait for a slow git command is visible on the normal screen
		shutdown_tasks(&app_state)
	}

	app_tick(&app_state) // starts the first async loads

	for {
		{
			prof.scope("frame")
			app_render(&app_state, &term.current)
			tui.terminal_render(&term)
			free_all(context.temp_allocator)
		}

		// Drain every pending event before the next frame so key repeat and
		// bursts of worker results cost one repaint.

		// Sleep until something happens: input, a worker result, a file-watcher
		// notification, or (no watcher) the next WATCH_INTERVAL_MS look for outside changes.
		// A quiet wake-up repaints nothing, so an idle app writes no bytes and uses no CPU.
		ev := tui.poll_event(&term, watch_timeout(&app_state))
		for ev == nil && !watch_poll(&app_state) { ev = tui.poll_event(&term, watch_timeout(&app_state)) }
		for ev != nil {
			if handle_event(&app_state, ev) { return }
			if app_state.want_suspend {
				app_state.want_suspend = false
				tui.suspend(&term)
			}
			ev = tui.poll_event(&term, 0)
		}
		settings_flush(&app_state, &term) // a theme / colour change from the palette
		app_tick(&app_state) // start loads the new state calls for (coalesced per burst)
	}
}

log_config_warnings :: proc(cfg: ^Config) {
	for w in cfg.warnings {
		log.warnf("config: %s", w)
		delete(w)
	}
	delete(cfg.warnings)
	cfg.warnings = nil
}

// handle_args implements the few command-line options; it returns true when
// the program should exit instead of starting the UI.
@(private = "file")
handle_args :: proc() -> bool {
	for arg in os.args[1:] {
		switch arg {
		case "--themes", "--list-themes":
			print_themes()
			return true
		case "--version", "-V":
			fmt.println("gitgud", version_label())
			return true
		case "--help", "-h":
			fmt.println("gitgud", version_label(), "- a git TUI inspired by lazygit")
			fmt.println()
			fmt.println("usage: gitgud [--themes] [--version] [--help]")
			fmt.println()
			fmt.println("  --themes   list the colour themes (select one with `theme = <name>` in the config)")
			fmt.println("  --version  print the version")
			return true
		}
	}
	return false
}
