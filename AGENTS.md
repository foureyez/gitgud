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

## CI

- `.github/workflows/ci.yml` — PRs / main: Linux only (tests, cross `odin check`, build).
- `.github/workflows/release.yml` — `v*.*.*` tag: native Linux/macOS/Windows test + release
  build → draft release; manual `workflow_dispatch` with the tag publishes it.
- Odin version is pinned in `.github/actions/setup-odin/action.yml` (`version` input);
  bump it there and verify locally with that release before pushing.
- Lint workflows: `actionlint` (`go install github.com/rhysd/actionlint/cmd/actionlint@v1.7.12`).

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
