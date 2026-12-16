package tui

import "core:sync"
import "core:testing"
import "core:thread"

@(test)
test_post_event_order :: proc(t: ^testing.T) {
	term := terminal_create(Rect{0, 0, 4, 2})
	defer terminal_free(&term)
	// Headless: no doorbell, so poll with a zero timeout reads only the queue.
	post_event(Custom_Event{kind = 1})
	post_event(Custom_Event{kind = 2})
	a, _ := poll_event(&term, 0).(Custom_Event)
	b, _ := poll_event(&term, 0).(Custom_Event)
	testing.expect_value(t, a.kind, 1)
	testing.expect_value(t, b.kind, 2)
	testing.expect(t, next_posted() == nil)
}

@(private = "file")
double :: proc(data: rawptr) -> rawptr {
	return rawptr(uintptr(data) * 2)
}

@(test)
test_run_task :: proc(t: ^testing.T) {
	run_task(7, rawptr(uintptr(21)), double)
	// Spin until the worker posts its result (bounded).
	for _ in 0 ..< 5000 {
		if ev := next_posted(); ev != nil {
			c, ok := ev.(Custom_Event)
			testing.expect(t, ok)
			testing.expect_value(t, c.kind, 7)
			testing.expect_value(t, uintptr(c.data), 42)
			return
		}
		thread.yield()
		sync.cpu_relax()
	}
	testing.fail_now(t, "task never posted a result")
}
