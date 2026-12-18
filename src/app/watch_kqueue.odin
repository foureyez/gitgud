#+build darwin, freebsd, openbsd, netbsd
package app

import "core:strings"
import "core:sys/kqueue"
import "core:sys/posix"

// Fs_Watch is a kqueue over the git directory (see watch.odin). kqueue watches
// open files, so it keeps one descriptor per watched directory / file.
Fs_Watch :: struct {
	fd:        int, // the kqueue; > 0 when open (0, the zero value, and -1 mean no watcher)
	git_dir:   string, // owned
	vnodes:    [dynamic]posix.FD,
}

fs_watch_open :: proc(git_dir: string) -> Fs_Watch {
	kq, err := kqueue.kqueue()
	if err != .NONE { return {fd = -1} }
	posix.fcntl(kq, .SETFD, posix.FD_CLOEXEC)
	w := Fs_Watch{fd = int(kq), git_dir = strings.clone(git_dir)}
	fs_watch_arm(&w, git_dir)
	return w
}

@(private = "file")
fs_watch_arm :: proc(w: ^Fs_Watch, git_dir: string) {
	paths := make([dynamic]cstring, context.temp_allocator)
	append(&paths, ..watch_dirs(git_dir))
	append(&paths, ..watch_files(git_dir))
	for path in paths {
		fd := posix.open(path, {})
		if fd < 0 { continue }
		posix.fcntl(fd, .SETFD, posix.FD_CLOEXEC)
		ev := kqueue.KEvent{ident = uintptr(fd), filter = .VNode, flags = {.Add, .Clear}}
		ev.fflags.vnode = {.Write, .Extend, .Delete, .Rename, .Attrib}
		changes := [1]kqueue.KEvent{ev}
		if _, kerr := kqueue.kevent(kqueue.KQ(w.fd), changes[:], nil, nil); kerr != .NONE {
			posix.close(fd)
			continue
		}
		append(&w.vnodes, fd)
	}
}

fs_watch_disarm :: proc(w: ^Fs_Watch) {
	for fd in w.vnodes { posix.close(fd) } // closing a descriptor drops its kevent
	clear(&w.vnodes)
}

// fs_watch_drain empties the queue and reports whether anything arrived. Files
// git replaces (index, HEAD ...) leave a stale descriptor behind, so after a
// change every watch is opened again.
fs_watch_drain :: proc(w: ^Fs_Watch) -> (changed: bool) {
	if w.fd <= 0 { return }
	events: [32]kqueue.KEvent
	zero: posix.timespec
	for {
		n, err := kqueue.kevent(kqueue.KQ(w.fd), nil, events[:], &zero)
		if err != .NONE || n <= 0 { break }
		changed = true
	}
	if changed {
		fs_watch_disarm(w)
		fs_watch_arm(w, w.git_dir)
	}
	return
}

fs_watch_close :: proc(w: ^Fs_Watch) {
	fs_watch_disarm(w)
	delete(w.vnodes)
	delete(w.git_dir)
	if w.fd > 0 { posix.close(posix.FD(w.fd)) }
	w^ = {}
}
