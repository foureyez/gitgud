package git

import "base:runtime"
import "core:os"
import "core:strings"

// Discarding changes is the one destructive operation gitgud has, so it is split
// in two: discard_plan decides, from the status entries alone, what will happen
// to each path (the confirmation dialog describes exactly this), and
// discard_apply runs it.

// Discard_Plan is what discarding a set of changed files does. The strings slice
// into the entries it was built from.
Discard_Plan :: struct {
	restore: []string, // tracked in HEAD (modified, deleted, staged ...): back to HEAD, index and working tree
	remove:  []string, // new files that were `git add`ed: removed from the index and deleted
	clean:   []string, // untracked files: deleted
	skipped: int, // conflicted files, left alone: resolve them first
}

discard_plan_free :: proc(p: ^Discard_Plan, allocator := context.allocator) {
	delete(p.restore, allocator)
	delete(p.remove, allocator)
	delete(p.clean, allocator)
	p^ = {}
}

discard_plan_len :: proc(p: Discard_Plan) -> int { return len(p.restore) + len(p.remove) + len(p.clean) }

// discard_plan lists what discarding all changes of `entries` does:
//   untracked file          -> deleted
//   new file added to index -> removed from the index and deleted
//   staged rename           -> the new name is removed and the old name restored
//   everything else         -> restored to HEAD, staged and unstaged changes alike
//   conflicted file         -> skipped
discard_plan :: proc(entries: []Entry, allocator := context.allocator) -> Discard_Plan {
	restore := make([dynamic]string, allocator)
	remove := make([dynamic]string, allocator)
	clean := make([dynamic]string, allocator)
	p: Discard_Plan
	for e in entries {
		switch e.kind {
		case .Unmerged: p.skipped += 1
		case .Untracked: append(&clean, e.path)
		case .Renamed:
			append(&remove, e.path)
			if e.x != 'C' && e.orig_path != "" { append(&restore, e.orig_path) } // a copy leaves its source alone
		case .Ordinary:
			if e.x == 'A' || e.y == 'A' { append(&remove, e.path) } else { append(&restore, e.path) }
		}
	}
	p.restore, p.remove, p.clean = restore[:], remove[:], clean[:]
	return p
}

// discard_apply carries out a plan in `dir`. Every step runs even if an earlier
// one failed, so one bad path does not leave the rest half done; the first error
// message is returned.
discard_apply :: proc(p: Discard_Plan, dir := "", allocator := context.allocator) -> (err: string) {
	first := ""
	step :: proc(args: []string, dir: string, first: ^string, allocator: runtime.Allocator) {
		res := run(args, dir, allocator)
		defer run_result_free(&res, allocator)
		if !res.ok && first^ == "" { first^ = strings.clone(strings.trim_space(res.stderr), allocator) }
	}

	if len(p.remove) > 0 {
		args := make([dynamic]string, context.temp_allocator)
		append(&args, "rm", "-f", "-q", "--ignore-unmatch", "--")
		append(&args, ..p.remove)
		step(args[:], dir, &first, allocator)
	}
	if len(p.restore) > 0 {
		args := make([dynamic]string, context.temp_allocator)
		append(&args, "checkout", "-q", "HEAD", "--")
		append(&args, ..p.restore)
		step(args[:], dir, &first, allocator)
	}
	if len(p.clean) > 0 {
		args := make([dynamic]string, context.temp_allocator)
		append(&args, "clean", "-f", "-d", "-q", "--")
		append(&args, ..p.clean)
		step(args[:], dir, &first, allocator)
		for path in p.clean { remove_empty_parents(dir, path) }
	}
	return first
}

// remove_empty_parents deletes the directories above a removed file that are
// now empty (git clean only deletes the file). os.remove refuses a directory
// that still has something in it, which is what stops the walk upwards.
@(private = "file")
remove_empty_parents :: proc(dir, path: string) {
	rel := path
	for {
		i := strings.last_index_byte(rel, '/')
		if i < 0 { return }
		rel = rel[:i]
		full := rel if dir == "" else strings.concatenate({dir, "/", rel}, context.temp_allocator)
		if os.remove(full) != nil { return }
	}
}
