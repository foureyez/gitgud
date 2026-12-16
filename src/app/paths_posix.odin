#+build linux, darwin, freebsd, openbsd, netbsd

package app

import "core:os"
import "core:path/filepath"

// config_dir returns $XDG_CONFIG_HOME/gitgud, or ~/.config/gitgud when
// XDG_CONFIG_HOME is unset. Returns "" when no home is known.
config_dir :: proc(allocator := context.allocator) -> string {
	base := os.get_env("XDG_CONFIG_HOME", context.temp_allocator)
	if base == "" {
		home := os.get_env("HOME", context.temp_allocator)
		if home == "" { return "" }
		base, _ = filepath.join({home, ".config"}, context.temp_allocator)
	}
	dir, _ := filepath.join({base, "gitgud"}, allocator)
	return dir
}
