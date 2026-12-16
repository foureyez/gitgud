# gitgud

A fast, keyboard-driven git TUI client written in [Odin](https://odin-lang.org/).

The screen layout and much of the interaction model (stacked lists on the left, the diff on the
right, tabs inside the Branches pane, number keys to jump between panes) are **inspired by [lazygit](https://github.com/jesseduffield/lazygit)**.
the speed goals come from [gitui](https://github.com/gitui-org/gitui). 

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

These are the defaults; **every key is configurable** (see below).

| Key         | Action                      |
|-------------|-----------------------------|
| `1` – `4`   | Focus the Status / Branches / Commits / Stash pane (the number is shown in each title) |
| `Tab` / `Shift+Tab` | Focus the next / previous list pane (never the diff) |
| `Enter`     | Move focus inward: any list → the diff on the right; Branches → that branch's commits (latest first), then `Enter` again → the diff |
| `Esc`       | Move focus back out         |
| `j` / `↓`, `k` / `↑` | Move down / up in the focused pane (scrolls the diff when it has focus) |
| `PgUp` / `PgDn`, `g` / `G` | Page, top / bottom |
| `Space`     | The action: Status — stage / unstage the selection (a folder in tree view stages everything inside it); Branches — switch to a local branch, check out a tag (detached), or create a tracking branch from a remote one (asks first) |
| `a`         | Status: stage everything, or unstage everything when it is all staged |
| `←` / `→`   | Status (tree view): fold / unfold the selected folder |
| `c`         | Status: commit the staged changes (opens the commit form) |
| `P` / `p`   | Branches / Commits: push / pull the checked-out branch |
| `[` / `]`   | Branches: previous / next tab (Local, Remote, Tags) |
| `.`         | Maximize the focused list: it takes the whole left column; `Tab` / `1`–`4` then switch lists and keep them maximized; `.` or `Esc` restores |
| `z`         | Toggle the full-screen diff |
| `r`         | Reload every list (runs git in the background) |
| `?`         | Keybinding help (scrolls with `j`/`k`) |
| `Ctrl+Z`    | Suspend to the shell        |
| `q` / `Ctrl+C` | Quit                     |

The screen is one view, laid out like lazygit: four lists stacked on the left (**1 Status**,
**2 Branches**, **3 Commits**, **4 Stash**) and the diff on the right. Status, Branches and
Commits keep a fixed share of the column whatever has focus; Stash is a single line (its title
shows the count, e.g. `4 Stash · 3`) and grows while it is focused. `.` gives the focused list the
whole column, which is handy for long lists. The diff shows whatever the focused list
has selected: a changed file, a branch's latest commit, a commit, or a stash. The Commits pane
lists the commits of the branch or tag selected in Branches. The Branches pane has three tabs,
**Local**, **Remote** and **Tags**, shown in its title like lazygit does; `[`/`]` or a click on a
tab name switches between them. Only keys that apply to the
focused pane appear in the bottom bar.

**Commit form** (`c`): type the subject, `Tab` to the description, `Enter` commits,
`Alt+Enter` inserts a newline in the description, `Esc` cancels. A failure (hook output,
missing identity) is shown in the form and your text is kept.

**Push / pull**: `P` pushes the checked-out branch (a branch without an upstream is
published to `origin`, or the only remote, and set to track it). `p` pulls with
`pull_strategy` (default `ff-only`: it never creates merges). Failures open a dialog with
git's own message. ssh runs with `BatchMode` so it can never ask for a passphrase on the
TUI's terminal; use an agent or a credential helper.

Mouse: click a pane or row to focus it (or a label in the Branches title to switch tabs), wheel scrolls the pane under the cursor.

**Status bar**: key hints on the left; on the right, what the app is busy with
(`⟳ Pushing…`, `⟳ Loading changes… +1` when several jobs run) or else the last result,
then the version. Release builds show the tag; local builds show `v0.1.0-dev`
(`GITGUD_VERSION=v1.2.3 bash build.sh release` to set it).

### Configuring keys

In `~/.config/gitgud/config` (`%APPDATA%\gitgud\config` on Windows), one line per action:

```
key.down   = n, ctrl+n
key.up     = e
key.commit = ctrl+k
key.push   = ctrl+p
key.pull   = none        # unbind
```

A key is a character (`j`, `G`, `?`) or a name (`space enter esc tab backtab backspace
delete insert up down left right pgup pgdn home end f1`–`f12 comma plus`), optionally
with `ctrl+`, `alt+` or `shift+`. Actions: `quit pane_1 pane_2 pane_3 pane_4 pane_next pane_prev zoom maximize focus_in focus_out refs_prev refs_next up down page_up
page_down top bottom refresh stage_all activate fold unfold commit push pull suspend
help`. A key you set wins over another action's default; invalid entries are
ignored and reported in `gitgud.log`. The generated default config lists every action with
its default key. Existing config files are not rewritten: copy lines from that list, or
delete the file to regenerate it. The text dialogs (commit form, confirmations) keep fixed keys.

## Themes

gitgud ships with 20 colour themes. Pick one in the config file (`~/.config/gitgud/config`):

```
theme = catppuccin-mocha
colors = auto
```

| Theme | Variants |
|---|---|
| `default` | your terminal's own 16 colours (the default; no background is painted) |
| Catppuccin | `catppuccin-mocha`, `catppuccin-macchiato`, `catppuccin-frappe`, `catppuccin-latte` (light) |
| Dracula | `dracula` |
| Nord | `nord` |
| Gruvbox | `gruvbox-dark`, `gruvbox-light` |
| Tokyo Night | `tokyo-night` |
| Solarized | `solarized-dark`, `solarized-light` |
| One Dark | `one-dark` |
| Monokai | `monokai` |
| Rosé Pine | `rose-pine`, `rose-pine-moon`, `rose-pine-dawn` (light) |
| Kanagawa | `kanagawa` |
| Everforest | `everforest-dark`, `everforest-light` |

Run `gitgud --themes` to see every theme with a swatch of its colours. Names are
case-insensitive and `_` / spaces count as dashes; short names such as `catppuccin`, `gruvbox`,
`solarized`, `tokyonight`, `onedark`, `rosepine` and `everforest` pick the usual variant. An
unknown name keeps the default theme and logs the list of valid names to `gitgud.log`. Changes
apply on the next start.

The named themes use exact RGB colours and paint their own background; `default` keeps your
terminal's palette (and its transparency, if any).

**Colour depth.** `colors = auto` detects what the terminal can show: `COLORTERM=truecolor`
means 24-bit, a `TERM` ending in `256color` means 256 colours, anything else 16. On terminals
without true colour (macOS Terminal.app, tmux without `COLORTERM`) the RGB values are mapped
to the nearest 256- or 16-colour value, so every theme still works, just less precisely. If
detection guesses wrong, force it with `colors = truecolor`, `256` or `16`.

The palettes are the published colours of each theme, checked against their official sources;
see [Inspiration](#inspiration) for the projects they come from.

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
        ├── style.odin     Color (16 ANSI or RGB) + Style, hex parsing, 256 / 16-colour fallback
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

- `config` — `key = value` settings; `status_view = tree|flat` (Status pane as a folder tree or a flat list, default `tree`), `left_width = 38` (percent of the screen for the four lists), `theme = default` and `colors = auto|truecolor|256|16` (see [Themes](#themes)), `pull_strategy = ff-only|merge|rebase`, `key.<action> = ...` (see above), `log_level = off|debug|info|warn|error`,
  `log_max_size` (bytes) rotates the log to `gitgud.log.1..3` when exceeded
- `gitgud.log` — log output, appended across runs (never touches the screen)

## Roadmap

| Phase | Goal | Status |
|-------|------|--------|
| **1** | Stable TUI library with all core widgets | ✅ Complete |
| **2** | Git integration via the git CLI, async (status, diff, branches, tags, log, stash, stage/unstage, commit, push, pull, checkout) | ✅ Complete |
| **3** | Performance — async git ops, inotify refresh, arena allocators | 🔲 Planned |

## Inspiration

- [lazygit](https://github.com/jesseduffield/lazygit) — the single-screen layout, the Local / Remote /
  Tags tabs in the Branches pane, number keys for panes and the commit / stash / branch workflow.
- [gitui](https://github.com/gitui-org/gitui) — the goal of a fast, dependency-light native git TUI.
- The colour themes are the published palettes of [Catppuccin](https://catppuccin.com),
  [Dracula](https://draculatheme.com), [Nord](https://www.nordtheme.com),
  [Gruvbox](https://github.com/morhetz/gruvbox), [Tokyo Night](https://github.com/folke/tokyonight.nvim),
  [Solarized](https://ethanschoonover.com/solarized), [One Dark](https://github.com/joshdick/onedark.vim),
  Monokai, [Rosé Pine](https://rosepinetheme.com), [Kanagawa](https://github.com/rebelot/kanagawa.nvim) and
  [Everforest](https://github.com/sainnhe/everforest); all belong to their authors.
