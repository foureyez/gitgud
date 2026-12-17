package app

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

// The command palette changes settings while the app runs and saves them.
// These procs edit the existing config file in place, so the user's comments,
// ordering and untouched settings survive; only the lines of the changed
// settings are rewritten.

// Config_Edit sets (or, with `remove`, deletes) one setting of the config file.
Config_Edit :: struct {
	name:   string, // "theme", "key.commit", ...
	value:  string,
	remove: bool, // delete the line: the setting goes back to its default
}

// config_line_key is the setting name of a `name = value` line, or "" for a
// blank line, a comment or text without '='.
@(private = "file")
config_line_key :: proc(line: string) -> string {
	l := strings.trim_space(line)
	if l == "" || l[0] == '#' { return "" }
	name, sep, _ := strings.partition(l, "=")
	if sep == "" { return "" }
	return strings.trim_space(name)
}

// config_is_commented_setting recognises the generated `# name = default` lines.
@(private = "file")
config_is_commented_setting :: proc(line: string, name: string) -> bool {
	l := strings.trim_space(line)
	if l == "" || l[0] != '#' { return false }
	key, sep, _ := strings.partition(strings.trim_space(l[1:]), "=")
	return sep != "" && strings.trim_space(key) == name
}

// config_text_edit applies edits to the text of a config file and returns the
// new text (always ending in a newline). A setting that already has a line is
// rewritten in place (extra duplicate lines are dropped, since the last one
// would win); a new one is added right after a matching `# name = ...` comment
// when there is one (files written by older versions carry them), otherwise at the end.
config_text_edit :: proc(text: string, edits: []Config_Edit, allocator := context.allocator) -> string {
	lines := make([dynamic]string, context.temp_allocator)
	for l in strings.split(text, "\n", context.temp_allocator) { append(&lines, l) }
	if len(lines) > 0 && lines[len(lines) - 1] == "" { pop(&lines) } // the final newline is not a line

	for edit in edits {
		out := make([dynamic]string, context.temp_allocator)
		new_line := fmt.tprintf("%s = %s", edit.name, edit.value)
		placed := edit.remove // nothing to place when removing
		after_default := -1
		for line in lines {
			if config_line_key(line) == edit.name {
				if !placed {
					append(&out, new_line)
					placed = true
				}
				continue
			}
			append(&out, line)
			if !placed && after_default < 0 && config_is_commented_setting(line, edit.name) { after_default = len(out) }
		}
		if !placed {
			if after_default >= 0 { inject_at(&out, after_default, new_line) } else { append(&out, new_line) }
		}
		lines = out
	}
	return strings.concatenate({strings.join(lines[:], "\n", context.temp_allocator), "\n"}, allocator)
}

// config_edit_file applies edits to the config file at `path`: it is created
// from the header when missing, and written through a temporary file
// so a crash cannot leave it half written. Returns "" or an error message.
config_edit_file :: proc(path: string, edits: []Config_Edit) -> (err: string) {
	text := default_config_text()
	if data, rerr := os.read_entire_file(path, context.temp_allocator); rerr == nil { text = string(data) }
	updated := config_text_edit(text, edits, context.temp_allocator)

	tmp := strings.concatenate({path, ".tmp"}, context.temp_allocator)
	if werr := os.write_entire_file_from_string(tmp, updated); werr != nil {
		return fmt.tprintf("cannot write %s: %v", tmp, werr)
	}
	if rerr := os.rename(tmp, path); rerr != nil {
		_ = os.remove(tmp)
		return fmt.tprintf("cannot replace %s: %v", path, rerr)
	}
	return ""
}

// config_save is config_edit_file for the user's config file, or for `override_path`
// when given (tests use a temporary file).
config_save :: proc(edits: []Config_Edit, override_path := "") -> (err: string) {
	if override_path != "" { return config_edit_file(override_path, edits) }
	dir := config_dir(context.temp_allocator)
	if dir == "" { return "no config directory (HOME / APPDATA is not set)" }
	_ = os.make_directory_all(dir)
	path, _ := filepath.join({dir, CONFIG_NAME}, context.temp_allocator)
	return config_edit_file(path, edits)
}
