package git

import "core:strconv"
import "core:strings"

// Commit is one history entry. Strings slice into Commit_List.raw.
Commit :: struct {
	hash:    string,
	author:  string,
	time:    i64, // unix seconds
	refs:    string, // decorations, e.g. "HEAD -> main, origin/main"
	subject: string,
}

commit_short :: proc(c: Commit) -> string { return c.hash[:min(len(c.hash), 7)] }

Commit_List :: struct {
	commits: []Commit,
	raw:     string,
}

commit_list_free :: proc(l: ^Commit_List, allocator := context.allocator) {
	delete(l.commits, allocator)
	delete(l.raw, allocator)
	l^ = {}
}

LOG_FORMAT :: "--format=%H%x1f%an%x1f%at%x1f%D%x1f%s"

// log_load returns up to `limit` commits reachable from `ref` ("" = HEAD). A
// repository with no commits yet yields an empty list rather than an error.
log_load :: proc(limit: int, ref := "", dir := "", allocator := context.allocator) -> (l: Commit_List, err: string) {
	args := make([dynamic]string, context.temp_allocator)
	append(&args, "log", "-z", LOG_FORMAT, "-n", int_str(limit))
	if ref != "" { append(&args, ref, "--") } // "--": the ref is never a path
	res := run(args[:], dir, allocator)
	defer delete(res.stderr, allocator)
	if !res.ok {
		delete(res.stdout, allocator)
		if strings.contains(res.stderr, "does not have any commits") { return {}, "" }
		return {}, strings.clone(strings.trim_space(res.stderr), allocator)
	}
	return log_parse(res.stdout, allocator), ""
}

// log_parse parses `log -z --format=...` output. It takes ownership of `raw`.
log_parse :: proc(raw: string, allocator := context.allocator) -> (l: Commit_List) {
	l.raw = raw
	commits := make([dynamic]Commit, allocator)
	rest := raw
	for len(rest) > 0 {
		rec: string
		rec, rest = next_nul(rest)
		rec = strings.trim_left(rec, "\n") // git separates -z records with NUL after a newline in some versions
		f := strings.split_n(rec, "\x1f", 5, context.temp_allocator)
		if len(f) != 5 { continue }
		t, _ := strconv.parse_i64(f[2])
		append(&commits, Commit{hash = f[0], author = f[1], time = t, refs = f[3], subject = f[4]})
	}
	l.commits = commits[:]
	return
}

@(private)
int_str :: proc(n: int) -> string {
	buf: [24]byte
	return strings.clone(strconv.write_int(buf[:], i64(n), 10), context.temp_allocator)
}
