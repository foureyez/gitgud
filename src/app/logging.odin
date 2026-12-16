package app

import "core:log"
import "core:os"
import "core:path/filepath"

LOG_NAME :: "gitgud.log"

file_logger: log.Logger
log_active:  bool

// logging_init creates the config directory and default config when missing,
// opens gitgud.log for appending and installs the file logger as
// context.logger. Logging is silently off when any step fails or the config
// disables it — library log calls are then no-ops.
logging_init :: proc() {
	dir := config_dir(context.temp_allocator)
	if dir == "" || os.make_directory_all(dir) != nil { return }

	cfg := config_load()
	if !cfg.log_enabled { return }

	path, _ := filepath.join({dir, LOG_NAME}, context.temp_allocator)
	f, err := os.open(path, {.Write, .Create, .Append})
	if err != nil { return }

	file_logger = log.create_file_logger(f, cfg.log_level)
	context.logger = file_logger
	log_active = true
}

logging_shutdown :: proc() {
	if !log_active { return }
	log_active = false
	context.logger = {}
	log.destroy_file_logger(file_logger)
}
