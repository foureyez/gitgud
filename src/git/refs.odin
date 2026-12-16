package git

import "core:strconv"
import "core:strings"

// Ref_Kind selects which family of refs to list.
Ref_Kind :: enum {
	Local, // refs/heads
	Remote, // refs/remotes
	Tag, // refs/tags
}

// Ref is one branch or tag. Strings slice into Ref_List.raw.
Ref :: struct {
	full:     string, // "refs/heads/main"
	name:     string, // "main", "origin/main", "v1.0"
	hash:     string,
	upstream: string, // local branches: "origin/main" ("" if none)
	track:    string, // git's own text: "[ahead 1, behind 2]", "[gone]" or ""
	ahead:    int, // commits only here (parsed from track)
	behind:   int, // commits only on the upstream
	gone:     bool, // the upstream branch no longer exists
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

// refs_load lists refs of one kind, newest first.
refs_load :: proc(kind: Ref_Kind, dir := "", allocator := context.allocator) -> (l: Ref_List, err: string) {
	pattern: string
	switch kind {
	case .Local: pattern = "refs/heads"
	case .Remote: pattern = "refs/remotes"
	case .Tag: pattern = "refs/tags"
	}
	args := []string{"for-each-ref", "--sort=-creatordate", REFS_FORMAT, pattern}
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
// track_parse reads git's `%(upstream:track)` text: "[ahead 1]", "[behind 2]",
// "[ahead 1, behind 2]", "[gone]" or "" (in sync, or no upstream).
track_parse :: proc(track: string) -> (ahead, behind: int, gone: bool) {
	s := strings.trim(track, "[] ")
	if s == "gone" { return 0, 0, true }
	for part in strings.split(s, ",", context.temp_allocator) {
		word, _, count := strings.partition(strings.trim_space(part), " ")
		n, _ := strconv.parse_int(count)
		switch word {
		case "ahead": ahead = n
		case "behind": behind = n
		}
	}
	return
}

// It takes ownership of `raw`.
refs_parse :: proc(raw: string, allocator := context.allocator) -> (l: Ref_List) {
	l.raw = raw
	refs := make([dynamic]Ref, allocator)
	rest := raw
	for line in strings.split_lines_iterator(&rest) {
		f := strings.split_n(line, "\x1f", 8, context.temp_allocator)
		if len(f) != 8 || strings.has_suffix(f[0], "/HEAD") { continue }
		t, _ := strconv.parse_i64(f[6])
		ahead, behind, gone := track_parse(f[5])
		append(&refs, Ref{full = f[0], name = f[1], hash = f[2], current = f[3] == "*", upstream = f[4], track = f[5], ahead = ahead, behind = behind, gone = gone, time = t, subject = f[7]})
	}
	l.refs = refs[:]
	return
}
