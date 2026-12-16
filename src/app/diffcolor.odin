package app

import "core:strings"

import "../tui"

// colorize_diff splits diff / `git show` text into one Span per line, styled
// by its prefix. Spans keep their trailing '\n' and slice into `text`.
colorize_diff :: proc(text: string, allocator := context.allocator) -> []tui.Span {
	spans := make([dynamic]tui.Span, allocator)
	rest := text
	for len(rest) > 0 {
		end := strings.index_byte(rest, '\n')
		end = len(rest) if end < 0 else end + 1
		line := rest[:end]
		rest = rest[end:]
		append(&spans, tui.Span{line, diff_line_style(line)})
	}
	return spans[:]
}

@(private = "file")
diff_line_style :: proc(line: string) -> tui.Style {
	switch {
	case strings.has_prefix(line, "+++"), strings.has_prefix(line, "---"): return STYLE_DIFF_HDR
	case strings.has_prefix(line, "diff "), strings.has_prefix(line, "index "), strings.has_prefix(line, "new file"),
	     strings.has_prefix(line, "deleted file"), strings.has_prefix(line, "similarity "),
	     strings.has_prefix(line, "rename "), strings.has_prefix(line, "old mode"), strings.has_prefix(line, "new mode"):
		return STYLE_DIFF_META
	case strings.has_prefix(line, "@@"): return STYLE_DIFF_HUNK
	case strings.has_prefix(line, "commit "): return STYLE_COMMIT
	case strings.has_prefix(line, "Author:"), strings.has_prefix(line, "Date:"): return STYLE_DIFF_META
	case strings.has_prefix(line, "+"): return STYLE_DIFF_ADD
	case strings.has_prefix(line, "-"): return STYLE_DIFF_REM
	}
	return tui.STYLE_DEFAULT
}
