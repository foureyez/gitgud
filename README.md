# gitgud

A fast, keyboard-driven git TUI written in [Odin](https://odin-lang.org/).

<p align="center">
  <img src="docs/screenshots/overview.png" alt="gitgud: changed files, branches, commits and stashes on the left, the diff of the selected file on the right" width="900">
</p>

**Documentation: <https://foureyez.github.io/gitgud/>**

## Features

- One screen: Status, Branches (Local / Remote / Tags), Commits and Stash on the left, the diff on the right.
- Stage, commit, amend, push, pull, fetch, stash, create and delete branches, discard changes, all from the keyboard.
- Runs your own `git`, so hooks, signing and credential helpers work as usual. Destructive actions ask first.
- Command palette (`Ctrl+P`) to run any command and change settings, themes and shortcuts live.
- 22 colour themes, and every shortcut can be rebound.

## Install

Download the archive for your system from the [Releases](https://github.com/foureyez/gitgud/releases) page
(Linux x86-64, macOS Apple silicon, Windows x86-64), then put the `gitgud` binary on your `PATH`:

```bash
tar -xzf gitgud-*-macos-arm64.tar.gz
sudo install -m 755 gitgud-*-macos-arm64/gitgud /usr/local/bin/gitgud
```

Or build it with [Odin](https://odin-lang.org/): `bash build.sh release` (`build.bat release` on Windows).
You need `git` on your `PATH` and a UTF-8 terminal of at least 80×24.
More detail, including checksums and macOS notes, is in the [installation guide](https://foureyez.github.io/gitgud/installation.html).

## Usage

Run `gitgud` inside a git repository.

| Key | Action |
|---|---|
| `?` | Show every key |
| `Ctrl+P` | Command palette (commands and settings) |
| `1` – `4` | Jump to Status, Branches, Commits, Stash |
| `j` / `k` | Move down / up |
| `Space` | Stage / unstage a file, or check out a branch |
| `c` | Commit |
| `P` / `p` | Push / pull |
| `q` | Quit |

The [getting started guide](https://foureyez.github.io/gitgud/getting-started.html) walks through a first commit,
branches, stashes and filtering, and the [configuration guide](https://foureyez.github.io/gitgud/configuration.html)
lists every setting, theme and key binding.

## Development

```bash
bash build.sh             # debug build -> ./build/gitgud (reports memory leaks on exit)
odin test src/tui         # unit tests; also src/git and src/app
mdbook serve --open       # preview the documentation (docs/)
```

See [ARCHITECTURE.md](ARCHITECTURE.md), [PLAN.md](PLAN.md) and the
[development guide](https://foureyez.github.io/gitgud/development.html).

## Acknowledgements

The layout and interaction model are inspired by [lazygit](https://github.com/jesseduffield/lazygit);
the speed goals come from [gitui](https://github.com/gitui-org/gitui).
