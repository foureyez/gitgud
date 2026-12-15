# gitgud — agent notes

Odin git TUI. See PLAN.md (roadmap) and ARCHITECTURE.md (design).

## Verify changes

```bash
odin test src/tui -vet                                   # unit tests
for t in linux_amd64 darwin_arm64 windows_amd64; do      # every platform must compile
  odin check src -vet -target:$t
done
bash build.sh && ./build/gitgud                          # manual run (q / Ctrl+C quits)
bash build.sh release                                    # optimised build

```

## Conventions

- OS-specific code goes only in `src/tui/terminal_posix.odin` / `terminal_windows.odin`
  (selected by `#+build`); they implement `_enable_raw_mode`, `_disable_raw_mode`,
  `_terminal_size`, `_read_input`. Never import `core:sys/linux` elsewhere.
- Write text through `buffer_set` / `buffer_set_string` (display-width aware); don't
  advance x by rune count.
- Widget scratch memory uses `context.temp_allocator`; the main loop frees it per frame.
- `main.odin` imports the library relatively (`import "tui"`).
- Autoformat is disabled (`ols.json`: `enable_format: false`); keep the existing style.
- Build output goes to `build/` (gitignored) — don't commit binaries.
