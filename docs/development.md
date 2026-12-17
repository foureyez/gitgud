# Development

## Build and test

```bash
bash build.sh                # debug build -> ./build/gitgud  (reports memory leaks on exit)
bash build.sh release        # optimised (-o:speed)
bash build.sh profile        # optimised + Spall tracing (see Profiling)
bash build.sh bench          # headless frame benchmark
odin test src/tui            # unit tests; also src/git and src/app
```

On Windows use `build.bat` with the same modes. See [ARCHITECTURE.md](https://github.com/foureyez/gitgud/blob/main/ARCHITECTURE.md) for how the
code is organised and [PLAN.md](https://github.com/foureyez/gitgud/blob/main/PLAN.md) for the roadmap.

## Screenshots

There are only a few pictures: the overview, the command palette and one per theme. They are real captures:
`tools/screenshots.py` builds a small demo repository, runs gitgud in a pseudo-terminal, feeds it keys and mirrors
the output into a private [Ghostty](https://ghostty.org) window, which it captures with `screencapture` and puts
in a window frame. It needs macOS, Ghostty in `/Applications` and Screen Recording permission for the terminal you
run it from. It does not touch your own Ghostty windows or settings, but it opens a window per picture, so leave the
screen alone while it runs (a tiling window manager may resize the window; the tool crops to the terminal grid).
After a visible UI change, refresh the pictures with:

```bash
python3 -m venv /tmp/shotenv && /tmp/shotenv/bin/pip install pillow pyte pyobjc-framework-Quartz
bash build.sh release
/tmp/shotenv/bin/python tools/screenshots.py                  # everything, into docs/screenshots/
/tmp/shotenv/bin/python tools/screenshots.py --only palette   # one scene
/tmp/shotenv/bin/python tools/screenshots.py --only none --themes nord,dracula   # just some themes
```

## Documentation site

These pages are an [mdBook](https://rust-lang.github.io/mdBook/) in `docs/` (table of contents in `docs/SUMMARY.md`,
settings in `book.toml`). Preview with `mdbook serve --open`; `mdbook build` writes the site to `build/site`.
Pushes to `main` that touch `docs/` are built and published to GitHub Pages by
[docs.yml](https://github.com/foureyez/gitgud/blob/main/.github/workflows/docs.yml). Enable it once under
*Settings → Pages → Source: GitHub Actions*.

## CI & releases

- **Pull requests / `main`** ([ci.yml](https://github.com/foureyez/gitgud/blob/main/.github/workflows/ci.yml)): the Linux runner runs the unit tests,
  compile-checks the Linux / macOS / Windows targets, and builds.
- **Releases** ([release.yml](https://github.com/foureyez/gitgud/blob/main/.github/workflows/release.yml)):
  1. `git tag v0.0.1-preview && git push origin v0.0.1-preview`: tests and release builds run natively on Linux, macOS and
     Windows, and a **draft** release is created with the archives and `SHA256SUMS`. The tag becomes the
     version shown in the status bar.
  2. Publish when ready: *Actions → Release → Run workflow* with the tag (or click *Publish* on the
     draft). Tags with a `-` suffix (`v0.2.0-rc.1`) become pre-releases.

## Project Structure

```
gitgud/
├── PLAN.md            # Full implementation roadmap (Phases 1 – 3)
├── ARCHITECTURE.md    # System design, data-flow, dependency graph
├── build.sh / build.bat  # Build: debug | release | profile | bench
├── tools/spall_summary.py # Text summary of a Spall trace
├── tools/screenshots.py   # Generates docs/screenshots/ from the real app
├── docs/                  # This documentation (mdBook) and its pictures in docs/screenshots/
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
