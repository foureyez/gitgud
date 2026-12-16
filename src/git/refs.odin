package git

import "core:strconv"
import "core:strings"

// Ref_Kind selects which family of refs to list.
Ref_Kind :: enum {
	Branches, // refs/heads first, then refs/remotes
	Tag, // refs/tags
}

// Ref is one branch or tag. Strings slice into Ref_List.raw.
Ref :: struct {
	full:     string, // "refs/heads/main"
	name:     string, // "main", "origin/main", "v1.0"
	hash:     string,
	upstream: string, // local branches: "origin/main" ("" if none)
	track:    string, // "[ahead 1, behind 2]", "[gone]" or ""
	current:  bool, // the checked-out branch
	time:     i64, // committer / tagger date, unix seconds
	subject:  string,
}

ref_is_remote :: proc(r: Ref) -> bool { return strings.has_prefix(r.full, "refs/remotes/") }

Ref_List :: struct {
	refs: []Ref,
	raw:  string,
}

ref_list_free :: proc(l: ^Ref_List, allocator := context.allocator) {
	delete(l.refs, allocator)
	delete(l.raw, allocator)
	l^ = {}
}

REFS_FORMAT :: "--format=%(refname)%1f%(refname:short)%1f%(objectname)%1f%(HEAD)%1f%(upstream:short)%1f%(upstream:track)%1f%(creatordate:unix)%1f%(contents:subject)"

// refs_load lists refs of one kind, newest first. Branches lists local
// branches before remote ones (the last --sort has the highest priority:
// refname:rstrip=-2 groups "refs/heads" ahead of "refs/remotes").
refs_load :: proc(kind: Ref_Kind, dir := "", allocator := context.allocator) -> (l: Ref_List, err: string) {
	args: []string
	switch kind {
	case .Branches: args = {"for-each-ref", "--sort=-creatordate", "--sort=refname:rstrip=-2", REFS_FORMAT, "refs/heads", "refs/remotes"}
	case .Tag: args = {"for-each-ref", "--sort=-creatordate", REFS_FORMAT, "refs/tags"}
	}
	res := run(args, dir, allocator)
	defer delete(res.stderr, allocator)
	if !res.ok {
		delete(res.stdout, allocator)
		return {}, strings.clone(strings.trim_space(res.stderr), allocator)
	}
	return refs_parse(res.stdout, allocator), ""
}

// refs_parse parses for-each-ref output (one record per line, fields
// separated by 0x1f). Remote HEAD aliases (origin/HEAD) are dropped.
// It takes ownership of `raw`.
refs_parse :: proc(raw: string, allocator := context.allocator) -> (l: Ref_List) {
	l.raw = raw
	refs := make([dynamic]Ref, allocator)
	rest := raw
	for line in strings.split_lines_iterator(&rest) {
		f := strings.split_n(line, "\x1f", 8, context.temp_allocator)
		if len(f) != 8 || strings.has_suffix(f[0], "/HEAD") { continue }
		t, _ := strconv.parse_i64(f[6])
		append(&refs, Ref{full = f[0], name = f[1], hash = f[2], current = f[3] == "*", upstream = f[4], track = f[5], time = t, subject = f[7]})
	}
	l.refs = refs[:]
	return
}
