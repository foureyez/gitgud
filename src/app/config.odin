package app

import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

CONFIG_NAME :: "config"

DEFAULT_CONFIG :: `# gitgud configuration — key = value, '#' comments.

# Verbosity of the log written to gitgud.log in this directory.
# One of: off, debug, info, warn, error
log_level = info

# When gitgud.log exceeds this many bytes it is rotated to gitgud.log.1
# (older backups shift to .2, .3; .3 is dropped).
log_max_size = 1048576
`

Config :: struct {
	log_level:    log.Level,
	log_enabled:  bool,
	log_max_size: i64,
}

// config_load reads <config_dir>/config. When the file is missing the default
// is written and its values returned; unreadable or unknown values fall back
// to defaults.
config_load :: proc() -> Config {
	cfg := Config {
		log_level    = .Info,
		log_enabled  = true,
		log_max_size = 1 << 20,
	}

	dir := config_dir(context.temp_allocator)
	if dir == "" { return cfg }
	path, _ := filepath.join({dir, CONFIG_NAME}, context.temp_allocator)

	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		_ = os.write_entire_file_from_string(path, DEFAULT_CONFIG)
		return cfg
	}

	for raw in strings.split_lines(string(data), context.temp_allocator) {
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
			}
		} else if key == "log_max_size" {
			if size, ok := strconv.parse_int(value, 10); ok && size > 0 {
				cfg.log_max_size = i64(size)
			}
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
