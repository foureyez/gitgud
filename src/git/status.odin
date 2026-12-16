package git

import "core:strconv"
import "core:strings"

// Entry_Kind classifies one `git status` record.
Entry_Kind :: enum {
	Ordinary, // changed tracked file
	Renamed, // renamed or copied (orig_path is set)
	Unmerged, // conflict
	Untracked,
}

// Entry is one changed path. x is the staged (index) state and y the unstaged
// (worktree) state, as in `git status --short`; ' ' means unchanged.
// Untracked files have x == y == '?'. Strings slice into Status.raw.
Entry :: struct {
	path:      string,
	orig_path: string,
	x, y:      u8,
	kind:      Entry_Kind,
}

entry_is_staged :: proc(e: Entry) -> bool { return e.kind != .Untracked && e.x != ' ' }
entry_is_unstaged :: proc(e: Entry) -> bool { return e.kind == .Untracked || e.y != ' ' }

// Status is the parsed result of `git status --porcelain=v2 --branch -z`.
// Free with status_free.
Status :: struct {
	branch:   string, // "(detached)" when detached; "" before parsing
	oid:      string, // "(initial)" on an unborn branch
	upstream: string,
	ahead:    int,
	behind:   int,
	entries:  []Entry,
	raw:      string, // owns the text that every string above slices into
}

status_free :: proc(s: ^Status, allocator := context.allocator) {
	delete(s.entries, allocator)
	delete(s.raw, allocator)
	s^ = {}
}

// status_load runs git status in dir and parses it.
status_load :: proc(dir := "", allocator := context.allocator) -> (s: Status, err: string) {
	res := run({"status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all"}, dir, allocator)
	defer delete(res.stderr, allocator)
	if !res.ok {
		delete(res.stdout, allocator)
		return {}, strings.clone(strings.trim_space(res.stderr), allocator)
	}
	return status_parse(res.stdout, allocator), ""
}

// status_parse parses porcelain v2 -z output. It takes ownership of `raw`.
status_parse :: proc(raw: string, allocator := context.allocator) -> (s: Status) {
	s.raw = raw
	entries := make([dynamic]Entry, allocator)
	rest := raw
	for len(rest) > 0 {
		rec: string
		rec, rest = next_nul(rest)
		if rec == "" { continue }
		switch rec[0] {
		case '#':
			parse_header(&s, rec)
		case '1': // 1 XY sub mH mI mW hH hI path
			f := split_n(rec, 9)
			if len(f) == 9 { append(&entries, Entry{path = f[8], x = xy(f[1], 0), y = xy(f[1], 1), kind = .Ordinary}) }
		case '2': // 2 XY sub mH mI mW hH hI Xscore path NUL origPath
			f := split_n(rec, 10)
			orig: string
			orig, rest = next_nul(rest)
			if len(f) == 10 {
				append(&entries, Entry{path = f[9], orig_path = orig, x = xy(f[1], 0), y = xy(f[1], 1), kind = .Renamed})
			}
		case 'u': // u XY sub m1 m2 m3 mW h1 h2 h3 path
			f := split_n(rec, 11)
			if len(f) == 11 { append(&entries, Entry{path = f[10], x = xy(f[1], 0), y = xy(f[1], 1), kind = .Unmerged}) }
		case '?':
			if len(rec) > 2 { append(&entries, Entry{path = rec[2:], x = '?', y = '?', kind = .Untracked}) }
		}
	}
	s.entries = entries[:]
	return
}

@(private)
parse_header :: proc(s: ^Status, rec: string) {
	switch {
	case strings.has_prefix(rec, "# branch.head "):
		s.branch = rec[len("# branch.head "):]
		if s.branch == "(detached)" { s.branch = "(detached)" }
	case strings.has_prefix(rec, "# branch.oid "):
		s.oid = rec[len("# branch.oid "):]
	case strings.has_prefix(rec, "# branch.upstream "):
		s.upstream = rec[len("# branch.upstream "):]
	case strings.has_prefix(rec, "# branch.ab "):
		// "+<ahead> -<behind>"
		parts := strings.split(rec[len("# branch.ab "):], " ", context.temp_allocator)
		if len(parts) == 2 {
			s.ahead, _ = strconv.parse_int(parts[0][1:])
			s.behind, _ = strconv.parse_int(parts[1][1:])
		}
	}
}

// xy returns the i-th status char, mapping porcelain's '.' to ' '.
@(private)
xy :: proc(f: string, i: int) -> u8 {
	if i >= len(f) || f[i] == '.' { return ' ' }
	return f[i]
}

// next_nul splits off the text before the first NUL.
@(private)
next_nul :: proc(s: string) -> (rec, rest: string) {
	if i := strings.index_byte(s, 0); i >= 0 { return s[:i], s[i + 1:] }
	return s, ""
}

// split_n splits on single spaces into at most n fields; the last field keeps
// the remaining text verbatim (paths may contain spaces). Uses temp memory.
@(private)
split_n :: proc(s: string, n: int) -> []string {
	return strings.split_n(s, " ", n, context.temp_allocator)
}
