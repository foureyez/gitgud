package main

import "core:fmt"
import "core:mem"
import "core:os"

import "app"

main :: proc() {
	// Debug builds (-debug) track every allocation and report leaks and bad
	// frees to stderr on exit, after the terminal has been restored.
	when ODIN_DEBUG {
		track: mem.Tracking_Allocator
		mem.tracking_allocator_init(&track, context.allocator)
		defer mem.tracking_allocator_destroy(&track)
		context.allocator = mem.tracking_allocator(&track)
		defer report_allocations(&track)
	}

	app.run()
}

@(private = "file")
report_allocations :: proc(track: ^mem.Tracking_Allocator) {
	leaks := len(track.allocation_map)
	bad := len(track.bad_free_array)

	if leaks == 0 && bad == 0 { return }

	fmt.eprintfln("\n=== allocation report: %d leak(s), %d bad free(s) ===", leaks, bad)
	total := 0
	for _, entry in track.allocation_map {
		fmt.eprintfln("  leak %v bytes at %v", entry.size, entry.location)
		total += entry.size
	}
	for entry in track.bad_free_array {
		fmt.eprintfln("  bad free of %p at %v", entry.memory, entry.location)
	}
	if leaks > 0 { fmt.eprintfln("  total leaked: %d bytes", total) }
	os.exit(1)
}
