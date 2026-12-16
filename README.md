# gitgud

A fast, keyboard-driven git TUI client written in [Odin](https://odin-lang.org/),
inspired by [gitui](https://github.com/gitui-org/gitui).

## Status

**Phases 1 and 2 complete** — TUI library (`src/tui/`) and a read-mostly git client (`src/git/`, `src/app/`).
Phase 2 adds real git data (status, log, files, stashes) loaded asynchronously via the `git` executable, so `git` must be on your `PATH`.

See [PLAN.md](PLAN.md) for the full roadmap and [ARCHITECTURE.md](ARCHITECTURE.md)
for the system design.

## Build

```bash
bash build.sh            # Linux / macOS, debug build
bash build.sh release    # optimised build (-o:speed)
bash build.sh profile    # optimised + Spall tracing (see Profiling)
./build/gitgud

build.bat [release]      # Windows (Windows 10 1809+ / Windows Terminal)
build\gitgud.exe

odin test src/tui    # unit tests (also: src/git, src/app)
```

Requires [Odin](https://odin-lang.org/) in `$PATH` (or point to it via `ODIN=/path/to/odin bash build.sh`).

## CI & releases

- **Pull requests / `main`** ([ci.yml](.github/workflows/ci.yml)): Linux runner runs the
  unit tests, compile-checks Linux/macOS/Windows targets, and builds.
- **Releases** ([release.yml](.github/workflows/release.yml)):
  1. `git tag v0.1.0 && git push origin v0.1.0` — tests and release builds run natively on
     Linux, macOS and Windows; a **draft** release is created with the archives and `SHA256SUMS`.
  2. Publish when ready: *Actions → Release → Run workflow* with the tag (or click
     *Publish* on the draft). Tags with a `-` suffix (`v0.2.0-rc.1`) become pre-releases.

The Odin version used by CI is pinned in [`.github/actions/setup-odin`](.github/actions/setup-odin/action.yml).

## Keybinds

| Key         | Action                      |
|-------------|-----------------------------|
| `1` – `3`   | Switch tab (Status, Branches, Stash) |
| `[` / `]`   | Branches tab: refs pane Branches ↔ Tags |
| `Enter`     | Branches tab: switch to a local branch, check out a tag (detached), or create a tracking branch from a remote one (asks first) |
| `Tab`       | Cycle focus (list → commits → detail on Branches; list ↔ detail elsewhere) |
| `Space`     | Stage / unstage the selected change (Status tab) |
| `j` / `↓`  | Move down / scroll diff     |
| `k` / `↑`  | Move up / scroll diff       |
| `PgUp` / `PgDn`, `g` / `G` | Page, top / bottom |
| `r`         | Reload the active tab (runs git in the background) |
| `?`         | Keybinding help popup       |
| `Ctrl+Z`    | Suspend to the shell        |
| `q` / `Ctrl+C` | Quit                     |

Mouse: click tabs/panels/files, wheel scrolls the panel under the cursor.

## Project Structure

```
gitgud/
├── PLAN.md            # Full implementation roadmap (Phases 1 – 3)
├── ARCHITECTURE.md    # System design, data-flow, dependency graph
├── build.sh / build.bat  # Build: debug | release | profile | bench
├── tools/spall_summary.py # Text summary of a Spall trace
└── src/
    ├── main.odin      # Entry point → app.run()
    ├── app/           # Application: state, key handling, render, main loop
    ├── bench/         # Headless frame benchmark
    ├── prof/          # Opt-in Spall profiler (no-op unless -define:PROFILE=true)
    └── tui/           # Self-contained TUI library  (package tui)
        ├── style.odin     Color + Style types, ANSI SGR helpers
        ├── rect.odin      Rect geometry primitive
        ├── buffer.odin    Offscreen cell grid, display-width aware writes
        ├── layout.odin    Constraint-based layout engine
        ├── terminal.odin  Init/restore, resize, batched ANSI renderer
        ├── terminal_posix.odin    Linux / macOS / BSD backend (termios)
        ├── terminal_windows.odin  Windows backend (console API + VT mode)
        ├── events.odin    Key types + escape sequence parser
        ├── *_test.odin    Unit tests (events, layout, buffer, terminal, widgets)
        ├── block_widget.odin     Block widget  (borders, titles)
        ├── list_widget.odin      List widget   (scrollable, selectable)
        ├── paragraph_widget.odin Paragraph widget (multi-span, aligned, scrollable)
        ├── tabs_widget.odin      Tabs widget   (horizontal tab bar)
        └── scrollbar_widget.odin Scrollbar widget (vertical / horizontal)
```

## Profiling

```bash
bash build.sh bench                          # headless frame benchmark (p50/p99 per phase)
bash build.sh bench -define:PROFILE=true     # + Spall trace → build/bench.spall
bash build.sh profile && ./build/gitgud      # app with tracing → build/gitgud.spall on quit
python3 tools/spall_summary.py build/bench.spall   # calls / total / self time per scope
```

Open `.spall` files in the [Spall viewer](https://gravitymoth.com/spall/spall-web.html).
Add `-define:PROFILE_AUTO=true` to trace every procedure (slow, large traces — short runs only).
See ARCHITECTURE.md → Profiling for the current baseline and bottlenecks.

## Logging & config

Runtime files live in `~/.config/gitgud/` (`%APPDATA%\gitgud` on Windows),
created on first run:

- `config` — `key = value` settings; `log_level = off|debug|info|warn|error`,
  `log_max_size` (bytes) rotates the log to `gitgud.log.1..3` when exceeded
- `gitgud.log` — log output, appended across runs (never touches the screen)

## Roadmap

| Phase | Goal | Status |
|-------|------|--------|
| **1** | Stable TUI library with all core widgets | ✅ Complete |
| **2** | Git integration via the git CLI, async (status, diff, branches, tags, log, stash, stage/unstage, checkout) | ✅ Complete |
| **3** | Performance — async git ops, inotify refresh, arena allocators | 🔲 Planned |
