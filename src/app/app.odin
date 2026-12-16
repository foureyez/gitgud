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

	theme_apply(&THEMES[cfg.theme])

	term := tui.init()
	defer tui.destroy(&term)
	switch cfg.colors {
	case .Auto:
	case .True_Color: tui.terminal_set_color_depth(&term, .True_Color)
	case .Ansi256: tui.terminal_set_color_depth(&term, .Ansi256)
	case .Ansi16: tui.terminal_set_color_depth(&term, .Ansi16)
	}
	tui.terminal_set_base(&term, theme_base(&THEMES[cfg.theme]))

	app_state := app_init()
	app_apply_config(&app_state, &cfg)
	defer app_destroy(&app_state)
	// Runs before the state, the terminal and (in debug builds) the tracking
	// allocator are torn down: no worker may still be using any of them.
	defer {
		tui.terminal_restore() // so a wait for a slow git command is visible on the normal screen
		shutdown_tasks(&app_state)
	}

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
		// Wake up every WATCH_INTERVAL_MS to look for changes made outside the app; a quiet
		// timeout repaints nothing, so an idle app still writes no bytes.
		ev := tui.poll_event(&term, WATCH_INTERVAL_MS)
		for ev == nil && !watch_poll(&app_state) { ev = tui.poll_event(&term, WATCH_INTERVAL_MS) }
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
