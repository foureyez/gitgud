#+build windows
#+private
package tui

import win "core:sys/windows"
import "core:unicode/utf16"

saved_in_mode, saved_out_mode: win.DWORD
saved_in_cp, saved_out_cp: win.CODEPAGE

// Enables VT sequences on both handles so the ANSI renderer and the escape
// sequence parser in events.odin work unchanged (Windows 10 1809+).
_enable_raw_mode :: proc() {
	stdin := win.GetStdHandle(win.STD_INPUT_HANDLE)
	stdout := win.GetStdHandle(win.STD_OUTPUT_HANDLE)
	win.GetConsoleMode(stdin, &saved_in_mode)
	win.GetConsoleMode(stdout, &saved_out_mode)
	saved_in_cp, saved_out_cp = win.GetConsoleCP(), win.GetConsoleOutputCP()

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
	win.SetConsoleMode(win.GetStdHandle(win.STD_INPUT_HANDLE), saved_in_mode)
	win.SetConsoleMode(win.GetStdHandle(win.STD_OUTPUT_HANDLE), saved_out_mode)
	win.SetConsoleCP(saved_in_cp)
	win.SetConsoleOutputCP(saved_out_cp)
}

_terminal_size :: proc() -> (width, height: u16) {
	info: win.CONSOLE_SCREEN_BUFFER_INFO
	if !win.GetConsoleScreenBufferInfo(win.GetStdHandle(win.STD_OUTPUT_HANDLE), &info) { return 0, 0 }
	w := info.srWindow
	return u16(w.Right - w.Left + 1), u16(w.Bottom - w.Top + 1)
}

// _read_input waits up to 100 ms for console input and converts the UTF-16
// characters of key-down events (VT sequences included) to UTF-8.
_read_input :: proc(buf: []byte) -> int {
	stdin := win.GetStdHandle(win.STD_INPUT_HANDLE)
	if win.WaitForSingleObject(stdin, 100) != win.WAIT_OBJECT_0 { return 0 }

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
