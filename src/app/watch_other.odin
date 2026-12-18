#+build !linux
#+build !darwin
#+build !freebsd
#+build !openbsd
#+build !netbsd
package app

// Fs_Watch is a stub: platforms without a file-watching backend (Windows) fall
// back to the timer in watch.odin.
Fs_Watch :: struct {
	fd: int,
}

fs_watch_open :: proc(git_dir: string) -> Fs_Watch { return {fd = -1} }
fs_watch_drain :: proc(w: ^Fs_Watch) -> bool { return false }
fs_watch_close :: proc(w: ^Fs_Watch) { w^ = {} }
