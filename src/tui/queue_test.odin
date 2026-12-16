package tui

import "base:runtime"
import "core:mem"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

// The post queue is process-global and tests run in parallel: every test that
// posts or polls takes this lock and starts from an empty queue.
@(private)
queue_test_mu: sync.Mutex

@(private)
queue_test_begin :: proc() {
	sync.mutex_lock(&queue_test_mu)
	for next_posted() != nil {}
}

@(test)
test_post_event_order :: proc(t: ^testing.T) {
	queue_test_begin()
	defer sync.mutex_unlock(&queue_test_mu)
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
	queue_test_begin()
	defer sync.mutex_unlock(&queue_test_mu)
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
	testing.expect(t, false, "task never posted a result")
}

@(private = "file")
slow_work :: proc(data: rawptr) -> rawptr {
	counter := cast(^int)data
	time.sleep(30 * time.Millisecond)
	sync.atomic_add(counter, 1)
	return nil
}

@(test)
test_tasks_wait_joins_workers :: proc(t: ^testing.T) {
	queue_test_begin()
	defer sync.mutex_unlock(&queue_test_mu)
	finished := 0
	for _ in 0 ..< 8 { run_task(7, &finished, slow_work) }
	testing.expect(t, tasks_running() > 0, "the workers are still sleeping")

	tasks_wait()
	// Nothing is running any more, and every worker has run to completion
	// (`finished` is a stack variable: a worker outliving this test would write to freed memory).
	testing.expect_value(t, sync.atomic_load(&finished), 8)
	testing.expect_value(t, tasks_running(), 0)
	testing.expect_value(t, len(pool.threads), 0)

	// Each task posted its result before it was joined.
	posted := 0
	for ev := next_posted(); ev != nil; ev = next_posted() { posted += 1 }
	testing.expect_value(t, posted, 8)

	tasks_wait() // idempotent
}

@(test)
test_finished_threads_are_reaped :: proc(t: ^testing.T) {
	queue_test_begin()
	defer sync.mutex_unlock(&queue_test_mu)
	finished := 0
	// Many short tasks, one after another: the pool must not keep a thread per task ever started.
	for _ in 0 ..< 40 {
		run_task(1, &finished, slow_work)
		time.sleep(35 * time.Millisecond)
	}
	sync.mutex_lock(&pool.mu)
	pooled := len(pool.threads)
	sync.mutex_unlock(&pool.mu)
	testing.expect(t, pooled <= 3, "finished threads are joined and freed as new tasks start")
	tasks_wait()
	testing.expect_value(t, sync.atomic_load(&finished), 40)
	for next_posted() != nil {}
}

// A tracking allocator torn down right after tasks_wait must never be touched by a worker afterwards.
@(private = "file")
allocating_work :: proc(data: rawptr) -> rawptr {
	time.sleep(20 * time.Millisecond)
	p := new([64]int) // allocated with the caller's allocator, handed to the "handler"
	return p
}

@(test)
test_workers_do_not_outlive_the_callers_allocator :: proc(t: ^testing.T) {
	queue_test_begin()
	defer sync.mutex_unlock(&queue_test_mu)

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, runtime.heap_allocator())
	{
		context.allocator = mem.tracking_allocator(&track)
		for _ in 0 ..< 6 { run_task(3, nil, allocating_work) }
		tasks_wait()
		for ev := next_posted(); ev != nil; ev = next_posted() { // the handler frees what a task returned
			ce := ev.(Custom_Event)
			free(ce.data)
		}
	}
	allocated := track.total_allocation_count
	live := len(track.allocation_map)
	mem.tracking_allocator_destroy(&track) // after this, a still-running worker would corrupt memory
	testing.expect(t, allocated >= 6, "the workers allocated through the tracking allocator")
	testing.expect_value(t, live, 0)
	time.sleep(50 * time.Millisecond) // a straggler would crash or be flagged by the test runner here
}
