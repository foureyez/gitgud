# gitgud — agent notes

Odin git TUI. See PLAN.md (roadmap) and ARCHITECTURE.md (design).

## Verify changes

```bash
odin test src/tui -vet                                   # unit tests
for t in linux_amd64 darwin_arm64 windows_amd64; do      # every platform must compile
  odin check src -vet -target:$t
  odin check src -vet -target:$t -define:PROFILE=true -define:PROFILE_AUTO=true
  odin check src/bench -vet -target:$t
done
bash build.sh && ./build/gitgud                          # manual run (q / Ctrl+C quits)
bash build.sh release                                    # optimised build
bash build.sh bench                                      # perf regression check (compare with ARCHITECTURE.md baseline)
```

## Profiling

- `bash build.sh bench [-define:PROFILE=true]` — headless frame benchmark (+ `build/bench.spall`).
- `bash build.sh profile` — app writes `build/gitgud.spall` on quit.
- `python3 tools/spall_summary.py <trace>` — per-scope calls / total / self time.
- Add `prof.scope(#procedure)` at the top of new render/hot-path procs; it compiles out
  unless `-define:PROFILE=true`. Avoid `PROFILE_AUTO` on long runs (GBs of trace).

## CI

- `.github/workflows/ci.yml` — PRs / main: Linux only (tests, cross `odin check`, build,
  benchmark into the job summary).
- `.github/workflows/release.yml` — `v*.*.*` tag: native Linux/macOS/Windows test + release
  build → draft release; manual `workflow_dispatch` with the tag publishes it.
- Odin version is pinned in `.github/actions/setup-odin/action.yml` (`version` input);
  bump it there and verify locally with that release before pushing.
- Lint workflows: `actionlint` (`go install github.com/rhysd/actionlint/cmd/actionlint@v1.7.12`).

## Conventions

- Layers: `main.odin` → `app` → `tui` → `prof`; packages import each other relatively
  (`import "../tui"`). `src/main.odin` only calls `app.run()`.
- Widgets live in `src/tui/*_widget.odin`.
- OS-specific code goes only in `src/tui/terminal_posix.odin` / `terminal_windows.odin`
  (selected by `#+build`); they implement `_enable_raw_mode`, `_disable_raw_mode`,
  `_terminal_size`, `_read_input`. Never import `core:sys/linux` elsewhere.
- Write text through `buffer_set` / `buffer_set_string` (display-width aware); don't
  advance x by rune count.
- Widget scratch memory uses `context.temp_allocator`; the main loop frees it per frame.
- Don't return state holding slices of stack compound literals (`-vet` warns); use
  package-level data (see `TAB_TITLES`).
- Autoformat is disabled (`ols.json`: `enable_format: false`); keep the existing style.
- Build output goes to `build/` (gitignored) — don't commit binaries.
