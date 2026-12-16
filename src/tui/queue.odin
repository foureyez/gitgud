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
// poll_event does this for you; call it directly only to drain the queue at
// shutdown (after tasks_wait) and free what the events carry.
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
	kind:      int,
	data:      rawptr,
	work:      proc(data: rawptr) -> rawptr,
	logger:    runtime.Logger,
	allocator: runtime.Allocator,
}

// Every worker thread is kept here until it is joined, so tasks_wait can block
// until they are all finished. Bookkeeping (this list, the Thread structs, the
// Task records) always uses the plain heap allocator: the caller's allocator may
// be a tracking allocator that is destroyed at exit, and no thread may touch it
// after tasks_wait has returned.
@(private)
Task_Pool :: struct {
	mu:      sync.Mutex,
	threads: [dynamic]^thread.Thread,
}

@(private)
pool: Task_Pool

// run_task runs work(data) on a background thread and posts the result as a
// Custom_Event{kind, result} when it finishes, so slow operations (git
// commands, file scans) never block the UI. The worker uses the caller's
// logger and allocator and has its own temp allocator. The handler owns the
// returned pointer. Call tasks_wait before tearing down the caller's allocator.
run_task :: proc(kind: int, data: rawptr, work: proc(data: rawptr) -> rawptr) {
	task := new(Task, runtime.heap_allocator())
	task^ = Task{kind, data, work, context.logger, context.allocator}

	context.allocator = runtime.heap_allocator() // the Thread struct remembers this as its creation allocator
	t := thread.create_and_start_with_data(task, proc(p: rawptr) {
			task := cast(^Task)p
			// Not a copy of the caller's context: its temp_allocator is the UI
			// thread's arena, which that thread frees every frame.
			context.logger = task.logger
			context.allocator = task.allocator
			result := task.work(task.data)
			post_event(Custom_Event{task.kind, result})
			free(task, runtime.heap_allocator())
		})

	sync.mutex_guard(&pool.mu)
	if pool.threads.allocator.procedure == nil { pool.threads.allocator = runtime.heap_allocator() }
	reap_finished()
	append(&pool.threads, t)
}

// reap_finished joins and frees the threads that have already finished, so the
// list does not grow with every task. Call with pool.mu held.
@(private)
reap_finished :: proc() {
	i := 0
	for i < len(pool.threads) {
		if t := pool.threads[i]; thread.is_done(t) {
			thread.destroy(t) // joins (already done) and frees
			unordered_remove(&pool.threads, i)
		} else {
			i += 1
		}
	}
}

// tasks_running is the number of background tasks that have not finished.
tasks_running :: proc() -> (n: int) {
	sync.mutex_guard(&pool.mu)
	for t in pool.threads { if !thread.is_done(t) { n += 1 } }
	return
}

// tasks_wait blocks until every task started by run_task has finished and its
// thread has been joined. Call it on the way out, before the allocator the
// tasks use is destroyed and before destroy() closes the doorbell they ring.
// Events the finished tasks posted are still queued: poll them and free what
// they carry.
tasks_wait :: proc() {
	for {
		sync.mutex_lock(&pool.mu)
		if len(pool.threads) == 0 {
			sync.mutex_unlock(&pool.mu)
			return
		}
		t := pop(&pool.threads)
		sync.mutex_unlock(&pool.mu)
		thread.destroy(t)
	}
}
