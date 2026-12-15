# gitgud

A fast, keyboard-driven git TUI client written in [Odin](https://odin-lang.org/),
inspired by [gitui](https://github.com/gitui-org/gitui).

## Status

**Phase 1 complete** — TUI library (`src/tui/`) is fully implemented and stable.
Git integration and the full app are planned for Phase 2.

See [PLAN.md](PLAN.md) for the full roadmap and [ARCHITECTURE.md](ARCHITECTURE.md)
for the system design.

## Build

```bash
bash build.sh            # Linux / macOS, debug build
bash build.sh release    # optimised build (-o:speed)
./build/gitgud

build.bat [release]      # Windows (Windows 10 1809+ / Windows Terminal)
build\gitgud.exe

odin test src/tui    # unit tests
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

## Keybinds (Phase 1 demo)

| Key         | Action                      |
|-------------|-----------------------------|
| `1` – `4`   | Switch tab                  |
| `Tab`       | Toggle focus (Files ↔ Diff) |
| `j` / `↓`  | Move down / scroll diff     |
| `k` / `↑`  | Move up / scroll diff       |
| `q` / `Ctrl+C` | Quit                     |

## Project Structure

```
gitgud/
├── PLAN.md            # Full implementation roadmap (Phases 1 – 3)
├── ARCHITECTURE.md    # System design, data-flow, dependency graph
├── build.sh / build.bat  # One-command build (Unix / Windows)
└── src/
    ├── main.odin      # Demo app — exercises all Phase 1 widgets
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
        ├── block.odin     Block widget  (borders, titles)
        ├── list.odin      List widget   (scrollable, selectable)
        ├── paragraph.odin Paragraph widget (multi-span, aligned, scrollable)
        ├── tabs.odin      Tabs widget   (horizontal tab bar)
        └── scrollbar.odin Scrollbar widget (vertical / horizontal)
```

## Roadmap

| Phase | Goal | Status |
|-------|------|--------|
| **1** | Stable TUI library with all core widgets | ✅ Complete |
| **2** | Git integration via libgit2 (status, diff, log, branch, stash) | 🔲 Planned |
| **3** | Performance — async git ops, inotify refresh, arena allocators | 🔲 Planned |
