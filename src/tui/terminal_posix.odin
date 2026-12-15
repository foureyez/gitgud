#+build linux, darwin, freebsd, openbsd, netbsd
#+private
package tui

import "core:c"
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

saved_termios: posix.termios

_enable_raw_mode :: proc() {
	posix.tcgetattr(posix.STDIN_FILENO, &saved_termios)
	raw := saved_termios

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
	posix.tcsetattr(posix.STDIN_FILENO, .TCSANOW, &saved_termios)
}

_terminal_size :: proc() -> (width, height: u16) {
	ws: Winsize
	if ioctl(c.int(posix.STDOUT_FILENO), TIOCGWINSZ, &ws) != 0 { return 0, 0 }
	return u16(ws.cols), u16(ws.rows)
}

_read_input :: proc(buf: []byte) -> int {
	return int(posix.read(posix.STDIN_FILENO, raw_data(buf), len(buf)))
}
