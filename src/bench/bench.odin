/*
Headless frame benchmark: renders the real app UI off-screen (no TTY) for a
set of terminal sizes and diff lengths, and reports per-phase frame times.

	bash build.sh bench                          # timings table
	bash build.sh bench -define:PROFILE=true     # + build/bench.spall trace
	bash build.sh bench -define:BENCH_FRAMES=200 # fewer frames

Phases per frame:
	render – app.app_render: layout + widgets into the back buffer
	diff   – tui.terminal_render: cell diff + ANSI encoding (what terminal_flush
	         does minus the write syscall)
*/
package bench

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:time"

import "../app"
import "../prof"
import "../tui"

FRAMES     :: #config(BENCH_FRAMES, 2000)
TRACE_FILE :: #config(PROFILE_FILE, "build/bench.spall")

Scenario :: struct {
	name:          string,
	width, height: u16,
	diff_lines:    int,  // 0 → the app's small mock diff
	scroll:        bool, // scroll the diff every frame (diff panel fully redrawn)
}

SCENARIOS := []Scenario {
	{"idle (no changes)", 80, 24, 0, false},
	{"scroll 80x24, 1k-line diff", 80, 24, 1_000, true},
	{"scroll 80x24, 100k-line diff", 80, 24, 100_000, true},
	{"scroll 200x60, 100k-line diff", 200, 60, 100_000, true},
	{"scroll 400x120, 100k-line diff", 400, 120, 100_000, true},
}

Stats :: struct {
	render, diff: []time.Duration,
	bytes:        int,
}

main :: proc() {
	prof.init(TRACE_FILE)
	defer prof.shutdown()

	fmt.printfln("%d frames per scenario (times in µs)\n", FRAMES)
	fmt.printfln(
		"%-32s %22s %22s %12s %10s",
		"scenario",
		"render p50/p99/max",
		"diff p50/p99/max",
		"frame mean",
		"bytes/frm",
	)
	for sc in SCENARIOS {
		stats := run_scenario(sc)
		fmt.printfln(
			"%-32s %22s %22s %12.1f %10d",
			sc.name,
			percentiles(stats.render),
			percentiles(stats.diff),
			mean_us(stats.render) + mean_us(stats.diff),
			stats.bytes / FRAMES,
		)
		delete(stats.render)
		delete(stats.diff)
		free_all(context.temp_allocator)
	}
}

run_scenario :: proc(sc: Scenario) -> (stats: Stats) {
	prof.scope(sc.name)

	term := tui.terminal_create(tui.Rect{0, 0, sc.width, sc.height})
	defer tui.terminal_free(&term)

	cfg := new(app.Config)
	cfg^ = app.config_default()
	state := app.app_init(cfg)
	state.focus = .Detail
	diff_text: string
	if sc.diff_lines > 0 {
		spans: []tui.Span
		diff_text, spans = synthetic_diff(sc.diff_lines)
		app.state_set_diff(&state, spans) // indexed once, outside the timed frames
		delete(spans)
	}
	defer app.app_destroy(&state)
	defer if sc.diff_lines > 0 { delete(diff_text) }

	stats.render = make([]time.Duration, FRAMES)
	stats.diff = make([]time.Duration, FRAMES)
	for i in 0 ..< FRAMES {
		prof.scope("frame")
		if sc.scroll {
			// Jump around so every frame redraws the panel and deep offsets are hit.
			app.detail_view(&state).detail_scroll = (i * 7919) % max(sc.diff_lines, 1)
		}

		start := time.tick_now()
		app.app_render(&state, &term.current)
		mid := time.tick_now()
		frame := tui._terminal_render(&term)
		stats.diff[i] = time.tick_since(mid)
		stats.render[i] = time.tick_diff(start, mid)
		stats.bytes += len(frame)

		free_all(context.temp_allocator)
	}
	return
}

// synthetic_diff builds `lines` diff lines (context/added/removed, with tabs)
// as one string and one Span per line.
synthetic_diff :: proc(lines: int) -> (text: string, spans: []tui.Span) {
	sb := strings.builder_make()
	ends := make([]int, lines, context.temp_allocator)
	for i in 0 ..< lines {
		switch i % 10 {
		case 0:      fmt.sbprintf(&sb, "@@ -%d,7 +%d,9 @@ proc_%d :: proc() {{\n", i, i, i)
		case 3, 4:   fmt.sbprintf(&sb, "+\tvalue_%d := compute(%d) // added line\n", i, i * 3)
		case 7:      fmt.sbprintf(&sb, "-\told_value_%d := legacy(%d)\n", i, i)
		case:        fmt.sbprintf(&sb, " \tcontext line %d with some typical code length here\n", i)
		}
		ends[i] = strings.builder_len(sb)
	}
	text = strings.to_string(sb)

	spans = make([]tui.Span, lines)
	start := 0
	for end, i in ends {
		line := text[start:end]
		style := app.S.diff_meta if line[0] == '@' else app.S.diff_add if line[0] == '+' else app.S.diff_rem if line[0] == '-' else tui.STYLE_DEFAULT
		spans[i] = {line, style}
		start = end
	}
	return
}

percentiles :: proc(d: []time.Duration) -> string {
	slice.sort(d)
	us :: proc(d: time.Duration) -> f64 { return time.duration_microseconds(d) }
	return fmt.tprintf("%.1f / %.1f / %.1f", us(d[len(d) / 2]), us(d[len(d) * 99 / 100]), us(d[len(d) - 1]))
}

mean_us :: proc(d: []time.Duration) -> f64 {
	total: time.Duration
	for x in d { total += x }
	return time.duration_microseconds(total) / f64(len(d))
}
