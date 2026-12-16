#+build windows

package app

import "core:os"
import "core:path/filepath"

// config_dir returns %APPDATA%\gitgud. Returns "" when APPDATA is unset.
config_dir :: proc(allocator := context.allocator) -> string {
	base := os.get_env("APPDATA", context.temp_allocator)
	if base == "" { return "" }
	dir, _ := filepath.join({base, "gitgud"}, allocator)
	return dir
}
