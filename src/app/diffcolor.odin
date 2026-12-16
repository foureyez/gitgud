package app

import "core:strings"

import "../git"
import "../tui"

// colorize_diff splits diff / `git show` text into one Span per line, styled
// by its prefix. Spans keep their trailing '\n' and slice into `text`.
colorize_diff :: proc(text: string, styles: ^Styles = nil, allocator := context.allocator) -> []tui.Span {
	st := styles if styles != nil else &S
	spans := make([dynamic]tui.Span, allocator)
	rest := text
	for len(rest) > 0 {
		end := strings.index_byte(rest, '\n')
		end = len(rest) if end < 0 else end + 1
		line := rest[:end]
		rest = rest[end:]
		append(&spans, tui.Span{line, diff_line_style(line, st)})
	}
	return spans[:]
}

@(private = "file")
diff_line_style :: proc(line: string, st: ^Styles) -> tui.Style {
	switch {
	case strings.has_prefix(line, "+++"), strings.has_prefix(line, "---"): return st.diff_hdr
	case strings.has_prefix(line, "diff "), strings.has_prefix(line, "index "), strings.has_prefix(line, "new file"),
	     strings.has_prefix(line, "deleted file"), strings.has_prefix(line, "similarity "),
	     strings.has_prefix(line, "rename "), strings.has_prefix(line, "old mode"), strings.has_prefix(line, "new mode"):
		return st.diff_meta
	case strings.has_prefix(line, git.DIFF_HEADING): return st.header // "── Staged ──" / "── Unstaged ──"
	case strings.has_prefix(line, "@@"): return st.diff_hunk
	case strings.has_prefix(line, "commit "): return st.commit
	case strings.has_prefix(line, "Author:"), strings.has_prefix(line, "Date:"): return st.diff_meta
	case strings.has_prefix(line, "+"): return st.diff_add
	case strings.has_prefix(line, "-"): return st.diff_rem
	}
	return tui.STYLE_DEFAULT
}
