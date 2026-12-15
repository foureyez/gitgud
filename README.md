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
bash build.sh
./gitgud
```

Requires [Odin](https://odin-lang.org/) in `$PATH` (or point to it via `ODIN=/path/to/odin bash build.sh`).

## Keybinds (Phase 1 demo)

| Key         | Action                      |
|-------------|-----------------------------|
| `1` – `4`   | Switch tab                  |
| `Tab`       | Toggle focus (Files ↔ Diff) |
| `j` / `↓`  | Move down / scroll diff     |
| `k` / `↑`  | Move up / scroll diff       |
| `q`         | Quit                        |

## Project Structure

```
gitgud/
├── PLAN.md            # Full implementation roadmap (Phases 1 – 3)
├── ARCHITECTURE.md    # System design, data-flow, dependency graph
├── build.sh           # One-command build
└── src/
    ├── main.odin      # Demo app — exercises all Phase 1 widgets
    └── tui/           # Self-contained TUI library  (package tui)
        ├── style.odin     Color + Style types, ANSI SGR helpers
        ├── rect.odin      Rect geometry primitive
        ├── buffer.odin    Offscreen cell grid, double-buffer diff
        ├── layout.odin    Constraint-based layout engine
        ├── terminal.odin  Raw mode, alt-screen, batched ANSI renderer
        ├── events.odin    Keyboard polling + escape sequence parser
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
