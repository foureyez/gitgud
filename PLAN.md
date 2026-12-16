# gitgud — Implementation Plan

## High-Level Phases

| Phase | Goal | Status |
|-------|------|--------|
| **1** | Stable, self-contained TUI library | ✅ Complete |
| **2** | Git integration via the git CLI (async) | ✅ Complete |
| **3** | Performance optimisations | 🔲 Planned |

---

## Phase 1 — TUI Library

The goal of Phase 1 is a **zero-dependency TUI library** in `src/tui/` that anything
can import and build on. No git code touches it. The deliverable is a working demo
that renders a mock gitgud layout and responds to keyboard input.

**Supported platforms:** Linux, macOS (and BSDs) via termios; Windows 10 1809+ via
the console API with VT sequences enabled. All OS-specific code lives in two small
backend files; everything else is shared.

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
- **Display width aware**: `rune_width` / `string_width` use
  `unicode.normalized_east_asian_width`; a double-width rune (CJK, emoji) fills
  two cells, the right one holding `WIDE_CONTINUATION`. Zero-width runes are
  dropped, `\t` expands to `TAB_WIDTH` (4) spaces
- `buffer_set` — bounds-checked single rune write, returns its width
- `buffer_set_string(…, max_width)` — write left-to-right, clip at `max_width`
  or the buffer edge; all widgets use this for text
- `buffer_set_string_truncated` — append `…` when content overflows
- `buffer_fill` — flood a sub-area with one character
- **Double buffering**: `Terminal` holds `current` + `previous`; each frame
  widgets render into `current`, flush diffs, then the buffers are swapped and
  `current` is cleared (on every flush, including frames with no changes)

#### `layout.odin` — Constraint-Based Layout Engine
- `Direction :: enum { Horizontal, Vertical }`
- Constraints: `Length(n)`, `Min_Size(n)`, `Max_Size(n)`, `Percentage(p)`, `Fill(w)`
- `layout_split(l, area) -> []Rect` — 3-pass solver:
  1. Allocate `Length`, `Percentage` and the minimum of each `Min_Size`
  2. `Max_Size` slots take up to their limit from what remains
  3. Leftover goes to `Fill` slots by weight; with no `Fill` slots it is shared
     by the `Min_Size` slots so they grow past their minimum

#### `terminal.odin` — Terminal Control & ANSI Renderer
- `terminal_init` / `terminal_destroy` — raw mode + alternate screen + hidden
  cursor, and the reverse
- `terminal_restore` — idempotent restore; `assertion_failure_proc` calls it so a
  panic or failed assert doesn't leave the shell in raw mode
- **Resize**: `poll_event` compares the window size with the buffers each poll
  (no SIGWINCH handler needed, works the same on Windows), resizes both buffers,
  clears the screen and returns `Resize_Event`
- **Flush algorithm**: walk `current` vs `previous` directly (no allocation) →
  build one `strings.Builder` → cursor-move only when non-consecutive, one
  combined SGR only when the style changes → single write per frame → swap

#### Platform backends
| | `terminal_posix.odin` (Linux, macOS, BSD) | `terminal_windows.odin` |
|---|---|---|
| Raw mode | termios: clear `ECHO ICANON ISIG IEXTEN`, `IXON ICRNL BRKINT INPCK ISTRIP`, `OPOST`; set `CS8`, `VMIN=0`, `VTIME=1` | `SetConsoleMode`: `ENABLE_VIRTUAL_TERMINAL_INPUT` on stdin, `ENABLE_VIRTUAL_TERMINAL_PROCESSING` on stdout; code pages set to UTF-8 |
| Size | libc `ioctl(TIOCGWINSZ)` (`0x5413` Linux, `0x40087468` macOS/BSD) | `GetConsoleScreenBufferInfo` window rect |
| Input | `read()` returning after ≤100 ms (`VTIME`) | `WaitForSingleObject` 100 ms → `ReadConsoleInputW` key-down chars → UTF-8 |

With VT input enabled, Windows delivers the same escape sequences as a Unix
terminal, so `events.odin` is shared unchanged.

#### `events.odin` — Keyboard Input & Escape Sequence Parser
- `poll_event(&term) -> Event` — waits ≤100 ms; unparsed bytes are kept in the
  `Terminal` so one read holding several keys (paste, fast typing) yields several events
- `Event :: union { Key_Event, Resize_Event }`
- `Key_Event` carries `Key`, `char rune`, and `Modifier_Keys` bit-set
- `parse_event(bytes) -> (Event, consumed)` — pure, unit-tested:
  - `\x1b[` → CSI sequence (arrows, Home/End, F-keys, `~` codes; modifiers via
    the xterm param-2 bitmask on all of them)
  - `\x1bO` → SS3 sequence (F1–F4, arrows on some terminals)
  - `\x1b` alone → Escape; `\x1b` + key → Alt+key
  - `0x01`–`0x1a` (excl. Tab/Enter) → Ctrl+letter (raw mode disables SIGINT,
    so apps handle Ctrl+C themselves)
  - `0x7f` → Backspace
  - Unknown sequences are consumed and return `nil`
  - Everything else → UTF-8 decode → `.Char`

### Widgets

#### `block_widget.odin` — Border & Title Container
- `Border_Style` — None, Plain, Rounded, Double, Thick, Dashed
- Box-drawing glyph table per style
- `block_inner(b, area) -> Rect` — inner drawable area after border + padding
- `block_render` — corners, edges, title (top-left), subtitle (bottom-right)
- Focused blocks render border in Cyan

#### `list_widget.odin` — Scrollable Selection List
- `List_Item :: struct { text: string; style: Style }`
- `List` holds items, `selected`, `offset` (scroll), `highlight_style`, `highlight_symbol`
- `list_scroll_to_selected` — keeps selection in viewport
- Full-row highlight fill; symbol-width alignment for unselected rows
- `list_move_up / list_move_down` helpers

#### `paragraph_widget.odin` — Multi-Span Text Display
- `Span :: struct { text: string; style: Style }` — may contain `\n`
- `Paragraph` — `[]Span`, alignment, optional block, vertical scroll
- Splits spans on `\n` to build logical lines, renders only visible rows and
  stops once past the viewport
- Left / Center / Right alignment per line
- `paragraph_line_count(spans)` — row count for scroll limits / scrollbars

#### `tabs_widget.odin` — Horizontal Tab Bar
- `Tabs` — `[]string` titles, `selected int`, configurable `divider` rune
- `tabs_next / tabs_prev` — wrap-around selection helpers
- Renders: ` Title │ Title │ Title ` with selected style on active tab

#### `scrollbar_widget.odin` — Scroll Position Indicator
- Orientations: `Vertical_Right`, `Vertical_Left`, `Horizontal_Bottom`, `Horizontal_Top`
- Proportional thumb — size and position calculated from `content_length`,
  `viewport_size`, `position`
- Begin/end arrow symbols, configurable thumb and track glyphs

### Demo App (`src/app/`, entry point `src/main.odin` → `app.run()`)
- `app.odin` (loop), `state.odin` (state + key handling), `render.odin`
  (palette + layout), `mock.odin` (mock data)
- Full mock gitgud layout validated end-to-end:
  outer frame → tab bar → split panels → file list → diff view →
  scrollbar → status bar
- Interactive: `1–4` tab switch, `Tab` focus toggle, `j/k` navigation,
  `q` / `Ctrl+C` quit, arrow keys; diff scroll is clamped to the content
- Frees `context.temp_allocator` once per frame (layout and paragraph scratch)

### Tests (`src/tui/*_test.odin`)
`odin test src/tui` — 18 tests:

| File | Covers |
|------|--------|
| `events_test.odin`   | Escape-sequence parser (CSI/SS3/tilde, modifiers, Alt, unknown sequences), input queue in `poll_event` |
| `layout_test.odin`   | Constraint solver (Fill weights, Min/Max, rounding, spacing, margin, degenerate input), `Rect` helpers |
| `buffer_test.odin`   | Bounds clipping, fill/resize, wide runes, tab expansion, truncation |
| `terminal_test.odin` | Frame diffing incl. the stale-cell regression, exact ANSI output (cursor moves, SGR) |
| `widget_test.odin`   | Style/colour codes, Block, List scrolling, Tabs, Paragraph scroll/alignment, Scrollbar |

### Profiling (`src/prof/`, `src/bench/`, `tools/spall_summary.py`)
- `prof` — opt-in Spall tracing via `core:prof/spall`: `prof.scope(name)`
  scopes in the hot paths, compiled out unless `-define:PROFILE=true`;
  `-define:PROFILE_AUTO=true` traces every procedure
- `bash build.sh profile` — app build that writes `build/gitgud.spall` on exit
- `bash build.sh bench` — headless benchmark of real app frames (render vs.
  diff+encode, p50/p99/max) across 80x24 … 400x120 and 1k / 100k-line diffs;
  add `-define:PROFILE=true` for `build/bench.spall`
- First findings (see ARCHITECTURE.md → Profiling): with a 100k-line diff a
  frame costs ~1 ms, almost all in `paragraph_line_count` (recounted every
  frame) and `paragraph_render` skipping to the scroll offset → addressed by
  the Phase 3 line index

### CI / Releases (GitHub Actions)
- `ci.yml` — every PR and push to `main`: Linux runner runs the tests, a
  cross-target `odin check` for Linux/macOS/Windows (also with profiling
  enabled), a release build, and the benchmark (posted to the job summary).
- `release.yml` — pushing a `vX.Y.Z` tag tests and builds natively on Linux
  (amd64), macOS (arm64) and Windows (amd64), then creates a draft GitHub
  Release with `.tar.gz`/`.zip` archives and `SHA256SUMS`. Running the workflow
  manually with the tag publishes the draft (job uses the `release` environment).

---

## Phase 2 — Git Integration

### Git Backend: the `git` executable (decision)

Every client that needs full git behaviour shells out: lazygit, GitHub Desktop
(moved *away* from libgit2), Atom's git package, VS Code, Magit, tig. libgit2
lags git (no interactive rebase, hooks are not run, worktree-config and other
extensions unsupported), needs a C library on every OS (breaks our
dependency-free CI/releases), and is *slower* than `git status` on large repos
(measured ~2.5x on 100k files; gitui's libgit2 status took minutes on a 1.7M-file
repo where `git status` took ~2 s). gitoxide has no C ABI usable from Odin.
libgit2 only wins on huge history walks, which we bound (`-n 300`).

Cost: ~5-20 ms per process, hidden because every call runs on a worker thread.
All git access sits behind `src/git`, so a hot path can be swapped for an
in-process implementation later without touching the app.

Speed rules: `GIT_OPTIONAL_LOCKS=0`, porcelain v2 / `-z` machine formats, no
pager or colour, independent jobs in parallel, lazy per-tab loading, coalesced
detail requests, stale results dropped by sequence number.

#### `src/git/` (pure parsers + a blocking runner; call from workers only)

| File | Responsibility |
|------|---------------|
| `run.odin`    | `init` (env), `run(args, dir)`, `repo_root` |
| `status.odin` | `status --porcelain=v2 --branch -z` → `Status{branch, upstream, ahead, behind, entries}` |
| `diff.odin`   | `diff_load` (vs HEAD, untracked via `--no-index`, `show`, `stash show -p`), `stage_path` |
| `log.odin`    | `log -z --format` → `Commit_List` |
| `stash.odin`  | `stash list` → `Stash_List` |
| `refs.odin`   | `for-each-ref` → `Ref_List` (local branches first, then remote branches; tags) |
| `checkout.odin` | `checkout_branch`, `checkout_detached` (tags), `checkout_track` (remote → new local branch) |

#### App wiring (`src/app/`)

| File | Responsibility |
|------|---------------|
| `views.odin`    | `Ref_Tab` (Local, Remote, Tags), `View_Id`, `View` per data view (rows, selection, detail), selection kept across reloads by key |
| `tasks.odin`    | `Job`/`Result`, `spawn`, worker: runs git, parses, colours and indexes off the UI thread |
| `diffcolor.odin`| Diff line styling |
| `state.odin`    | Bindings, `app_tick` (resolve repo → lazy load → coalesced detail request), result handlers |

The UI is a single screen inspired by lazygit: four lists stacked on the left (1 Status, 2 Branches, 3 Commits, 4 Stash; fixed heights, Stash is one line until focused, `.` maximizes the focused one) and the diff on the right (`z` makes it full-screen). Commits shows the branch or tag selected in Branches. `Space` on a local branch switches, on a tag checks out detached, on a remote branch asks to create a tracking branch; failures show git's message in a dialog. `left_width` tunes the layout.

Status pane: `status_view = tree|flat` in config; in tree view `Space` on a folder stages/unstages everything inside it and `←`/`→` fold it.

Keys: `1`-`4` panes, `Tab`/`Shift+Tab` next/previous list, `Enter`/`Esc` focus in/out, `[`/`]` Local/Remote/Tags tabs, `.` maximize list, `z` zoom, `Space` act on the selection here (stage / checkout; also global `s` / `o`), `a` stage all, `j/k` move, `r` refresh all, `?` help.

Commit (`c`, form with subject + description), push (`P`) and pull (`p`, `pull_strategy`) run as background jobs, and every key is remappable via `key.<action>` config lines.

Not done yet (later): amend / sign-off, force-push, create / delete / rename branches, discard, hunk staging, a
filesystem watcher (Phase 3), cancelling in-flight tasks.

---

## Phase 3 — Performance

| Optimisation | Approach |
|-------------|----------|
| Partial refresh | Re-query git only on filesystem change, behind a small per-OS watcher backend (same pattern as `terminal_*.odin`): `inotify` (Linux), `kqueue` (macOS/BSD), `ReadDirectoryChangesW` (Windows); fall back to polling `.git/index` mtime |
| Async git ops (**done** for reads/stage: `tui.run_task`, `app.spawn`) | Long ops (fetch, push, large log walks) on a background thread; progress via shared channel; main loop stays responsive with spinner |
| Incremental diff (**done**) | Build a line-start index once per diff load; cache the line count; `Paragraph` jumps straight to the scroll offset and renders only visible lines; widen scroll offsets from `u16` to `int`. Target: 100k-line diff frame < 50 µs (`bash build.sh bench`) |
| Idle redraws (**done**) | Skip render + flush when `poll_event` timed out and no state changed |
| Arena allocator | `mem.Arena` per frame for bulk-free with zero fragmentation |

---

## Build

```bash
bash build.sh            # Linux / macOS, debug    → ./build/gitgud
bash build.sh release    # optimised (-o:speed)    → ./build/gitgud
bash build.sh profile    # optimised + Spall trace → ./build/gitgud (+ build/gitgud.spall)
bash build.sh bench      # build + run headless benchmark → ./build/bench
build.bat [release]      # Windows                 → .\build\gitgud.exe
odin test src/tui        # unit tests

# Cross-platform compile check (no linking)
for t in linux_amd64 darwin_arm64 windows_amd64; do odin check src -vet -target:$t; done
```

Build script: `odin build src -out:build/gitgud -vet` plus `-debug` (default) or
`-o:speed` (`release`); any further args are passed through to `odin build`.
`build/` is gitignored.

### Colours and themes

`Color` is ANSI-16 | RGB | default, with automatic fallback to 256 / 16 colours by terminal capability. 22 built-in themes (Catppuccin x4, Dracula, Nord, Gruvbox x4 incl. the "hard" contrast, Tokyo Night, Solarized x2, One Dark, Monokai, Rosé Pine x3, Kanagawa, Everforest x2, plus `default` = terminal colours), selected with `theme = <name>` and `colors = auto|truecolor|256|16` in the config; `gitgud --themes` previews them.

### Command palette

`Ctrl+P` opens a palette to run any command and to change settings live (theme with preview, colours, status view, column width, pull strategy, log level) and edit keyboard shortcuts by pressing the new key. Changes are saved into the existing config file in place (comments preserved). Version: `0.0.1-preview`.

### Discarding changes

`d` in the Status pane discards the selected file's changes, or every change under the selected folder, after a strict confirmation (only `y` confirms). The plan (`git.discard_plan`) restores tracked paths from HEAD (staged and unstaged), removes staged new files, deletes untracked files and skips conflicts; it is computed from the status entries and described in the dialog before anything runs.

### Round 2: everyday workflow and robustness

- Not-a-repository / missing-git screen with `git init`; history pages in as you scroll (300 at a time); the lists refresh when
  git's files change or the window regains focus (`auto_refresh`); a file's staged and unstaged changes are shown as two parts;
  a detached HEAD shows its hash; control characters in names are displayed safely.
- Stash apply / pop / drop (by commit hash); new branch (name dialog), delete branch / tag / remote branch (force question for an
  unmerged branch); fetch (`--all --prune`); amend (reword and add staged, with a pushed-commit warning); copy a hash / name / path
  (clipboard tool, OSC 52 over ssh); `/` filter for every list.
- Next: hunk / line staging, a real file watcher (inotify / kqueue / ReadDirectoryChanges), stash create, rename branch, merge / rebase.
