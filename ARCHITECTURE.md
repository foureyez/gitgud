# gitgud — Architecture

## Overview

gitgud is structured in three layers that build on each other with no
upward dependencies:

```
┌─────────────────────────────────────────────────┐
│                   src/main.odin                 │  Demo / App wiring
├─────────────────────────────────────────────────┤
│                   src/app/                      │  Phase 2 – App logic
├─────────────────────────────────────────────────┤
│                   src/git/                      │  Phase 2 – Git layer
├─────────────────────────────────────────────────┤
│                   src/tui/                      │  Phase 1 – TUI library ✅
└─────────────────────────────────────────────────┘
```

Each layer only imports the layer(s) below it.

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
├── block.odin             Block widget  (borders, titles)
├── list.odin              List widget   (scrollable, selectable)
├── paragraph.odin         Paragraph widget (multi-span, aligned)
├── tabs.odin              Tabs widget   (horizontal tab bar)
├── scrollbar.odin         Scrollbar widget (vertical / horizontal)
└── tui_test.odin          Unit tests (odin test src/tui)
```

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

## Layer 3 — App Wiring (`src/app/`, `package app`)  *(Phase 2)*

```
src/app/
├── app.odin         Main loop, frame budget, event dispatch
├── state.odin       App_State — single source of truth
├── keybinds.odin    Key → Action map (configurable, vim-optional)
└── tabs/
    ├── status.odin  Status tab: file list + diff
    ├── log.odin     Log tab: commit list + detail
    ├── files.odin   Files tab: tree browser
    └── stash.odin   Stashing tab: stash list + diff
```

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

## Phase 3 — Performance Strategies

| Problem | Strategy |
|---------|----------|
| Redundant git re-queries | Per-OS watcher on the worktree and `.git/` (`inotify` / `kqueue` / `ReadDirectoryChangesW`) — only refresh when files change |
| Blocking git ops (fetch, push) | Spawn a thread; communicate via a lock-free channel; show spinner in UI |
| Large diffs (10k+ lines) | Virtual scrolling: `Paragraph` renders only the visible window of spans |
| Per-frame allocations | `mem.Arena` reset each frame — bulk-free in O(1), zero fragmentation |
| Terminal write volume | Already minimised by the cell diff in `terminal_flush`; future: RLE encoding of repeated cells |

---

## Dependency Graph

```
main.odin
    └── tui  (Phase 1 ✅)

app/
    ├── tui
    └── git  (Phase 2)

git/
    └── libgit2 (C FFI: system:git2 / git2.lib)

tui/
    ├── base:runtime, core:os, core:strings
    ├── core:unicode, core:unicode/utf8
    ├── core:sys/posix + libc ioctl   (posix backend only)
    └── core:sys/windows, core:unicode/utf16   (windows backend only)
```
