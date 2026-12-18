#+build linux
package app

import "core:sys/linux"

// Fs_Watch is an inotify instance over the git directory (see watch.odin).
Fs_Watch :: struct {
	fd: int, // > 0 when open (0, the zero value, and -1 mean no watcher)
}

fs_watch_open :: proc(git_dir: string) -> Fs_Watch {
	fd, err := linux.inotify_init1({.NONBLOCK, .CLOEXEC})
	if err != .NONE { return {fd = -1} }
	w := Fs_Watch{fd = int(fd)}
	mask := linux.Inotify_Event_Mask{.CREATE, .DELETE, .MODIFY, .MOVED_FROM, .MOVED_TO, .DELETE_SELF, .MOVE_SELF}
	for dir in watch_dirs(git_dir) {
		linux.inotify_add_watch(fd, dir, mask) // a directory that is missing is simply not watched
	}
	return w
}

// fs_watch_drain empties the queue and reports whether anything arrived.
fs_watch_drain :: proc(w: ^Fs_Watch) -> (changed: bool) {
	if w.fd <= 0 { return }
	buf: [4096]byte
	for {
		n, err := linux.read(linux.Fd(w.fd), buf[:])
		if err != .NONE || n <= 0 { break }
		changed = true
	}
	return
}

fs_watch_close :: proc(w: ^Fs_Watch) {
	if w.fd > 0 { linux.close(linux.Fd(w.fd)) }
	w^ = {}
}
