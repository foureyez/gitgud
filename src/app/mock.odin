package app

import "../tui"

// Phase 1 mock data; replaced by real git data in Phase 2.

FILE_ITEMS := []tui.List_Item {
	{"── Unstaged Changes ──────────────", STYLE_SECTION},
	{" src/main.odin                 M", STYLE_CHANGED},
	{" src/tui/buffer.odin           M", STYLE_CHANGED},
	{" src/tui/terminal.odin         M", STYLE_CHANGED},
	{"── Staged Changes ────────────────", STYLE_SECTION},
	{" README.md                     M", STYLE_STAGED},
	{" build.sh                      A", STYLE_STAGED},
}

DIFF_SPANS := []tui.Span {
	{"── src/main.odin ──────────────\n", STYLE_DIFF_HDR},
	{"@@ -1,5 +1,12 @@\n", STYLE_DIFF_META},
	{" package main\n", tui.STYLE_DEFAULT},
	{" \n", tui.STYLE_DEFAULT},
	{"+import \"core:fmt\"\n", STYLE_DIFF_ADD},
	{"+import \"core:os\"\n", STYLE_DIFF_ADD},
	{"+import \"app\"\n", STYLE_DIFF_ADD},
	{" \n", tui.STYLE_DEFAULT},
	{"-func main() {\n", STYLE_DIFF_REM},
	{"+main :: proc() {\n", STYLE_DIFF_ADD},
	{" \n", tui.STYLE_DEFAULT},
	{"+\tterm := tui.terminal_init()\n", STYLE_DIFF_ADD},
	{"+\tdefer tui.terminal_destroy(&term)\n", STYLE_DIFF_ADD},
	{" \n", tui.STYLE_DEFAULT},
	{" \tfor {\n", tui.STYLE_DEFAULT},
	{"-\t\t// TODO\n", STYLE_DIFF_REM},
	{"+\t\ttui.terminal_flush(&term)\n", STYLE_DIFF_ADD},
	{" \t}\n", tui.STYLE_DEFAULT},
	{" }\n", tui.STYLE_DEFAULT},
}
