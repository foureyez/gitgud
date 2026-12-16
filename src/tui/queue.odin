package tui

import "base:runtime"
import "core:sync"
import "core:thread"

// The event queue lets any thread inject events into the UI loop: workers
// call post_event, the UI thread receives them from poll_event. The queue is
// unbounded (a fixed-size channel deadlocks when the UI is busy and workers
// block on send) and is paired with a doorbell that wakes a blocked
// poll_event.
@(private)
Event_Queue :: struct {
	mu:    sync.Mutex,
	items: [dynamic]Event,
	head:  int,
}

@(private)
queue: Event_Queue

// post_event enqueues ev and wakes poll_event. Safe to call from any thread.
post_event :: proc(ev: Event) {
	{
		sync.mutex_guard(&queue.mu)
		if queue.items.allocator.procedure == nil { queue.items.allocator = runtime.heap_allocator() }
		append(&queue.items, ev)
	}
	_wake()
}

// next_posted pops the oldest posted event, or nil if the queue is empty.
@(private)
next_posted :: proc() -> Event {
	sync.mutex_guard(&queue.mu)
	if queue.head >= len(queue.items) { return nil }
	ev := queue.items[queue.head]
	queue.head += 1
	if queue.head == len(queue.items) {
		clear(&queue.items)
		queue.head = 0
	}
	return ev
}

@(private)
Task :: struct {
	kind: int,
	data: rawptr,
	work: proc(data: rawptr) -> rawptr,
	logger:    runtime.Logger,
	allocator: runtime.Allocator,
}

// run_task runs work(data) on a background thread and posts the result as a
// Custom_Event{kind, result} when it finishes, so slow operations (git
// commands, file scans) never block the UI. The worker uses the caller's
// logger and allocator and has its own temp allocator. The handler owns the returned pointer.
run_task :: proc(kind: int, data: rawptr, work: proc(data: rawptr) -> rawptr) {
	task := new(Task, runtime.heap_allocator())
	task^ = Task{kind, data, work, context.logger, context.allocator}
	thread.create_and_start_with_data(task, proc(p: rawptr) {
			task := cast(^Task)p
			// Not a copy of the caller's context: its temp_allocator is the UI
			// thread's arena, which that thread frees every frame.
			context.logger = task.logger
			context.allocator = task.allocator
			result := task.work(task.data)
			post_event(Custom_Event{task.kind, result})
			free(task, runtime.heap_allocator())
		}, self_cleanup = true)
}
