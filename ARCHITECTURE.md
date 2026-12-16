# gitgud — Architecture

## Overview

gitgud is structured in layers that build on each other with no upward
dependencies:

```
┌─────────────────────────────────────────────────┐
│   src/main.odin  (calls app.run)  │ src/bench/  │  Entry points
├─────────────────────────────────────────────────┤
│                   src/app/                      │  App: state, keys, render, loop ✅
├─────────────────────────────────────────────────┤
│                   src/git/                      │  Phase 2 – Git layer
├─────────────────────────────────────────────────┤
│                   src/tui/                      │  Phase 1 – TUI library ✅
├─────────────────────────────────────────────────┤
│                   src/prof/                     │  Opt-in Spall profiler ✅
└─────────────────────────────────────────────────┘
```

Each layer only imports the layer(s) below it (relative imports, e.g.
`import "../tui"`). `prof` compiles to no-ops unless built with
`-define:PROFILE=true`, so the TUI library has no runtime dependency in
normal builds.

---

## Layer 1 — TUI Library (`src/tui/`, `package tui`)

A self-contained terminal UI toolkit with no external dependencies beyond
the Odin standard library. Runs on Linux, macOS/BSD and Windows 10 1809+.

### Data flow

```
  Keyboard / resize
        │
        ▼
  poll_event(&term)     terminal.odin  → _read_input / _terminal_size (backend)
        │               events.odin    → parse_event(bytes) -> (Event, consumed)
        ▼
  App state update      (caller)
        │
        ▼
  Widget render()  ──►  Buffer.content[]   buffer.odin
  (block, list, …)
        │
        ▼
  terminal_flush()      terminal.odin
        │  walk current vs previous, skip equal cells
        │  build strings.Builder (ANSI escape codes)
        │  one write per frame
        ▼
    stdout (terminal)
```

### Platform layer

All OS-specific code is in two files selected by `#+build` tags. Each
implements the same four private procedures; the rest of the package is shared.

| Procedure | `terminal_posix.odin` (linux, darwin, *bsd) | `terminal_windows.odin` |
|-----------|---------------------------------------------|-------------------------|
| `_enable_raw_mode`  | termios raw mode, `VMIN=0 VTIME=1` | console modes with VT input/output, UTF-8 code pages |
| `_disable_raw_mode` | restore saved termios | restore saved modes and code pages |
| `_terminal_size`    | libc `ioctl(TIOCGWINSZ)`, per-OS constant | `GetConsoleScreenBufferInfo` |
| `_read_input`       | `read()`, returns after ≤100 ms | `WaitForSingleObject(100)` + `ReadConsoleInputW` → UTF-8 |

Because Windows is put in VT mode, output escape codes and input escape
sequences are identical on every platform.

### Double buffering

```
  Frame N:                      Frame N+1:
  ┌──────────┐                  ┌──────────┐
  │ current  │ ◄─ widgets write │ current  │ ◄─ widgets write (fresh)
  │ previous │ ◄─ last frame    │ previous │ = last frame's current
  └──────────┘                  └──────────┘
       │
       └─ terminal_flush() ──► only changed cells ──► ANSI output
```

After every flush (even one with no changes) the two buffers are swapped and
`current` is reset to spaces. Widgets therefore always paint the full frame
into a blank `current`; the diff handles minimising terminal writes.

Double-width runes occupy two cells: the rune itself and a
`WIDE_CONTINUATION` cell, which the flush skips (the terminal advances the
cursor by two).

### File map

```
src/tui/
├── style.odin             Color, Modifier, Style — ANSI SGR helpers
├── rect.odin              Rect geometry primitive
├── buffer.odin            Cell, Buffer, display-width aware writes
├── layout.odin            Constraint-based layout engine
├── terminal.odin          Init/restore, resize, batched ANSI flush, poll_event
├── terminal_posix.odin    termios / ioctl backend   (#+build linux, darwin, *bsd)
├── terminal_windows.odin  Console API backend       (#+build windows)
├── events.odin            Key types + escape sequence parser
├── block_widget.odin      Block widget  (borders, titles)
├── list_widget.odin       List widget   (scrollable, selectable)
├── paragraph_widget.odin  Paragraph widget (multi-span, aligned)
├── tabs_widget.odin       Tabs widget   (horizontal tab bar)
├── scrollbar_widget.odin  Scrollbar widget (vertical / horizontal)
└── *_test.odin            Unit tests (odin test src/tui)
```

Widgets live in `*_widget.odin`; everything else is core infrastructure.

### Key design decisions

**No vtable / interface.** Widgets are concrete structs. Callers invoke
`block_render`, `list_render`, etc. directly. A `Maybe(Block)` field on each
widget optionally wraps it in a border without an extra indirection layer.

**Render procs are pure.** They write into a `^Buffer` and read widget
state; they never call OS APIs. Only `terminal.odin` and the backends touch
the terminal.

**Layout is functional.** `layout_split(layout, area) -> []Rect` takes a
`Layout` value and a `Rect` and returns a fresh slice of child rects.
No mutation, no stored state.

**Escape sequence parser is pure.** `parse_event([]byte) -> (Event, int)`
decodes the first event and reports how many bytes it used. `poll_event`
keeps the remaining bytes in `Terminal.input` and parses them on the next
call before reading again, so no keystrokes are lost when several arrive
in one read.

**Resize by polling.** `poll_event` compares the window size with the buffer
size on every call. This replaces a SIGWINCH handler, has no async-signal
concerns, and works identically on Windows.

**Terminal is always restored.** `terminal_destroy` (normal exit) and
`assertion_failure_proc` (panic / failed assert) both call the idempotent
`terminal_restore`.

**Per-frame scratch memory.** Widgets allocate scratch from
`context.temp_allocator`; the app calls `free_all(context.temp_allocator)`
once per frame.

---

## Layer 2 — Git Integration (`src/git/`, `package git`)  *(Phase 2)*

Thin Odin bindings over **libgit2**, covering only what gitgud needs.

```
src/git/
├── repo.odin      Repo_Handle, open/discover, HEAD, dirty check
├── status.odin    File_Status list (staged + unstaged deltas)
├── diff.odin      Diff_Line list for a single file
├── log.odin       Commit list via revwalk
├── branch.odin    Branch list, checkout, create, rename, delete
└── stash.odin     Stash list, save, pop, apply, drop
```

**libgit2 binding strategy:** declare only the C functions actually called
using Odin `foreign` blocks. No auto-generated bindings. Types are mapped
to Odin structs where possible; opaque C handles are wrapped in `distinct
rawptr` to prevent accidental misuse.

---

## Layer 3 — App Wiring (`src/app/`, `package app`)

`src/main.odin` only calls `app.run()`. Current files (Phase 1, mock data):

```
src/app/
├── app.odin            run(): logging + profiler init, terminal setup, main loop
├── state.odin          App_State, state_init, handle_key
├── render.odin         Colour palette, render(state, buf), status bar
├── config.odin         Config struct, `key = value` parser for <config_dir>/config
├── logging.odin        logging_init/shutdown: file logger on <config_dir>/gitgud.log
├── paths_posix.odin    config_dir(): $XDG_CONFIG_HOME/gitgud or ~/.config/gitgud
├── paths_windows.odin  config_dir(): %APPDATA%\gitgud
└── mock.odin           Phase 1 mock file list + diff (replaced in Phase 2)
```

Planned for Phase 2:

```
src/app/
├── keybinds.odin    Key → Action map (configurable, vim-optional)
└── tabs/
    ├── status.odin  Status tab: file list + diff
    ├── log.odin     Log tab: commit list + detail
    ├── files.odin   Files tab: tree browser
    └── stash.odin   Stashing tab: stash list + diff
```

`render` and `state_init` are public so `src/bench` can render real frames
off-screen.

### Main loop contract

```
loop:
  render(state, &term.current)   // pure: state → buffer
  terminal_flush(&term)          // effectful: buffer → stdout
  free_all(context.temp_allocator)
  ev := poll_event(&term)        // effectful: stdin / window size → event
  if ev != nil:
    handle_event(&state, ev)     // pure: (state, event) → state'
    if state.git_dirty:
      refresh_git(&state)        // effectful: libgit2 → state.git_*
  goto loop
```

The loop never blocks in `render` or `handle_event`; only `poll_event`
introduces latency (at most 100 ms on every platform).

---

## Profiling (`src/prof/`, `src/bench/`)

| Tool | Command | Use for |
|------|---------|---------|
| Headless benchmark | `bash build.sh bench` | Repeatable p50/p99 frame times per phase (render vs. diff+encode) across terminal sizes and diff lengths; no TTY needed, runs in CI |
| Spall trace (bench) | `bash build.sh bench -define:PROFILE=true` → `build/bench.spall` | Where the time goes inside a frame |
| Spall trace (app) | `bash build.sh profile`, use the app, quit → `build/gitgud.spall` | Real interactive sessions, incl. idle `wait for input` |
| Auto-instrumentation | add `-define:PROFILE_AUTO=true` | Every procedure call; 10-20x slower, huge traces — short runs only |
| Text summary | `python3 tools/spall_summary.py build/bench.spall` | Calls / total / self time per scope without the viewer |
| Sampling profiler | Instruments (macOS), `perf` (Linux), VTune / Superluminal (Windows) on a `profile`/`bench` build (has `-debug` symbols) | Whole-program hotspots without annotations |

Traces open in the Spall viewer (https://gravitymoth.com/spall/spall-web.html,
or the native app). Manual scopes are `prof.scope(#procedure)` at the top of
each widget render proc, `layout_split`, `buffer_reset`, `terminal_render`,
`terminal_flush` (+ `write stdout`), `poll_event`'s `wait for input`, and the
app's `frame` / `render`.

**Why Spall over Tracy:** it ships with Odin (`core:prof/spall`), has no C++
client or network dependency, works on all three platforms, and compiles out
completely. Tracy is better for live, remote and multi-threaded inspection;
worth revisiting when Phase 3 adds background git threads.

### Baseline (Apple M-series, `-o:speed`, 2000 frames)

| Scenario | render p50 | diff+encode p50 |
|----------|-----------:|----------------:|
| idle (no changes), 80x24 | 7 µs | 2 µs |
| scrolling, 80x24, 1k-line diff | 18 µs | 4 µs |
| scrolling, 80x24, 100k-line diff | **935 µs** | 4 µs |
| scrolling, 400x120, 100k-line diff | **979 µs** | 51 µs |

Render cost scales with **diff length, not screen size**. The trace attributes
it to:

1. `paragraph_line_count` — ~70 % of frame time: the app recounts every line
   of the diff each frame to clamp the scroll offset and size the scrollbar.
2. `paragraph_render` — ~17 %: walks all spans from the top until it reaches
   the scroll offset.

Everything else (`terminal_render`, borders, list, layout) is in the
single-digit µs. `diff_scroll` / `Paragraph.scroll` are `u16`, which also caps
scrolling at 65 535 lines.

## Phase 3 — Performance Strategies

| Problem | Strategy |
|---------|----------|
| Redundant git re-queries | Per-OS watcher on the worktree and `.git/` (`inotify` / `kqueue` / `ReadDirectoryChangesW`) — only refresh when files change |
| Blocking git ops (fetch, push) | Spawn a thread; communicate via a lock-free channel; show spinner in UI |
| Large diffs (10k+ lines) | Index line starts once when the diff is loaded (cached line count); `Paragraph` takes the index and jumps straight to the scroll offset, rendering only visible lines; widen scroll offsets to `int` |
| Idle redraws | The loop re-renders on every 100 ms poll timeout; skip render+flush when no event arrived and nothing changed |
| Per-frame allocations | `mem.Arena` reset each frame — bulk-free in O(1), zero fragmentation |
| Terminal write volume | Already minimised by the cell diff in `terminal_flush`; future: RLE encoding of repeated cells |

---

## Dependency Graph

```
main.odin
    └── app

bench/
    ├── app, tui, prof
    └── core:time, core:fmt

app/
    ├── tui, prof
    └── git  (Phase 2)

git/
    └── libgit2 (C FFI: system:git2 / git2.lib)

tui/
    ├── prof (no-op unless -define:PROFILE=true)
    ├── base:runtime, core:os, core:strings
    ├── core:unicode, core:unicode/utf8
    ├── core:sys/posix + libc ioctl   (posix backend only)
    └── core:sys/windows, core:unicode/utf16   (windows backend only)

prof/
    └── core:prof/spall, core:sync
```
