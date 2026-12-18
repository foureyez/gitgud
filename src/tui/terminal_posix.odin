#+build linux, darwin, freebsd, openbsd, netbsd
#+private
package tui

import "core:c"
import "core:os"
import "core:strings"
import "core:sys/posix"

when ODIN_OS == .Darwin {
	foreign import libc "system:System"
} else {
	foreign import libc "system:c"
}

foreign libc {
	ioctl :: proc(fd: c.int, request: c.ulong, #c_vararg args: ..any) -> c.int ---
}

when ODIN_OS == .Linux {
	TIOCGWINSZ :: 0x5413
} else {
	TIOCGWINSZ :: 0x40087468 // BSD / macOS
}

Winsize :: struct {
	rows, cols:     c.ushort,
	xpixel, ypixel: c.ushort,
}

SIGWINCH :: posix.Signal(28) // same value on Linux, macOS and the BSDs; not in core:sys/posix

_TtyHandle :: posix.termios

_enable_raw_mode :: proc() {
	posix.tcgetattr(posix.STDIN_FILENO, &tty.handle)
	tty.raw = true

	raw := tty.handle
	raw.c_lflag -= {.ECHO, .ICANON, .ISIG, .IEXTEN}
	raw.c_iflag -= {.IXON, .ICRNL, .BRKINT, .INPCK, .ISTRIP}
	raw.c_oflag -= {.OPOST}
	raw.c_cflag += posix.CSIZE // CS8: 8-bit characters
	// read() returns after at most 100 ms, even with no input.
	raw.c_cc[.VMIN] = 0
	raw.c_cc[.VTIME] = 1

	posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &raw)
}

_disable_raw_mode :: proc() {
	posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &tty.handle)
}

_terminal_size :: proc() -> (width, height: u16) {
	ws: Winsize
	if ioctl(c.int(posix.STDOUT_FILENO), TIOCGWINSZ, &ws) != 0 { return 0, 0 }
	return u16(ws.cols), u16(ws.rows)
}

wake_fds: [2]posix.FD = {-1, -1}

_wake_init :: proc() {
	if wake_fds[0] != -1 { return }
	if posix.pipe(&wake_fds) != .OK {
		wake_fds = {-1, -1}
		return
	}
	for fd in wake_fds {
		flags := posix.fcntl(fd, .GETFL)
		posix.fcntl(fd, .SETFL, flags | transmute(c.int)posix.O_Flags{.NONBLOCK})
	}
	posix.signal(SIGWINCH, sigwinch_handler)
}

_wake_destroy :: proc() {
	if wake_fds[0] == -1 { return }
	posix.signal(SIGWINCH, auto_cast posix.SIG_DFL)
	posix.close(wake_fds[0])
	posix.close(wake_fds[1])
	wake_fds = {-1, -1}
}

// _wake interrupts a blocked _read_input; safe from any thread or signal handler.
_wake :: proc "contextless" () {
	if wake_fds[1] == -1 { return }
	b: u8 = 1
	posix.write(wake_fds[1], &b, 1) // pipe full == already awake
}

sigwinch_handler :: proc "c" (_: posix.Signal) {
	_wake()
}

// _suspend stops the process (shell job control) until it is continued.
_suspend :: proc() {
	posix.kill(posix.getpid(), .SIGSTOP)
}

// extra_wait_fd is an application file descriptor (the file watcher's) that also ends a wait.
extra_wait_fd: posix.FD = -1

_set_wait_fd :: proc(fd: int) {
	extra_wait_fd = posix.FD(fd)
}

// _read_input waits up to timeout_ms (-1 = forever) for stdin or a wake-up, and
// with `watch` also for extra_wait_fd to become readable (the caller drains it).
// Returns the number of input bytes read (0 on timeout, wake-up, watch or error).
_read_input :: proc(buf: []byte, timeout_ms: int, watch := false) -> int {
	fds: [3]posix.pollfd
	fds[0] = {fd = posix.STDIN_FILENO, events = {.IN}}
	nfds := posix.nfds_t(1)
	wake_i := -1
	if wake_fds[0] != -1 {
		wake_i = int(nfds)
		fds[nfds] = {fd = wake_fds[0], events = {.IN}}
		nfds += 1
	}
	if watch && extra_wait_fd != -1 {
		fds[nfds] = {fd = extra_wait_fd, events = {.IN}}
		nfds += 1
	}
	if posix.poll(&fds[0], nfds, c.int(timeout_ms)) <= 0 { return 0 }

	if wake_i >= 0 && .IN in fds[wake_i].revents {
		drain: [64]byte
		for posix.read(wake_fds[0], &drain[0], len(drain)) > 0 {}
	}
	if .IN in fds[0].revents {
		return max(int(posix.read(posix.STDIN_FILENO, raw_data(buf), len(buf))), 0)
	}
	return 0
}

_color_depth_detect :: proc() -> Color_Depth {
	colorterm := os.get_env("COLORTERM", context.temp_allocator)
	if colorterm == "truecolor" || colorterm == "24bit" { return .True_Color }
	term := os.get_env("TERM", context.temp_allocator)
	if strings.has_suffix(term, "-direct") { return .True_Color }
	if strings.has_suffix(term, "256color") { return .Ansi256 }
	return .Ansi16
}
