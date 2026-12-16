/*
Package prof is an opt-in profiler that writes Spall traces
(https://gravitymoth.com/spall/). Every procedure compiles to a no-op unless
the program is built with `-define:PROFILE=true`.

	prof.init("gitgud.spall")
	defer prof.shutdown()

	draw :: proc() {
		prof.scope(#procedure) // recorded until draw returns
		...
	}

`-define:PROFILE_AUTO=true` additionally records every procedure call through
Odin's instrumentation hooks, including `core:` helpers called per cell. That
finds hotspots nobody has annotated, but slows frames down 10-20x and writes
~1 GB per few dozen frames: use it only for short sessions. For whole-program
hotspots without rebuilding, a sampling profiler (Instruments, perf, VTune,
Superluminal) on a `-debug` build is usually the better tool.

Open the trace in the Spall viewer: https://gravitymoth.com/spall/spall-web.html
*/
package prof

// Only referenced when profiling is enabled.
@(require) import "base:runtime"
@(require) import "core:prof/spall"
@(require) import "core:sync"

ENABLED :: #config(PROFILE, false)
AUTO    :: ENABLED && #config(PROFILE_AUTO, false)

when ENABLED {
	@(private)
	spall_ctx: spall.Context
	@(private, thread_local)
	spall_buf: spall.Buffer
	@(private)
	backing: []u8

	// init starts writing a trace to `path`. Timestamps come from the OS
	// monotonic clock in nanoseconds, so there is no TSC calibration delay.
	@(no_instrumentation)
	init :: proc(path: string) -> bool {
		ok: bool
		spall_ctx, ok = spall.context_create_with_scale(path, false, 1)
		if !ok { return false }
		backing = make([]u8, spall.BUFFER_DEFAULT_SIZE)
		spall_buf = spall.buffer_create(backing, u32(sync.current_thread_id()))
		return true
	}

	// shutdown flushes the remaining events and closes the trace file.
	@(no_instrumentation)
	shutdown :: proc() {
		if spall_buf.data == nil { return }
		spall.buffer_destroy(&spall_ctx, &spall_buf)
		spall.context_destroy(&spall_ctx)
		delete(backing)
	}

	// scope records an event named `name` that ends when the calling scope exits.
	@(deferred_none = end, no_instrumentation)
	scope :: proc "contextless" (name: string, loc := #caller_location) {
		begin(name, loc)
	}

	@(no_instrumentation)
	begin :: proc "contextless" (name: string, loc := #caller_location) {
		if spall_buf.data != nil { spall._buffer_begin(&spall_ctx, &spall_buf, name, "", loc) }
	}

	@(no_instrumentation)
	end :: proc "contextless" () {
		if spall_buf.data != nil { spall._buffer_end(&spall_ctx, &spall_buf) }
	}
} else {
	init :: proc(path: string) -> bool { return true }
	shutdown :: proc() {}
	scope :: #force_inline proc "contextless" (name: string, loc := #caller_location) {}
	begin :: #force_inline proc "contextless" (name: string, loc := #caller_location) {}
	end :: #force_inline proc "contextless" () {}
}

when AUTO {
	@(instrumentation_enter, private)
	auto_enter :: proc "contextless" (proc_address, call_site_return_address: rawptr, loc: runtime.Source_Code_Location) {
		begin("", loc) // "" → the procedure name from `loc`
	}

	@(instrumentation_exit, private)
	auto_exit :: proc "contextless" (proc_address, call_site_return_address: rawptr, loc: runtime.Source_Code_Location) {
		end()
	}
}
