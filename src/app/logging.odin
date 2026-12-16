package app

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"

LOG_NAME    :: "gitgud.log"
LOG_BACKUPS :: 3

// logging_init opens gitgud.log for appending (the config directory and file
// come from config_init). Returns the file logger and whether it
// owns a file to close; logging is silently off when any step fails or the
// config disables it — install the result as context.logger in run() so the
// assignment persists for the app's scope (context is scoped, not global).
logging_init :: proc(cfg: Config) -> (log.Logger, bool) {
	dir := config_dir(context.temp_allocator)
	if dir == "" || !cfg.log_enabled { return {}, false }

	path, _ := filepath.join({dir, LOG_NAME}, context.temp_allocator)
	log_rotate(path, cfg.log_max_size)
	f, err := os.open(path, {.Write, .Create, .Append}, os.Permissions_Default_File)
	if err != nil { return {}, false }

	return log.create_file_logger(f, cfg.log_level), true
}

// log_rotate renames path to path.1 when it reaches max_size bytes, shifting
// older backups to .2 … .LOG_BACKUPS and dropping the oldest.
log_rotate :: proc(path: string, max_size: i64) {
	info, err := os.stat(path, context.temp_allocator)
	if err != nil { return }
	defer os.file_info_delete(info, context.temp_allocator)
	if info.size < max_size { return }

	for i := LOG_BACKUPS - 1; i >= 1; i -= 1 {
		_ = os.rename(
			fmt.tprintf("%s.%d", path, i),
			fmt.tprintf("%s.%d", path, i + 1),
		)
	}
	_ = os.rename(path, fmt.tprintf("%s.1", path))
}

logging_shutdown :: proc(logger: log.Logger) {
	log.destroy_file_logger(logger)
}
