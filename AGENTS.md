# gitgud — agent notes

Odin git TUI. See PLAN.md (roadmap) and ARCHITECTURE.md (design).

## Verify changes

```bash
odin test src/tui -vet                                   # unit tests (also src/git, src/app)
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

## Memory checking

- `bash build.sh` (debug, `-debug`) wraps `context.allocator` in a `mem.Tracking_Allocator`
  (`src/main.odin`). On exit, after the terminal is restored, leaks and bad frees are
  printed to stderr with source locations and the process exits 1. Release builds have
  no tracking. Worker threads use the same allocator (the tracker is mutex-guarded).
- Check a session: `./build/gitgud 2>leaks.txt`, use the app, quit, read `leaks.txt`.
- `runtime.heap_allocator()` allocations (event queue, task structs) bypass the tracker.
- Panics and `os.exit` skip the report.

## Logging & config

- Files live in the config dir: `~/.config/gitgud/` on Linux/macOS
  (`$XDG_CONFIG_HOME/gitgud`), `%APPDATA%\gitgud` on Windows. `logging_init`
  creates it (and a default `config`) on first run.
- `config` is `key = value` lines; `log_level = off|debug|info|warn|error`
  (default `info`) gates what lands in `gitgud.log` (appended across runs).
- `log_max_size` (bytes, default 1 MiB) rotates `gitgud.log` → `gitgud.log.1`
  at startup, shifting older backups to `.2`/`.3` (oldest dropped).
- Library code logs with `core:log` (`log.debugf` etc.); when no logger is
  installed — tests, bench — those calls are no-ops. Never log to
  stdout/stderr inside the TUI: it corrupts the screen.
- **Gotcha:** `context` is scoped per-proc — `context.logger = x` inside a
  helper does NOT survive its return. `logging_init` therefore *returns* the
  logger and `run()` assigns it in its own scope. Same rule for
  `context.allocator`/`context.temp_allocator`.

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
  `_terminal_size`, `_read_input(buf, timeout_ms)`, `_wake_init/_wake_destroy/_wake`,
  `_suspend`. Never import `core:sys/linux` elsewhere, except `app/watch_linux.odin` / `watch_kqueue.odin` (the
  file watcher behind `Fs_Watch`; `watch_other.odin` is the stub, and the main loop must keep working without one).
- Write text through `buffer_set` / `buffer_set_string` (display-width aware); don't
  advance x by rune count.
- Widget scratch memory uses `context.temp_allocator`; the main loop frees it per frame.
- Don't return state holding slices of stack compound literals (`-vet` warns); use
  package-level data (see `TAB_TITLES`).
- Autoformat is disabled (`ols.json`: `enable_format: false`); keep the existing style.
- Indent with tabs (Odin, Python, shell); YAML, JSON and Markdown keep spaces (tabs are
  invalid in YAML and change Markdown rendering).
- Build output goes to `build/` (gitignored) — don't commit binaries.
- Start every background job with `run_job` (not `spawn`) so the status bar can show it.
- Background work: never touch `App_State` from a worker. Use `app.git_spawn` /
  `tui.run_task(kind, data, work)`; the result arrives as `tui.Custom_Event` in
  `handle_custom` (add a `Task_Kind`). Workers must not rely on the UI thread's
  `context.temp_allocator`.
- Keys are data and user-configurable: add an `Action`, a `KEY_INFO` entry (config name,
  description, default keys) and, if it should show in the status bar, a `HINT_GROUPS` entry in
  `app/keys.odin`; the dispatch table, hints and `?` popup are built from them. Never match
  `Key_Event`s ad hoc outside the text dialogs. The dialog tables (`CONFIRM_BINDINGS` ...) are
  fixed and use struct literals (`{key = .Char, char = 'x'}`), since tables cannot call procs
  at package scope.
- Stateful widgets take app-owned state (`List_State`, `Tabs_State`); paragraphs take
  `paragraph_index` output — index once at load, never per frame.
- Status rows can be tree folders (`view_folder`): folder rows have no source entry (`view_src` = -1),
  their key is `dir|<path>`; handle them wherever the selected row is read.
- List rows may be headers/rules (`List_Item.kind`); never index source data with `list_state.selected`
  directly, use `view_selected_src` / `view_key` (rows and source entries are not 1:1).
- UI panes: a pane is a `Panel` backed by a `View_Id` list (`pane_view_id`) plus a rect in `Frame`; add keys as `Binding`s and use
  `Modal` (confirm / message) for prompts and long errors instead of the one-line status bar.
- Git: all git access goes through `src/git` (CLI runner + pure parsers); never call
  `git` from the UI thread. Add new reads as a `Job` kind in `app/tasks.odin` and handle
  the `Result` in `state.odin`. Parser tests use canned porcelain text; keep a real-repo
  test for anything touching `run`. Porcelain paths are repo-root relative, so jobs run
  with `dir = state.repo_dir`.
- Library procs must not call `free_all(context.temp_allocator)`: callers keep their own temp
  allocations alive across calls (this once freed a branch name mid-push). Only the frame loop
  and worker entry points reset it.
- Never run interactive child processes: git must not prompt (see `git.init`: no terminal prompt,
  ssh `BatchMode`). Commit hooks that read the terminal will hang the commit.
- Shortcuts are global by default: a handler acts on the view it belongs to and must not check which pane
  has focus. If an action truly depends on focus, say so in `action_available` (the hint bar uses it too)
  rather than guarding inside the handler.
- User-facing docs are an mdBook in `docs/` (Installation, Getting Started, Configuration, ...; `docs/SUMMARY.md` is the
  table of contents, `book.toml` the settings; `mdbook serve --open` previews it) and a deliberately short README.md.
  `test_docs_config_examples` parses every ```ini example in them and checks that every action, setting and theme is
  documented, so update `docs/configuration.md` when you add one. Pages are published to GitHub Pages by
  `.github/workflows/docs.yml`.
- Colours: never hard-code `.Cyan` / RGB values in app code. Use the roles in `S` (`app/theme.odin`); a new
  role means a new field in `Theme` and `Styles` plus an entry in every theme. Widgets in `src/tui` take their
  colours as parameters or use nil (the base style fills them in).
- Adding a theme: append to `THEMES` in `app/theme.odin` with the *published* hex values (check the official
  palette; do not rely on memory) and run `odin test src/app`; the palette test catches typos and unreadable colours.
- Background work: use `tui.run_task` / `run_job`, never your own detached thread (`self_cleanup`). Workers must be
  joinable so `shutdown_tasks` can wait for them before the allocator is destroyed; anything that changes the
  repository must be a `is_mutation` job so it is serialized.
- Every git call goes through `git.run`, which passes `--literal-pathspecs`. Pass file names as plain arguments (after
  `--`), and pass both paths of a rename when unstaging it.
- Settings that can change at runtime live in three places that must agree: the config parser (`config_parse`),
  the palette page (`palette.odin`) and `settings_apply_*`, plus the table in `docs/configuration.md`. A theme change must go through
  `settings_apply_theme` (it only sets `theme_dirty`); never call `theme_apply` or write `S` from an event handler or
  a test, because `settings_flush` is the one place that rebuilds rows and diffs with the new styles.
- Anything the palette saves goes through `config_save`, never by writing the config file directly, so comments and
  the user's other lines survive. Tests must set `state.config_path` to a temporary file.
- Documentation pictures are generated (`tools/screenshots.py` into `docs/screenshots/`); regenerate them after a visible
  UI change. A test checks that every picture the README and docs link exists.
- Anything that changes the repository is an `is_mutation` job. Read-only helpers (`Last_Message`, `Copy`, loads) are not.
  A new destructive operation gets a *strict* confirmation (`modal_confirm(..., strict = true)`) that says exactly what
  will happen, and identifies its target by something stable (a hash), not a list position.
- A test that triggers a real job (pressing a key that spawns, or a result handler that calls `reload_all` on loaded
  views) must `shutdown_tasks` or use a state with no loaded lists, or it leaks and races with other tests.
- Text that comes from git (names, subjects, paths) goes through `printable` before it is drawn.
- New actions: KEY_INFO entry, enum value, `apply_action` / `action_available` cases, a palette command, a hint
  group if it should be advertised, and `docs/configuration.md` (the test fails until the action is in the key table).
