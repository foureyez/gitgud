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
│                   src/git/                      │  Git CLI runner + parsers ✅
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
├── style.odin             Color (ANSI | RGB), Modifier, Style, colour depth + fallback, hex parsing
├── rect.odin              Rect geometry primitive
├── buffer.odin            Cell (rune + Style_Id), Buffer, display-width aware writes
├── layout.odin            Constraint-based layout engine
├── terminal.odin          Init/restore, resize, batched ANSI flush, poll_event, suspend
├── terminal_posix.odin    termios / ioctl / poll+pipe doorbell (+ the file watcher's fd) (#+build linux, darwin, *bsd)
├── terminal_windows.odin  Console API / event-handle doorbell  (#+build windows)
├── events.odin            Key/Mouse/Paste/Custom events + escape sequence parser
├── queue.odin             post_event (any thread → UI) + run_task background workers
├── bindings.odin          Binding table, binding_find, hints_render (help bar)
├── popup.odin             buffer_clear, rect_centered
├── block_widget.odin      Block widget  (borders, titles)
├── list_widget.odin       List widget   (scrollable, selectable)
├── paragraph_widget.odin  Paragraph widget (multi-span, aligned)
├── tabs_widget.odin       Tabs widget   (horizontal tab bar)
├── scrollbar_widget.odin  Scrollbar widget (vertical / horizontal)
└── *_test.odin            Unit tests (odin test src/tui)
```

Widgets live in `*_widget.odin`; everything else is core infrastructure.

### Colour and themes

`Color` is a union of the 16 palette colours (`Color_Ansi`), `RGB` and nil (the terminal's
own colour); enum literals still work (`Style{fg = .Cyan}`). A `Style` is 9 bytes, which would
double the size of a `Cell`, and because the frame diff is memory-bound (it scans two whole
buffers every frame) it nearly doubled the diff time too (57 -> 121 us at 400x120). So cells store a
16-bit `Style_Id` instead: `Style_Table` interns each distinct style once (a hash table with a
one-entry cache, shared by the terminal's two buffers), `buffer_set` resolves a style to its id,
and the renderer looks styles up only when the id changes. A `Cell` stays 8 bytes, two cells
compare with one 64-bit compare, and the benchmark is unchanged by RGB support.

- **Depth.** `Terminal.depth` (`Color_Depth`: 16 / 256 / true colour) comes from
  `color_depth_detect` (COLORTERM, TERM) and can be forced. `write_color_sgr` is the only place
  that turns a colour into escape codes: RGB becomes `38;2;r;g;b`, or the nearest xterm
  256-colour index (`rgb_to_ansi256`: the better of the 6x6x6 cube and the grey ramp), or the
  nearest of the 16 palette colours (`rgb_to_ansi16`, perceptually weighted).
- **Base style.** `terminal_set_base(t, Style{fg, bg})` supplies the colours of every cell that
  leaves them nil, applied while encoding. A theme's background and text colour are set once, so
  no widget needs to know about the theme and popups that clear a rect pick it up too. Setting
  it (or the depth) invalidates the previous buffer so the whole screen repaints.
- **Block focus colour.** `Block.focus_color` replaces the hard-coded cyan of a focused border.

The app side is `app/theme.odin`: a `Theme` is a palette of roles (text, background,
selection, accent, dim, red, green, yellow, orange, blue, magenta, cyan). `theme_styles` maps
roles to every style the UI uses (`Styles`, kept in the global `S`, written once at startup
by `theme_apply`); `theme_base` gives the base style. Adding a theme is one table entry;
`theme_test.odin` checks every palette for typos (all roles RGB, readable against the
background, the `dark` flag matching the background). `default` has no RGB at all, so it follows
the user's terminal theme.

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

**One event stream, any thread can post into it.** `poll_event` returns, in
order: events from `post_event` (unbounded mutex-guarded queue), a resize, then
terminal input. `post_event` also rings a doorbell (a pipe on POSIX, an event
handle on Windows) so a blocked `poll_event(&term, -1)` wakes immediately.
SIGWINCH rings the same doorbell on POSIX; on Windows resize records wake the
stdin wait. The queue is unbounded on purpose: a fixed-size channel deadlocks
when workers block on a busy UI thread. `Custom_Event{kind, data}` carries
app-defined worker results (the handler owns `data`).

**Background tasks.** `run_task(kind, data, work)` runs `work` on a thread and
posts `Custom_Event{kind, result}`. The worker gets the caller's logger and
allocator but its *own* temp allocator (copying the UI thread's context would
share an arena that is freed every frame). The app wraps this as `git_spawn`
(`app/tasks.odin`), which runs `git <args>` via `os.process_exec`.

**Widget / state split (ratatui `StatefulWidget`).** `List`/`Tabs` are
render-time config; `List_State{selected, offset}` / `Tabs_State{selected}` are
app-owned and mutated during render (e.g. offset follows selection).

**Paragraph line index.** `paragraph_index(spans, wrap_width)` splits spans into
`Paragraph_Lines` once at load; `Paragraph.lines[scroll:scroll+height]` is all
render touches, so frame cost is independent of content length.

**Bindings are data.** One `[]Binding(Action)` table per context drives key
dispatch (`binding_find`) *and* the status-bar help (`hints_render`), so they
cannot drift. Mouse: SGR 1006 reports parse to `Mouse_Event`; the app stores
widget rects each frame and hit-tests with `rect_contains` / `tabs_hit`.
Bracketed paste arrives as one `Paste_Event`. `suspend(&term)` (Ctrl+Z) hands
the terminal back to the shell and redraws fully on resume.

**Terminal is always restored.** `terminal_destroy` (normal exit) and
`assertion_failure_proc` (panic / failed assert) both call the idempotent
`terminal_restore`.

**Per-frame scratch memory.** Widgets allocate scratch from
`context.temp_allocator`; the app calls `free_all(context.temp_allocator)`
once per frame.

---

## Layer 2 — Git Integration (`src/git/`, `package git`)

A blocking runner around the `git` executable plus **pure parsers** for its
machine-readable output. No UI, no threads: callers run it on workers.

```
src/git/
├── run.odin      init (GIT_OPTIONAL_LOCKS=0, GIT_TERMINAL_PROMPT=0, LC_ALL=C), run, repo_root
├── status.odin   porcelain v2 -z parser → Status / Entry (staged x, unstaged y)
├── diff.odin     diff_load (HEAD / untracked / show / stash), stage_path
├── log.odin      log -z --format → Commit_List
├── stash.odin    stash list → Stash_List
├── refs.odin     for-each-ref → Ref_List (local then remote branches; tags)
├── checkout.odin switch branch / detach on a tag / create a tracking branch
├── commit.odin   commit staged changes (subject + optional body)
├── remote.odin   push_current (sets upstream when missing), pull_current (ff-only / merge / rebase)
└── git_test.odin canned-output parser tests + a real temp-repo test
```

**Why the CLI, not libgit2:** see PLAN.md (lazygit, GitHub Desktop, Atom, VS
Code, Magit and tig all shell out; libgit2 lags git, lacks hooks/rebase, needs a
C dependency, and is slower for `status`). Parsed structs own one `raw` string
that every field slices into, so a load is two allocations plus the entry slice.

**Async data flow.** The UI thread never runs git:

```
event burst ──► handle_event ──► app_tick ──► spawn(Job) ──► tui.run_task worker
                                                  git run + parse + colour + index
UI thread ◄── Custom_Event{Result} ◄── post_event ◄──────────┘
handle_custom: apply_list / apply_detail (drops results whose seq is stale)
```

One screen, laid out like [lazygit](https://github.com/jesseduffield/lazygit) (which inspired it): **four lists stacked on the left** (`Panel` = Status,
Branches, Commits, Stash) and **the diff on the right** (`Panel.Detail`). Six data views
(`View_Id`) back them: Status, Local, Remote *or* Tags (the `Ref_Tab` tab inside the Branches
pane), Commits and Stashes. Every list loads at startup (Local is always loaded, because checking
out a remote branch has to know whether the local one exists); Commits is derived: `app_tick`
retargets it whenever the ref selected in Branches changes (`retarget_commits`): it resets the
view, and a sequence number drops results for a ref you already moved off.

- **Fixed heights.** `pane_constraints` gives Status, Branches and Commits equal `Fill(1)`
  shares of the left column whatever has focus, so panes never jump while you move around. Stash
  is `STASH_COLLAPSED` (3 rows: borders plus the selected stash) and grows to a third of the
  column only while the Stash pane, or the diff belonging to it, has focus; its title carries the
  stash count because a collapsed pane cannot list them.
- **Maximize (`.`).** With `state.maximized` the context pane's rect is the whole left column and
  the other three are empty rects (so painting and hit-testing skip them). It is independent of
  focus: `Tab` / `1`-`4` just move the context pane, the diff keeps working (`Enter`, `Esc`), and
  `Esc` on a list or `.` again restores the normal layout. `left_width` comes from the config.
- **What the diff shows.** `detail_view_id`: Status → the selected file's diff; Branches and
  Commits → the Commits view's selected commit (so a focused branch previews its tip); Stash →
  the stash patch. While the diff has focus it keeps showing the list it came from
  (`detail_from`).
- **Titles carry the tabs and the jump keys.** `pane_title` builds " 3 Commits · main " from the
  keymap, so a title always shows how to reach its pane. The Branches title is drawn by hand
  (`paint_refs_title`): "Branches · Tags" with the active tab highlighted, which costs no row.
  `layout_refs_title` records each label's rect so a click switches it.
- **Zoom.** `z` gives the whole content area to the diff (`state.zoom`); focusing any list leaves it.
- **Global shortcuts, one availability test.** Nearly every key works whichever pane has focus:
  commit, stage all, push, pull, the Local / Remote / Tags tabs, fold / unfold, refresh, zoom,
  maximize, and `stage` / `checkout`, which are the pane-independent forms of what `Space` does.
  Their handlers act on the view they belong to (the Status list, the Branches pane's current
  tab) and never look at focus. Only keys that mean "the selection here" (`Space`) or move focus
  depend on the pane. `action_available(state, action)` is the single place that says so:
  `apply_action` returns early when it is false and the hint bar filters by the same function, so
  what is advertised is exactly what works.

The `tui` list widget can also hold section headings: `List_Item`s with `kind = .Header` / `.Rule`
are drawn but never selectable, skipped by
`list_step` and ignored by clicks. Because rows no longer map 1:1 to source entries,
`View.src` maps row → source index (`view_src`); always go through it.

With `status_view = tree` (config) the Status list groups changes by folder
(`build_status_tree`): folders first, then files, one row per folder showing a
recursive count and whether anything below it is unstaged. Folder rows are
selectable: `View.folders[row]` holds the folder path (`view_folder`), `Space`
stages or unstages the whole folder with a `dir/` pathspec (`git add` / `git reset`
cover everything inside, untracked files included), `←`/`→` fold it
(`View.collapsed`), and the detail pane lists the files below it. `flat` keeps one
row per file. The mode is applied once at startup (`app_apply_config`).

**Keys are data, and configurable.** `KEY_INFO` lists every action with its config
name and default keys; `config_parse` reads `key.<name> = ...` lines; `keymap_build`
merges them (user keys win conflicts, problems become warnings logged at startup) into
the dispatch table, the status-bar hints and the help popup, so nothing is hard-coded
twice. The dialog tables (`CONFIRM_BINDINGS` ...) stay fixed.

**Text input.** `tui.Text_Edit` is the library's editable buffer (cursor, wrapping,
Ctrl+A/E/U/K/W, multi-line, paste) drawn with a reversed-cell cursor; the commit form is
two of them. The form is a `Modal` of kind `.Commit` that handles raw keys itself
(`handle_commit_key`), stays open while git runs, and keeps its text if the commit fails.
`c`, `P`, `p` run `Commit` / `Push` / `Pull` jobs like any other task; a second push/pull
waits for the first (`remote_busy`).

**Activity label.** Every background job is started with `run_job`, which records an
`Activity{kind, view}`; `handle_custom` removes it when the result arrives. The top border
(`paint_title_activity`, from `activity_label`) shows the highest-priority running job (user actions
beat loads) plus `+N` for the rest, at its right end; the status bar shows the last result and
the version (`GITGUD_VERSION`, injected by `release.yml`).

**Navigation model.** `1`–`4` jump to a list pane; `Tab` / `Shift+Tab` (`pane_next` /
`pane_prev`) step through the four lists and never land on the diff. `Enter` (`focus_in`) moves
inward: Status, Commits and Stash go to the diff; Branches goes to that ref's commits at the
latest one, and `Enter` again to the diff. `Esc` moves back out. `Space` is the single "act on the
selection" key (`Activate`): stage / unstage in Status, checkout in Branches; `a` stages or unstages
everything; `←`/`→` fold and unfold tree folders; `[` / `]` move between the Local / Remote / Tags tabs.

Checkout (`Space` on a ref) runs a `Checkout` job: local branch → switch, tag → `checkout --detach`,
remote branch → a confirmation `Modal` first (create a tracking branch, or switch
if the local one exists). A failed checkout opens a message modal with git's own
text; success reloads every loaded view. Modals take all keys while open (their
own binding tables) and are painted last.

`app_tick` runs after every burst: it resolves the repo root once, lazily loads
the visible lists, and requests the detail for the selected row only when its key
changed, so holding `j` costs one detail load per burst. Rows keep their selection
across reloads by key (`path|XY`, hash, full ref name).

## Layer 3 — App Wiring (`src/app/`, `package app`)

`src/main.odin` only calls `app.run()`. Files:

```
src/app/
├── app.odin            run(): logging + profiler + git init, terminal setup, main loop
├── state.odin          App_State, bindings, app_tick, event/result handlers
├── views.odin          Ref_Tab, View_Id, View (rows, selection, detail), row building
├── tasks.odin          Job / Result, spawn, git workers
├── diffcolor.odin      diff line styling
├── render.odin         Colour palette, compute_frame + render_frame, status bar
├── config.odin         Config struct, `key = value` parser for <config_dir>/config
├── logging.odin        logging_init/shutdown: file logger on <config_dir>/gitgud.log
├── keys.odin           KEY_INFO (config names, defaults), key parser, Keymap build, help hints
├── paths_posix.odin    config_dir(): $XDG_CONFIG_HOME/gitgud or ~/.config/gitgud
├── paths_windows.odin  config_dir(): %APPDATA%\gitgud
└── app_test.odin       colorizer, age formatting, selection-across-reload tests
```


`render`, `app_init` and `state_set_diff` are public so `src/bench` can render real frames
off-screen.

### Main loop contract

```
loop:
  render(state, &term.current)   // pure: state → buffer
  flush(&term)                   // effectful: buffer → stdout
  free_all(context.temp_allocator)
  ev := poll_event(&term, -1)    // blocks until input / posted event / resize
  while ev != nil:               // drain the burst, then repaint once
    handle_event(&state, ev)     // (state, event) → state'
    ev = poll_event(&term, 0)
  app_tick(&state)               // start the async loads the new state calls for
  goto loop
```

The loop never blocks in `render` or `handle_event`; slow work (git) runs in
`run_task` workers that post results back. The app only repaints after an
event, so an idle app uses no CPU and writes no bytes.

### Command palette and runtime settings

`Ctrl+P` opens a modal (`Modal_Kind.Palette`, `app/palette.odin`): a text query over a list. The list is
a *page*: the root page holds the settings entries and the runnable commands (`PALETTE_COMMANDS`, each with
its current key); choosing a setting opens a page of its values (theme, colours, status view, left width,
pull strategy, log level) or the shortcut editor. Matching shows entries whose label contains the query first
(earlier match first), then ones that only contain its letters in order.

- **Applying a setting** is `settings_apply_*` (`app/settings.odin`), saving is `config_save`
  (`app/config_write.odin`): the palette does both, so a change is live at once and survives a restart.
- **Previews.** On the theme and width pages moving the highlight applies the value without saving it;
  `palette_revert` restores the value in use when the palette is closed or the page left without choosing.
- **Theme changes are deferred.** The styles are the global `S`, which only the UI thread may write, and
  rows and diffs carry the styles they were built with. So `settings_apply_theme` only sets `state.theme`
  and `theme_dirty`; the main loop calls `settings_flush` between frames: it re-applies the theme
  (`theme_apply`, `style_generation += 1`), rebuilds every list (`view_rebuild`), recolours every diff from
  its saved text (`restyle_detail`) and pushes the new base colours / depth to the terminal. Workers never
  read `S`: a Job carries a copy (`Job.styles`) and a detail loaded under an older `style_generation` is
  recoloured when it is applied.
- **The config editor** (`config_text_edit`) rewrites only the lines of the changed settings: a setting with a
  line is changed in place (duplicates dropped), a new one is inserted below its commented default or
  appended, `remove` deletes the line (back to the default). `config_edit_file` writes a temporary file
  and renames it over the original. Tests point `App_State.config_path` at a temporary file.
- **Shortcut editor.** The next key press is captured (`Capture`), spelled with `key_spec` (the inverse of
  `key_parse`, tested to round-trip every key), and assigned by `shortcut_assign`. A key another action
  uses is taken from it and written back for that action too, so no clash is left for the next start. `quit`
  and `palette` can never end up without a key. After each change the keymap is rebuilt from
  `key_override` (a mirror of the config's `key.*` values), so hints and the `?` popup follow at once.

### Contextual keys and the lists' behaviour

- **`Space`, `d` and `y` follow the list you are looking at** (`context_pane`): `Space` stages (Status), applies
  (Stash) or checks out (Branches); `d` ("delete") discards (Status), drops a stash (Stash) or deletes a branch / tag /
  remote branch (Branches); `y` copies the hash / name / path. Each also exists as an explicit action
  (`discard`, `stash_drop`, `branch_delete`, ...) with no default key, so the palette can name exactly one operation.
  Destructive questions are *strict* (`Modal.strict`): only `y` confirms, Enter does not.
- **Stashes are addressed by commit.** `stash@{N}` is a position that shifts; `git.stash_run` first resolves the
  stash's hash to its current position, and refuses if it is gone.
- **Row filtering is a post-pass.** `rebuild_rows` builds the rows from the source as before, then `apply_filter`
  drops the rows that do not contain `View.filter`, keeping `View.src` / `folders` consistent (so selection, details and
  actions work on the filtered list). In the Status tree it opens the folders above a match.
- **History paging.** `View.limit` is how many commits were requested; `commits_want_more` asks for the next
  `COMMITS_PAGE` when the selection nears the end, until a load returns fewer than asked (`View.exhausted`).
- **Diffs of changed files** come from `git.diff_source_for(entry)`: staged, unstaged, or both under two headings
  (`DIFF_HEADING`, coloured as headers), so a file with both kinds of change shows what the commit will contain.
- **Text from the repository is displayed through `printable`**: control characters become visible symbols, so a
  hostile file or branch name cannot send escape sequences to the terminal.

### Staying in sync with the outside world

`app/watch.odin` decides *what* changed by comparing the modification times of a few files in the git directory
(`index`, `HEAD`, `logs/HEAD`, `FETCH_HEAD`, `refs/stash`, the refs directories ...) with the last look (`watch_stamp`).
*When* to look comes from the kernel where possible: `watch_linux.odin` (inotify) and `watch_kqueue.odin` (kqueue; macOS and
the BSDs) watch the git directory, the reflogs and the ref directories, and hand their descriptor to the terminal
(`tui.set_wait_fd`), so `poll_event` returns when it becomes readable (no thread; `watch_poll` drains it and runs the
stamp comparison, so lock-file noise never reloads). Windows, or a failed setup, falls back to a look every
`WATCH_INTERVAL_MS`. The terminal's focus events (mode 1004, `tui.Focus_Event`) do the rest: focus-in reloads everything,
and while the window is unfocused the loop sleeps with no timeout (`watch_timeout`), so an idle gitgud wakes up never.
The loop repaints only when something changed, so an idle app writes no bytes. A result of our own mutation re-reads the
stamp so it does not look like an outside change. Edits to working-tree files are not watched (that would need a
recursive watch); focus-in and `r` cover them.
`Root` resolves the real git directory with `git rev-parse --absolute-git-dir` (worktrees and submodules differ from
`<root>/.git`).

When the repository cannot be opened, `repo_failure_lines` explains it in the Status pane (not a repository /
git missing / other) and offers `git init`; the other lists say "No repository".

### Clipboard

`y` copies through the platform tool (`pbcopy`, `clip`, `wl-copy`, `xclip`, `xsel`) on a worker thread. Over ssh, or when
no tool works, the worker hands the text back and the UI thread sends an OSC 52 sequence (`tui.write_raw`) between frames:
a clipboard tool over ssh would fill the *remote* machine's clipboard.

### Concurrency rules

- **Workers are joined, never detached.** `tui.run_task` keeps every worker thread in a pool
  (reaping finished ones as new tasks start). The `Thread` structs and task records always use the
  plain heap allocator, never the caller's: a self-cleaning thread would free its own struct through
  the caller's allocator after its work finished, i.e. possibly after that allocator (the debug tracking
  allocator) was destroyed. `tui.tasks_wait()` joins them all.
- **Orderly shutdown.** `app.run` defers `shutdown_tasks`, which runs before the state, the terminal
  doorbell and the allocator are torn down: it restores the terminal, waits for running git
  commands (printing "waiting for N running git operations" if there are any), and frees the results
  they posted. Quitting during a slow push therefore waits for it; there is no orphaned or half-finished
  operation and no leak report.
- **One repository mutation at a time.** `run_job` refuses a Stage, Checkout, Commit, Push or Pull while
  another is running (`state.mutating`; "Busy: still pushing, try again in a moment"), and the guard is
  released in `handle_custom` for every outcome. Besides avoiding races on the index and working tree,
  this stops a second keypress from acting on a status that is already out of date (a double `Space`
  would otherwise stage and then misjudge and unstage). Loads only read and run freely.
- **Paths are literal.** `git.run` always passes `--literal-pathspecs`, so a file called `a*.txt` or
  `[x].txt` is that file, not a pattern that stages or unstages its neighbours.
- **Renames are two paths.** A staged rename is a deletion of the old path plus an addition of the new
  one, so unstaging passes both (`rename_sources`, `folder_rename_sources`); passing only the new path
  leaves the deletion staged.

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
| idle (no changes), 80x24 | 6.5 µs | 1.5 µs |
| scrolling, 80x24, 1k-line diff | 8 µs | 3.4 µs |
| scrolling, 80x24, 100k-line diff | **8 µs** | 3.4 µs |
| scrolling, 400x120, 100k-line diff | 40 µs | 53 µs |

Render cost is independent of diff length: before the line index it was
935 µs at 100k lines (`paragraph_line_count` ~70 %, `paragraph_render` skip-scan
~17 %). The one-time `paragraph_index` cost is paid at load.

## Phase 3 — Performance Strategies

| Problem | Strategy |
|---------|----------|
| Redundant git re-queries | Per-OS watcher on the worktree and `.git/` (`inotify` / `kqueue` / `ReadDirectoryChangesW`) — only refresh when files change |
| Blocking git ops (fetch, push) | **Done:** `git_spawn` → `tui.run_task` worker → `Custom_Event` result; UI shows a busy indicator |
| Large diffs (10k+ lines) | **Done:** `paragraph_index` built once; render touches only visible rows; scroll is `int` |
| Idle redraws | **Done:** loop blocks in `poll_event(-1)`; repaint only after events |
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
    └── git

git/
    └── core:os (process_exec), core:strings, core:strconv   (+ the `git` executable at runtime)

tui/
    ├── prof (no-op unless -define:PROFILE=true)
    ├── base:runtime, core:os, core:strings, core:sync, core:thread, core:log
    ├── core:unicode, core:unicode/utf8
    ├── core:sys/posix + libc ioctl   (posix backend only)
    └── core:sys/windows, core:unicode/utf16   (windows backend only)

prof/
    └── core:prof/spall, core:sync
```
