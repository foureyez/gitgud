#+build windows
#+private
package tui

import win "core:sys/windows"
import "core:unicode/utf16"

_TtyHandle :: struct {
	in_mode, out_mode: win.DWORD,
	in_cp, out_cp:     win.CODEPAGE,
}

// Enables VT sequences on both handles so the ANSI renderer and the escape
// sequence parser in events.odin work unchanged (Windows 10 1809+).
_enable_raw_mode :: proc() {
	stdin := win.GetStdHandle(win.STD_INPUT_HANDLE)
	stdout := win.GetStdHandle(win.STD_OUTPUT_HANDLE)
	win.GetConsoleMode(stdin, &tty.handle.in_mode)
	win.GetConsoleMode(stdout, &tty.handle.out_mode)
	tty.handle.in_cp, tty.handle.out_cp = win.GetConsoleCP(), win.GetConsoleOutputCP()
	tty.raw = true

	win.SetConsoleMode(stdin, win.ENABLE_VIRTUAL_TERMINAL_INPUT | win.ENABLE_WINDOW_INPUT)
	win.SetConsoleMode(
		stdout,
		win.ENABLE_PROCESSED_OUTPUT |
		win.ENABLE_VIRTUAL_TERMINAL_PROCESSING |
		win.DISABLE_NEWLINE_AUTO_RETURN,
	)
	win.SetConsoleCP(.UTF8)
	win.SetConsoleOutputCP(.UTF8)
}

_disable_raw_mode :: proc() {
	win.SetConsoleMode(win.GetStdHandle(win.STD_INPUT_HANDLE), tty.handle.in_mode)
	win.SetConsoleMode(win.GetStdHandle(win.STD_OUTPUT_HANDLE), tty.handle.out_mode)
	win.SetConsoleCP(tty.handle.in_cp)
	win.SetConsoleOutputCP(tty.handle.out_cp)
}

_terminal_size :: proc() -> (width, height: u16) {
	info: win.CONSOLE_SCREEN_BUFFER_INFO
	if !win.GetConsoleScreenBufferInfo(win.GetStdHandle(win.STD_OUTPUT_HANDLE), &info) { return 0, 0 }
	w := info.srWindow
	return u16(w.Right - w.Left + 1), u16(w.Bottom - w.Top + 1)
}

wake_event: win.HANDLE

_wake_init :: proc() {
	if wake_event == nil { wake_event = win.CreateEventW(nil, false, false, nil) }
}

_wake_destroy :: proc() {
	if wake_event != nil { win.CloseHandle(wake_event) }
	wake_event = nil
}

// _wake interrupts a blocked _read_input; safe from any thread.
_wake :: proc "contextless" () {
	if wake_event != nil { win.SetEvent(wake_event) }
}

// _set_wait_fd is a no-op: there is no file watcher on Windows (the app polls).
_set_wait_fd :: proc(fd: int) {}

// _suspend is a no-op: Windows consoles have no job control.
_suspend :: proc() {}

// _read_input waits up to timeout_ms (-1 = forever) for console input and converts the UTF-16
// characters of key-down events (VT sequences included) to UTF-8.
_read_input :: proc(buf: []byte, timeout_ms: int, watch := false) -> int {
	stdin := win.GetStdHandle(win.STD_INPUT_HANDLE)
	handles := [2]win.HANDLE{stdin, wake_event}
	count_h := win.DWORD(2 if wake_event != nil else 1)
	timeout := win.INFINITE if timeout_ms < 0 else win.DWORD(timeout_ms)
	if win.WaitForMultipleObjects(count_h, &handles[0], false, timeout) != win.WAIT_OBJECT_0 { return 0 }

	records: [16]win.INPUT_RECORD
	count: win.DWORD
	if !win.ReadConsoleInputW(stdin, &records[0], len(records), &count) { return 0 }

	units: [len(records)]u16
	n := 0
	for r in records[:count] {
		if r.EventType != .KEY_EVENT { continue }
		k := r.Event.KeyEvent
		if k.bKeyDown && k.uChar.UnicodeChar != 0 {
			units[n] = u16(k.uChar.UnicodeChar)
			n += 1
		}
	}
	return utf16.decode_to_utf8(buf, units[:n])
}

// Windows consoles with virtual-terminal support (Windows 10 1703+) show 24-bit colour.
_color_depth_detect :: proc() -> Color_Depth {
	return .True_Color
}
