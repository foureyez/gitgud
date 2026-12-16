package git

import "core:strconv"
import "core:strings"

// Stash is one stash entry. Strings slice into Stash_List.raw.
Stash :: struct {
	ref:     string, // "stash@{0}" (a position: it changes when stashes are added or dropped)
	hash:    string, // the stash commit: what identifies it for good
	time:    i64,
	message: string, // e.g. "WIP on main: abc1234 subject"
}

Stash_List :: struct {
	stashes: []Stash,
	raw:     string,
}

stash_list_free :: proc(l: ^Stash_List, allocator := context.allocator) {
	delete(l.stashes, allocator)
	delete(l.raw, allocator)
	l^ = {}
}

stash_load :: proc(dir := "", allocator := context.allocator) -> (l: Stash_List, err: string) {
	res := run({"stash", "list", "-z", "--format=%gd%x1f%at%x1f%gs%x1f%H"}, dir, allocator)
	defer delete(res.stderr, allocator)
	if !res.ok {
		delete(res.stdout, allocator)
		return {}, strings.clone(strings.trim_space(res.stderr), allocator)
	}
	return stash_parse(res.stdout, allocator), ""
}

stash_parse :: proc(raw: string, allocator := context.allocator) -> (l: Stash_List) {
	l.raw = raw
	stashes := make([dynamic]Stash, allocator)
	rest := raw
	for len(rest) > 0 {
		rec: string
		rec, rest = next_nul(rest)
		f := strings.split_n(strings.trim_left(rec, "\n"), "\x1f", 4, context.temp_allocator)
		if len(f) != 4 { continue }
		t, _ := strconv.parse_i64(f[1])
		append(&stashes, Stash{ref = f[0], hash = f[3], time = t, message = f[2]})
	}
	l.stashes = stashes[:]
	return
}

Stash_Op :: enum {
	Apply, // put the changes back, keep the stash
	Pop, // apply, then drop the stash (only when it applied cleanly)
	Drop, // delete the stash
}

// stash_resolve finds where the stash with commit `hash` is now: "stash@{N}".
// Positions shift when stashes are added or dropped (even from another
// terminal), so acting on a remembered position could hit a different stash.
stash_resolve :: proc(hash: string, dir := "", allocator := context.allocator) -> (ref: string, err: string) {
	res := run({"stash", "list", "--format=%H"}, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return "", error_text(res, allocator) }
	rest := res.stdout
	i := 0
	for line in strings.split_lines_iterator(&rest) {
		if strings.trim_space(line) == hash { return strings.concatenate({"stash@{", int_str(i), "}"}, allocator), "" }
		i += 1
	}
	return "", strings.clone("That stash no longer exists: the list has changed, reload it (r)", allocator)
}

// stash_run applies, pops or drops the stash with commit `hash`. A pop that
// hits conflicts leaves the stash in place (git says so in the error text).
stash_run :: proc(op: Stash_Op, hash: string, dir := "", allocator := context.allocator) -> (err: string) {
	ref, rerr := stash_resolve(hash, dir, allocator)
	if rerr != "" { return rerr }
	defer delete(ref, allocator)
	verb: string
	switch op {
	case .Apply: verb = "apply"
	case .Pop: verb = "pop"
	case .Drop: verb = "drop"
	}
	res := run({"stash", verb, "-q", ref} if op != .Drop else {"stash", "drop", "-q", ref}, dir, allocator)
	defer run_result_free(&res, allocator)
	if !res.ok { return error_text(res, allocator) }
	return ""
}
