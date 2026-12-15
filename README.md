# gitgud

A fast, keyboard-driven git TUI client written in [Odin](https://odin-lang.org/), inspired by [gitui](https://github.com/gitui-org/gitui).

## Status

**Phase 1 complete** — TUI library (`src/tui/`) is fully implemented and stable.

## Build

```bash
bash build.sh
./gitgud
```

Requires [Odin](https://odin-lang.org/) in `$PATH` (or set `ODIN=` env var).

## Keybinds (demo)

| Key       | Action                    |
|-----------|---------------------------|
| `1`–`4`   | Switch tab                |
| `Tab`     | Toggle focus (Files/Diff) |
| `j` / `↓` | Move down / scroll diff   |
| `k` / `↑` | Move up / scroll diff     |
| `q`       | Quit                      |

## Project Structure

```
src/
├── main.odin          # Demo app wiring all widgets together
└── tui/               # Self-contained TUI library (package tui)
    ├── style.odin     # Color + Style types, ANSI SGR helpers
    ├── rect.odin      # Rect geometry primitive
    ├── buffer.odin    # Offscreen cell grid + double-buffer diff
    ├── layout.odin    # Constraint-based layout engine
    ├── terminal.odin  # Raw mode, alt-screen, ANSI renderer
    ├── events.odin    # Keyboard input + escape sequence parser
    ├── block.odin     # Block widget (borders, titles)
    ├── list.odin      # Scrollable selection list
    ├── paragraph.odin # Multi-span text display
    ├── tabs.odin      # Horizontal tab bar
    └── scrollbar.odin # Vertical/horizontal scrollbar
```

## Roadmap

- **Phase 1** ✅ Stable TUI library with all core widgets
- **Phase 2** 🔲 Git integration via libgit2 bindings (status, diff, log, branch, stash)
- **Phase 3** 🔲 Performance — async git ops, inotify-based refresh, arena allocators
