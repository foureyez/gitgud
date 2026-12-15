# gitgud — Implementation Plan

## High-Level Phases

| Phase | Goal | Status |
|-------|------|--------|
| **1** | Stable, self-contained TUI library | ✅ Complete |
| **2** | Git integration via libgit2 | 🔲 Planned |
| **3** | Performance optimisations | 🔲 Planned |

---

## Phase 1 — TUI Library

The goal of Phase 1 is a **zero-dependency TUI library** in `src/tui/` that anything
can import and build on. No git code touches it. The deliverable is a working demo
that renders a mock gitgud layout and responds to keyboard input.

### Core Primitives

#### `style.odin` — Colors & Text Attributes
- `Color :: enum u8` — 16 terminal colors (Default through Bright_White)
- `Modifier :: enum u8` — Bold, Dim, Italic, Underline, Blink, Reverse, Hidden
- `Modifiers :: bit_set[Modifier]`
- `Style :: struct { fg, bg: Color; mods: Modifiers }`
- Builder helpers: `style_fg`, `style_bg`, `style_bold`, `style_patch`
- `color_ansi_fg / color_ansi_bg` → maps Color to ANSI SGR code numbers

#### `rect.odin` — Geometry Primitive
- `Rect :: struct { x, y, width, height: u16 }`
- `rect_inner(r, h, v)` — shrink by margins (used for block padding)
- `rect_clamp(r, bounds)` — keep a rect inside a boundary
- `rect_right`, `rect_bottom`, `rect_area`, `rect_is_empty`

#### `buffer.odin` — Offscreen Cell Grid
- `Cell :: struct { char: rune; style: Style }`
- `Buffer :: struct { area: Rect; content: []Cell }`
- `buffer_set_string` — write left-to-right, clip at edge
- `buffer_set_string_truncated` — append `…` when content overflows
- `buffer_fill` — flood a sub-area with one character
- `buffer_diff(prev, next) -> []Cell_Update` — returns only changed cells
- **Double buffering**: `Terminal` holds `current` + `previous`; each frame
  widgets render into `current`, flush diffs, then `current` becomes `previous`

#### `layout.odin` — Constraint-Based Layout Engine
- `Direction :: enum { Horizontal, Vertical }`
- Constraints: `Length(n)`, `Min_Size(n)`, `Max_Size(n)`, `Percentage(p)`, `Fill(w)`
- `layout_split(l, area) -> []Rect` — 3-pass solver:
  1. Allocate `Length` and `Percentage` sizes first (fixed)
  2. Clamp `Min_Size` / `Max_Size` from what remains
  3. Distribute leftover proportionally among `Fill` slots by weight

#### `terminal.odin` — Terminal Control & ANSI Renderer
- **Raw mode** via `core:sys/posix` (`tcgetattr` / `tcsetattr`):
  disable `ECHO`, `ICANON`, `ISIG`, `IEXTEN`, `IXON`, `ICRNL`, `OPOST`;
  set `VMIN=0`, `VTIME=1` (100 ms non-blocking reads)
- **Terminal size** via `core:sys/linux.ioctl` + `TIOCGWINSZ = 0x5413`
- Alternate screen: `\x1b[?1049h` / `\x1b[?1049l`
- Cursor hide/show: `\x1b[?25l` / `\x1b[?25h`
- **Flush algorithm**: diff buffers → build one `strings.Builder` →
  emit cursor-move only when non-consecutive, SGR only when style changes →
  single `os.write` syscall per frame → swap buffers

#### `events.odin` — Keyboard Input & Escape Sequence Parser
- `poll_event() -> Event` — non-blocking stdin read (honours VTIME)
- `Event :: union { Key_Event, Resize_Event }`
- `Key_Event` carries `Key`, `char rune`, and `Modifier_Keys` bit-set
- Parsing:
  - `\x1b[` → CSI sequence (arrows, F-keys, modifiers via param2 bitmask)
  - `\x1bO` → SS3 sequence (F1–F4, arrows on some terminals)
  - `\x1b` alone → Escape key
  - `0x01`–`0x1a` (excl. Tab/Enter) → Ctrl+letter
  - `0x7f` → Backspace
  - Everything else → UTF-8 decode → `.Char`

### Widgets

#### `block.odin` — Border & Title Container
- `Border_Style` — None, Plain, Rounded, Double, Thick, Dashed
- Box-drawing glyph table per style
- `block_inner(b, area) -> Rect` — inner drawable area after border + padding
- `block_render` — corners, edges, title (top-left), subtitle (bottom-right)
- Focused blocks render border in Cyan

#### `list.odin` — Scrollable Selection List
- `List_Item :: struct { text: string; style: Style }`
- `List` holds items, `selected`, `offset` (scroll), `highlight_style`, `highlight_symbol`
- `list_scroll_to_selected` — keeps selection in viewport
- Full-row highlight fill; symbol-width alignment for unselected rows
- `list_move_up / list_move_down` helpers

#### `paragraph.odin` — Multi-Span Text Display
- `Span :: struct { text: string; style: Style }` — may contain `\n`
- `Paragraph` — `[]Span`, alignment, optional block, vertical scroll
- Splits spans on `\n` to build logical lines, renders only visible rows
- Left / Center / Right alignment per line

#### `tabs.odin` — Horizontal Tab Bar
- `Tabs` — `[]string` titles, `selected int`, configurable `divider` rune
- `tabs_next / tabs_prev` — wrap-around selection helpers
- Renders: ` Title │ Title │ Title ` with selected style on active tab

#### `scrollbar.odin` — Scroll Position Indicator
- Orientations: `Vertical_Right`, `Vertical_Left`, `Horizontal_Bottom`, `Horizontal_Top`
- Proportional thumb — size and position calculated from `content_length`,
  `viewport_size`, `position`
- Begin/end arrow symbols, configurable thumb and track glyphs

### Demo App (`src/main.odin`)
- Full mock gitgud layout validated end-to-end:
  outer frame → tab bar → split panels → file list → diff view →
  scrollbar → status bar
- Interactive: `1–4` tab switch, `Tab` focus toggle, `j/k` navigation,
  `q` quit, arrow keys

---

## Phase 2 — Git Integration

### Git Backend: libgit2 via C FFI
Using libgit2 (via Odin `foreign import`) rather than shelling out gives
structured data, no subprocess overhead, and sets up for async later.
Only the subset gitgud needs will be bound.

#### Planned packages under `src/git/`

| File | Responsibility |
|------|---------------|
| `repo.odin`   | Open/discover repo, get HEAD, check dirty state |
| `status.odin` | `git_status_list` → `[]File_Status{path, staged_delta, unstaged_delta}` |
| `diff.odin`   | Per-file diff (staged or unstaged) → `[]Diff_Line{kind, content}` |
| `log.odin`    | `git_revwalk` → `[]Commit{hash, message, author, time}` |
| `branch.odin` | List local/remote branches, checkout, create, rename, delete |
| `stash.odin`  | List, save, pop, apply, drop stashes |

### App Wiring: `src/app/`

| File | Responsibility |
|------|---------------|
| `app.odin`      | Main loop: `poll_event → handle_event → maybe_refresh_git → render → flush` |
| `state.odin`    | Global state: active tab, focus, scroll positions, cached git data, dirty flags |
| `keybinds.odin` | Configurable key→action map (vim bindings optional) |
| `tabs/*.odin`   | Per-tab render + event handling (Status, Log, Files, Stashing) |

---

## Phase 3 — Performance

| Optimisation | Approach |
|-------------|----------|
| Partial refresh | Re-query git only on filesystem change via `inotify` on Linux |
| Async git ops | Long ops (fetch, push, large log walks) on a background thread; progress via shared channel; main loop stays responsive with spinner |
| Incremental diff | Virtual scrolling in `Paragraph` — render only visible lines of large diffs |
| Arena allocator | `mem.Arena` per frame for bulk-free with zero fragmentation |

---

## Build

```bash
# Phase 1
bash build.sh

# Phase 2 onwards (once libgit2 is linked)
bash build.sh -extra-linker-flags:"-lgit2"
```

Build script: `odin build src -collection:src=src -out:gitgud -vet`
