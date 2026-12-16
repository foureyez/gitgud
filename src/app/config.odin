package app

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

import "../git"

CONFIG_NAME :: "config"

DEFAULT_CONFIG_HEAD :: `# gitgud configuration — key = value, '#' comments.

# Verbosity of the log written to gitgud.log in this directory.
# One of: off, debug, info, warn, error
log_level = info

# When gitgud.log exceeds this many bytes it is rotated to gitgud.log.1
# (older backups shift to .2, .3; .3 is dropped).
log_max_size = 1048576

# How the Status tab lists changed files.
# tree: grouped by folder; Space on a folder stages/unstages everything in it,
#       Left/Right fold/unfold it.
# flat: one row per file with its full path.
status_view = tree

# Layout. left_width: width of the left column (the four lists) in percent of the
# screen. Status, Branches and Commits keep a fixed share of its height; Stash is a
# single line until it is focused.
left_width = 38

# How the pull key integrates remote changes.
# ff-only: fast-forward or fail (never creates merges)   merge   rebase
pull_strategy = ff-only

# Reload the lists by themselves when the terminal window regains focus (after you
# edited files elsewhere) and when git's own files change (commits, checkouts, fetches
# done in another terminal). true or false. Pressing r always reloads.
auto_refresh = true
`

DEFAULT_CONFIG_KEYS_HEAD :: `
# Keyboard shortcuts: key.<action> = key, key, ...
# A key is a character (j, G, ?) or a name: space enter esc tab backtab backspace
# delete insert up down left right pgup pgdn home end f1..f12 comma plus.
# Prefix modifiers with +: ctrl+z, alt+x, shift+up. Use "none" to unbind.
# Uncomment a line to change it (shown here with its default). Keys you set win
# over another action's default; the text dialogs keep fixed keys.
`

// Color_Mode is the `colors` setting: detect the terminal's colour depth, or force one.
Color_Mode :: enum {
	Auto,
	True_Color,
	Ansi256,
	Ansi16,
}

Config :: struct {
	log_level:     log.Level,
	log_enabled:   bool,
	log_max_size:  i64,
	status_tree:   bool, // Status pane as a folder tree (false: flat list)
	left_width:    int, // percent of the screen taken by the left column
	theme:         int, // index into THEMES
	colors:        Color_Mode,
	pull_strategy: git.Pull_Strategy,
	auto_refresh:  bool, // reload on terminal focus and when git's files change
	keys:          [Action]string, // key.<action> overrides (owned)
	key_set:       [Action]bool,
	warnings:      [dynamic]string, // problems found while reading (owned); logged once the logger exists
}

config_destroy :: proc(cfg: ^Config) {
	for k in cfg.keys { delete(k) }
	for w in cfg.warnings { delete(w) }
	delete(cfg.warnings)
	cfg^ = {}
}

// default_config_text is the file written on first run; the key section is
// generated from KEY_INFO so it can never drift from the real defaults.
default_config_text :: proc() -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, DEFAULT_CONFIG_HEAD)
	strings.write_string(&sb, "\n# Colour theme (run `gitgud --themes` to preview them). One of:\n#")
	col := 1
	for t, i in THEMES {
		name_len := len(t.name) + 2
		if col + name_len > 88 {
			strings.write_string(&sb, "\n#")
			col = 1
		}
		fmt.sbprintf(&sb, " %s%s", t.name, "," if i < len(THEMES) - 1 else "")
		col += name_len
	}
	strings.write_string(
		&sb,
		"\n# \"default\" uses your terminal's own colours; the others paint their own background.\n" +
		"theme = default\n\n" +
		"# Colour depth: auto detects it (COLORTERM / TERM); set truecolor, 256 or 16 when it guesses wrong,\n" +
		"# e.g. inside tmux or over ssh. Themes need truecolor or 256 colours to look right.\n" +
		"colors = auto\n",
	)
	strings.write_string(&sb, DEFAULT_CONFIG_KEYS_HEAD)
	for info in KEY_INFO {
		if info.name == "" { continue }
		fmt.sbprintf(&sb, "# key.%s = %s\n", info.name, info.keys)
	}
	return strings.to_string(sb)
}

// config_init creates the config directory (when missing) and loads the
// config, writing the default file on first run.
config_init :: proc() -> Config {
	dir := config_dir(context.temp_allocator)
	if dir != "" { _ = os.make_directory_all(dir) } // an existing directory is fine
	return config_load()
}

// config_load reads <config_dir>/config. When the file is missing the default
// is written and its values returned; unreadable or unknown values fall back
// to defaults.
config_load :: proc() -> Config {
	cfg := Config {
		log_level    = .Info,
		log_enabled  = true,
		log_max_size = 1 << 20,
		status_tree  = true,
		left_width   = 38,
		auto_refresh = true,
	}

	dir := config_dir(context.temp_allocator)
	if dir == "" { return cfg }
	path, _ := filepath.join({dir, CONFIG_NAME}, context.temp_allocator)

	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		_ = os.write_entire_file_from_string(path, default_config_text())
		return cfg
	}
	return config_parse(string(data), cfg)
}

// config_parse applies `key = value` lines of `text` on top of `cfg`.
// Problems are collected in cfg.warnings instead of aborting.
config_parse :: proc(text: string, base: Config) -> Config {
	cfg := base
	for raw in strings.split_lines(text, context.temp_allocator) {
		line := strings.trim_space(raw)
		if line == "" || line[0] == '#' { continue }
		key, _, value := strings.partition(line, "=")
		key = strings.trim_space(key)
		value = strings.trim_space(value)
		if key == "log_level" {
			if lvl, ok := log_level_parse(value); ok {
				cfg.log_level = lvl
				cfg.log_enabled = true
			} else if strings.equal_fold(value, "off") {
				cfg.log_enabled = false
			} else {
				append(&cfg.warnings, fmt.aprintf("log_level = %s: expected off, debug, info, warn or error", value))
			}
		} else if key == "status_view" {
			switch {
			case strings.equal_fold(value, "tree"): cfg.status_tree = true
			case strings.equal_fold(value, "flat"): cfg.status_tree = false
			case: append(&cfg.warnings, fmt.aprintf("status_view = %s: expected tree or flat", value))
			}
		} else if key == "left_width" {
			n, ok := strconv.parse_int(value, 10)
			if !ok || n < 15 || n > 85 {
				append(&cfg.warnings, fmt.aprintf("left_width = %s: expected a number from 15 to 85", value))
			} else {
				cfg.left_width = n
			}
		} else if key == "theme" {
			if i, ok := theme_find(value); ok {
				cfg.theme = i
			} else {
				append(&cfg.warnings, fmt.aprintf("theme = %s: unknown theme (available: %s)", value, theme_names()))
			}
		} else if key == "colors" {
			switch {
			case strings.equal_fold(value, "auto"): cfg.colors = .Auto
			case strings.equal_fold(value, "truecolor"), strings.equal_fold(value, "24bit"): cfg.colors = .True_Color
			case value == "256": cfg.colors = .Ansi256
			case value == "16": cfg.colors = .Ansi16
			case: append(&cfg.warnings, fmt.aprintf("colors = %s: expected auto, truecolor, 256 or 16", value))
			}
		} else if key == "auto_refresh" {
			switch strings.to_lower(value, context.temp_allocator) {
			case "true", "on", "yes", "1": cfg.auto_refresh = true
			case "false", "off", "no", "0": cfg.auto_refresh = false
			case: append(&cfg.warnings, fmt.aprintf("auto_refresh = %s: expected true or false", value))
			}
		} else if key == "pull_strategy" {
			if s, ok := git.pull_strategy_parse(value); ok {
				cfg.pull_strategy = s
			} else {
				append(&cfg.warnings, fmt.aprintf("pull_strategy = %s: expected ff-only, merge or rebase", value))
			}
		} else if strings.has_prefix(key, "key.") {
			if a, ok := action_by_name(key[len("key."):]); ok {
				delete(cfg.keys[a])
				cfg.keys[a], cfg.key_set[a] = strings.clone(value), true
			} else {
				append(&cfg.warnings, fmt.aprintf("%s: unknown action", key))
			}
		} else if key == "log_max_size" {
			if size, ok := strconv.parse_int(value, 10); ok && size > 0 {
				cfg.log_max_size = i64(size)
			} else {
				append(&cfg.warnings, fmt.aprintf("log_max_size = %s: expected a number of bytes greater than 0", value))
			}
		} else {
			append(&cfg.warnings, fmt.aprintf("%s: unknown setting", key))
		}
	}
	return cfg
}

log_level_parse :: proc(s: string) -> (log.Level, bool) {
	switch {
	case strings.equal_fold(s, "debug"):
		return .Debug, true
	case strings.equal_fold(s, "info"):
		return .Info, true
	case strings.equal_fold(s, "warn"), strings.equal_fold(s, "warning"):
		return .Warning, true
	case strings.equal_fold(s, "error"):
		return .Error, true
	case strings.equal_fold(s, "fatal"):
		return .Fatal, true
	}
	return {}, false
}
