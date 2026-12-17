# gitgud

A fast, keyboard-driven git client for the terminal, written in [Odin](https://odin-lang.org/).

<p align="center">
  <img src="screenshots/overview.png" alt="gitgud: changed files, branches, commits and stashes on the left, the diff of the selected file on the right" width="900">
</p>

Everything is one screen: your **Status**, **Branches** (Local / Remote / Tags), **Commits** and **Stash** on the
left, and the diff of whatever is selected on the right.

## Why gitgud

- **Fast.** One native binary with no runtime; it redraws only when something happens and sits at 0% CPU when idle.
- **Keyboard first.** Number keys jump between panes, `?` lists every key, and every shortcut can be rebound.
- **It is your git.** gitgud runs the `git` you already have, so hooks, signing, credential helpers and config all behave as usual.
- **Safe by default.** Anything destructive (discarding changes, dropping a stash, deleting a branch) asks first.
- **Configurable.** `Ctrl+P` opens a command palette to run any command and change the theme, layout and shortcuts live.
- **22 themes**, from your own terminal colours to Catppuccin, Gruvbox, Nord and more.

## Where to next

- [Installation](installation.md): download a release or build from source.
- [Getting Started](getting-started.md): your first commit, branches, stashes and the keys you will use every day.
- [Configuration](configuration.md): the config file, every setting, themes and key bindings.
- [Screenshots](screenshots.md): the command palette, themes and more.
- [Development](development.md): build, test and contribute.

The screen layout and much of the interaction model are inspired by
[lazygit](https://github.com/jesseduffield/lazygit); the speed goals come from [gitui](https://github.com/gitui-org/gitui).
