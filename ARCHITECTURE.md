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
the Odin standard library.

### Data flow

```
  Keyboard / resize
        │
        ▼
  poll_event()          events.odin
        │
        ▼
  App state update      (caller)
        │
        ▼
  Widget render()  ──►  Buffer.content[]   buffer.odin
  (block, list, …)
        │
        ▼
  terminal_flush()      terminal.odin
        │  buffer_diff → []Cell_Update
        │  build strings.Builder (ANSI escape codes)
        │  os.write (single syscall)
        ▼
    stdout (terminal)
```

### Double buffering

```
  Frame N:                      Frame N+1:
  ┌──────────┐                  ┌──────────┐
  │ current  │ ◄─ widgets write │ current  │ ◄─ widgets write (fresh)
  │ previous │ ◄─ last frame    │ previous │ = last frame's current
  └──────────┘                  └──────────┘
       │
       └─ buffer_diff() ──► only changed cells ──► ANSI output
```

After flush, `current` is copied into `previous` and then reset to spaces.
This means widgets always paint the full frame into `current`; the diff
engine handles minimising terminal writes.

### File map

```
src/tui/
├── style.odin      Color, Modifier, Style — ANSI SGR helpers
├── rect.odin       Rect geometry primitive
├── buffer.odin     Cell, Buffer, buffer_diff
├── layout.odin     Constraint-based layout engine
├── terminal.odin   Raw mode, alt-screen, batched ANSI flush
├── events.odin     Keyboard polling + escape sequence parser
├── block.odin      Block widget  (borders, titles)
├── list.odin       List widget   (scrollable, selectable)
├── paragraph.odin  Paragraph widget (multi-span, aligned)
├── tabs.odin       Tabs widget   (horizontal tab bar)
└── scrollbar.odin  Scrollbar widget (vertical / horizontal)
```

### Key design decisions

**No vtable / interface.** Widgets are concrete structs. Callers invoke
`block_render`, `list_render`, etc. directly. A `Maybe(Block)` field on each
widget optionally wraps it in a border without an extra indirection layer.

**Render procs are pure.** They write into a `^Buffer` and read widget
state; they never call OS APIs. Only `terminal_flush` touches stdout.

**Layout is functional.** `layout_split(layout, area) -> []Rect` takes a
`Layout` value and a `Rect` and returns a fresh slice of child rects.
No mutation, no stored state.

**Escape sequence parser is stateless.** `parse_event([]byte) -> Event`
consumes a raw byte slice from one `os.read` call and returns a typed event.
There is no persistent parser state between reads.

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
  ev := poll_event()             // effectful: stdin → event
  if ev != nil:
    handle_event(&state, ev)     // pure: (state, event) → state'
    if state.git_dirty:
      refresh_git(&state)        // effectful: libgit2 → state.git_*
  goto loop
```

The loop never blocks in `render` or `handle_event`; only `poll_event`
introduces latency (bounded by `VTIME = 1` = 100 ms).

---

## Phase 3 — Performance Strategies

| Problem | Strategy |
|---------|----------|
| Redundant git re-queries | `inotify` watch on `.git/` — only refresh when files change |
| Blocking git ops (fetch, push) | Spawn a thread; communicate via a lock-free channel; show spinner in UI |
| Large diffs (10k+ lines) | Virtual scrolling: `Paragraph` renders only the visible window of spans |
| Per-frame allocations | `mem.Arena` reset each frame — bulk-free in O(1), zero fragmentation |
| Terminal write volume | Already minimised by `buffer_diff`; future: RLE encoding of repeated cells |

---

## Dependency Graph

```
main.odin
    └── tui  (Phase 1 ✅)

app/
    ├── tui
    └── git  (Phase 2)

git/
    └── libgit2 (C FFI)

tui/
    ├── core:os
    ├── core:sys/posix
    ├── core:sys/linux
    ├── core:strings
    └── core:unicode/utf8
```
