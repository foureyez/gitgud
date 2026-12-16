package git

import "core:strconv"
import "core:strings"

// Stash is one stash entry. Strings slice into Stash_List.raw.
Stash :: struct {
	ref:     string, // "stash@{0}"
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
	res := run({"stash", "list", "-z", "--format=%gd%x1f%at%x1f%gs"}, dir, allocator)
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
		f := strings.split_n(strings.trim_left(rec, "\n"), "\x1f", 3, context.temp_allocator)
		if len(f) != 3 { continue }
		t, _ := strconv.parse_i64(f[1])
		append(&stashes, Stash{ref = f[0], time = t, message = f[2]})
	}
	l.stashes = stashes[:]
	return
}
