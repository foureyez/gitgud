package app

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

import "../git"

CONFIG_NAME :: "config"

// The config file created on first run is this header, compiled into the binary
// (#load): it only ever holds settings the user actually changed, so an upgrade
// never has to rewrite it. Every option is documented in the palette and the README.
@(private = "file")
DEFAULT_CONFIG_HEAD :: #load("default_config.conf", string)

// new_config_text is the header with Unix line endings: a Windows checkout may
// have turned them into CRLF.
@(private = "package")
default_config_text :: proc() -> string {
	out, _ := strings.replace_all(DEFAULT_CONFIG_HEAD, "\r\n", "\n", context.temp_allocator)
	return out
}

Config :: struct {
	log_level:     log.Level,
	log_enabled:   bool,
	log_max_size:  i64,
	status_tree:   bool,              // Status pane as a folder tree (false: flat list)
	left_width:    int,               // percent of the screen taken by the left column
	theme:         int,               // index into THEMES
	pull_strategy: git.Pull_Strategy,
	auto_refresh:  bool,              // reload on terminal focus and when git's files change
	keys:          [Action]string,    // key.<action> overrides, "" = not set ("none" unbinds) (owned)
	warnings:      [dynamic]string,   // problems found while reading (owned); logged once the logger exists
}


// config_init loads the user's config file (creating the directory and a header
// file on first run) and returns it on the heap: the App_State owns the single
// object from then on and frees it in app_destroy.
config_init :: proc() -> ^Config {
	dir := config_dir(context.temp_allocator)
	if dir != "" { _ = os.make_directory_all(dir) } 
	cfg := new(Config)
	cfg^ = config_load(dir)
	return cfg
}

config_destroy :: proc(cfg: ^Config) {
	for k in cfg.keys { delete(k) }
	for w in cfg.warnings { delete(w) }
	delete(cfg.warnings)
	cfg^ = {}
}

// config_default is a Config with every built-in default; config_load layers the
// file on top and app_init starts from it before any file is applied.
config_default :: proc() -> Config {
	return {
		log_level    = .Info,
		log_enabled  = true,
		log_max_size = 1 << 20, // 1MB
		status_tree  = true,
		left_width   = 38,
		auto_refresh = true,
	}
}

config_load :: proc(dir: string) -> Config {
	cfg := config_default()

	if dir == "" { return cfg }
	path, _ := filepath.join({dir, CONFIG_NAME}, context.temp_allocator)

	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		_ = os.write_entire_file_from_string(path, default_config_text())
		return cfg
	}
	return config_parse(string(data), cfg)
}

config_parse :: proc(text: string, base: Config) -> Config {
	cfg := base 
	warn :: proc(cfg: ^Config, format: string, args: ..any) { append(&cfg.warnings, fmt.aprintf(format, ..args)) }

	for raw in strings.split_lines(text, context.temp_allocator) {
		line := strings.trim_space(raw)
		if line == "" || line[0] == '#' { continue }
		key, _, value := strings.partition(line, "=")
		key = strings.trim_space(key)
		value = strings.trim_space(value)

		switch key {
		case "log_level":
			if lvl, ok := parse_log_level(value); ok {
				cfg.log_level, cfg.log_enabled = lvl, true
			} else {
				warn(&cfg, "log_level = %s: expected debug, info, warn or error", value)
			}
		case "log_max_size":
			if size, ok := strconv.parse_int(value, 10); ok && size > 0 {
				cfg.log_max_size = i64(size)
			} else {
				warn(&cfg, "log_max_size = %s: expected a number of bytes greater than 0", value)
			}
		case "status_view":
			switch {
			case strings.equal_fold(value, "tree"): cfg.status_tree = true
			case strings.equal_fold(value, "flat"): cfg.status_tree = false
			case: warn(&cfg, "status_view = %s: expected tree or flat", value)
			}
		case "left_width":
			if n, ok := strconv.parse_int(value, 10); ok && n >= 15 && n <= 85 {
				cfg.left_width = n
			} else {
				warn(&cfg, "left_width = %s: expected a number from 15 to 85", value)
			}
		case "theme":
			if i, ok := theme_find(value); ok {
				cfg.theme = i
			} else {
				warn(&cfg, "theme = %s: unknown theme (available: %s)", value, theme_names())
			}
		case "auto_refresh":
			if b, ok := parse_bool(value); ok {
				cfg.auto_refresh = b
			} else {
				warn(&cfg, "auto_refresh = %s: expected true or false", value)
			}
		case "pull_strategy":
			if strategy, ok := parse_pull_strategy(value); ok {
				cfg.pull_strategy = strategy
			} else {
				warn(&cfg, "pull_strategy = %s: expected ff-only, merge or rebase", value)
			}
		case:
			prefix, _, name := strings.partition(key, ".")
			switch prefix {
			case "key":
				if a, ok := action_by_name(name); ok {
					delete(cfg.keys[a])
					cfg.keys[a] = strings.clone(value)
				} else {
					warn(&cfg, "%s: unknown action", key)
				}
			case:
				warn(&cfg, "%s: unknown setting", key)
			}
		}
	}
	return cfg
}

parse_pull_strategy :: proc(s: string) -> (git.Pull_Strategy, bool) {
	switch {
	case strings.equal_fold(s, "ff-only"), strings.equal_fold(s, "ff_only"): return .FF_Only, true
	case strings.equal_fold(s, "merge"): return .Merge, true
	case strings.equal_fold(s, "rebase"): return .Rebase, true
	}
	return {}, false
}

parse_bool :: proc(s: string) -> (bool, bool) {
	switch strings.to_lower(s, context.temp_allocator) {
	case "true", "on", "yes", "1": return true, true
	case "false", "off", "no", "0": return false, true
	}
	return false, false
}

parse_log_level :: proc(s: string) -> (log.Level, bool) {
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
