# gitgud

A fast, keyboard-driven git TUI client written in [Odin](https://odin-lang.org/).

The screen layout and much of the interaction model (stacked lists on the left, the diff on the
right, tabs inside the Branches pane, number keys to jump between panes) are **inspired by [lazygit](https://github.com/jesseduffield/lazygit)**.
The speed goals come from [gitui](https://github.com/gitui-org/gitui).

## Contents

- [Screenshots](#screenshots)
- [Installation](#installation)
- [Getting Started](#getting-started)
- [Configuration](#configuration)
- [Development](#development)
- [Roadmap](#roadmap) · [Inspiration](#inspiration)

## Screenshots

<p align="center">
  <img src="docs/screenshots/overview.png" alt="gitgud: changed files, branches, commits and stashes on the left, the diff of the selected file on the right" width="900">
</p>

Everything is one screen: your **Status**, **Branches** (Local / Remote / Tags), **Commits** and **Stash** on the
left, and the diff of whatever is selected on the right.

### Command palette

Press `Ctrl+P` to run any command or change any setting (theme, colours, layout, pull strategy,
shortcuts) without leaving gitgud. Changes apply immediately and are saved to your config file.

<table>
<tr>
<td width="50%"><a href="docs/screenshots/palette.png"><img src="docs/screenshots/palette.png" alt="The command palette listing settings and commands"></a><br><sub>Every command and setting, filtered as you type.</sub></td>
<td width="50%"><a href="docs/screenshots/palette-themes.png"><img src="docs/screenshots/palette-themes.png" alt="The theme page of the palette previewing a light theme"></a><br><sub>Themes preview live as you move through them.</sub></td>
</tr>
<tr>
<td width="50%"><a href="docs/screenshots/palette-shortcuts.png"><img src="docs/screenshots/palette-shortcuts.png" alt="The keyboard shortcuts page of the palette"></a><br><sub>Find a shortcut, then press the key you want.</sub></td>
<td width="50%"><a href="docs/screenshots/palette-capture.png"><img src="docs/screenshots/palette-capture.png" alt="The palette waiting for a new key"></a><br><sub>The next key you press becomes the shortcut.</sub></td>
</tr>
</table>

### Themes

22 built-in themes, chosen with `theme = <name>` or from the palette. A few of them:

<table>
<tr><td align="center"><a href="docs/screenshots/themes/catppuccin-mocha.png"><img src="docs/screenshots/themes/catppuccin-mocha.png" width="330" alt="gitgud with the catppuccin-mocha theme"></a><br><sub><code>catppuccin-mocha</code></sub></td><td align="center"><a href="docs/screenshots/themes/dracula.png"><img src="docs/screenshots/themes/dracula.png" width="330" alt="gitgud with the dracula theme"></a><br><sub><code>dracula</code></sub></td><td align="center"><a href="docs/screenshots/themes/gruvbox-dark.png"><img src="docs/screenshots/themes/gruvbox-dark.png" width="330" alt="gitgud with the gruvbox-dark theme"></a><br><sub><code>gruvbox-dark</code></sub></td></tr>
<tr><td align="center"><a href="docs/screenshots/themes/tokyo-night.png"><img src="docs/screenshots/themes/tokyo-night.png" width="330" alt="gitgud with the tokyo-night theme"></a><br><sub><code>tokyo-night</code></sub></td><td align="center"><a href="docs/screenshots/themes/nord.png"><img src="docs/screenshots/themes/nord.png" width="330" alt="gitgud with the nord theme"></a><br><sub><code>nord</code></sub></td><td align="center"><a href="docs/screenshots/themes/solarized-light.png"><img src="docs/screenshots/themes/solarized-light.png" width="330" alt="gitgud with the solarized-light theme"></a><br><sub><code>solarized-light</code></sub></td></tr>
</table>

<details>
<summary>All 22 themes</summary>

<table>
<tr><td align="center"><a href="docs/screenshots/themes/default.png"><img src="docs/screenshots/themes/default.png" width="240" alt="gitgud with the default theme"></a><br><sub><code>default</code></sub></td><td align="center"><a href="docs/screenshots/themes/catppuccin-mocha.png"><img src="docs/screenshots/themes/catppuccin-mocha.png" width="240" alt="gitgud with the catppuccin-mocha theme"></a><br><sub><code>catppuccin-mocha</code></sub></td><td align="center"><a href="docs/screenshots/themes/catppuccin-macchiato.png"><img src="docs/screenshots/themes/catppuccin-macchiato.png" width="240" alt="gitgud with the catppuccin-macchiato theme"></a><br><sub><code>catppuccin-macchiato</code></sub></td><td align="center"><a href="docs/screenshots/themes/catppuccin-frappe.png"><img src="docs/screenshots/themes/catppuccin-frappe.png" width="240" alt="gitgud with the catppuccin-frappe theme"></a><br><sub><code>catppuccin-frappe</code></sub></td></tr>
<tr><td align="center"><a href="docs/screenshots/themes/catppuccin-latte.png"><img src="docs/screenshots/themes/catppuccin-latte.png" width="240" alt="gitgud with the catppuccin-latte theme"></a><br><sub><code>catppuccin-latte</code></sub></td><td align="center"><a href="docs/screenshots/themes/dracula.png"><img src="docs/screenshots/themes/dracula.png" width="240" alt="gitgud with the dracula theme"></a><br><sub><code>dracula</code></sub></td><td align="center"><a href="docs/screenshots/themes/nord.png"><img src="docs/screenshots/themes/nord.png" width="240" alt="gitgud with the nord theme"></a><br><sub><code>nord</code></sub></td><td align="center"><a href="docs/screenshots/themes/gruvbox-dark.png"><img src="docs/screenshots/themes/gruvbox-dark.png" width="240" alt="gitgud with the gruvbox-dark theme"></a><br><sub><code>gruvbox-dark</code></sub></td></tr>
<tr><td align="center"><a href="docs/screenshots/themes/gruvbox-dark-hard.png"><img src="docs/screenshots/themes/gruvbox-dark-hard.png" width="240" alt="gitgud with the gruvbox-dark-hard theme"></a><br><sub><code>gruvbox-dark-hard</code></sub></td><td align="center"><a href="docs/screenshots/themes/gruvbox-light.png"><img src="docs/screenshots/themes/gruvbox-light.png" width="240" alt="gitgud with the gruvbox-light theme"></a><br><sub><code>gruvbox-light</code></sub></td><td align="center"><a href="docs/screenshots/themes/gruvbox-light-hard.png"><img src="docs/screenshots/themes/gruvbox-light-hard.png" width="240" alt="gitgud with the gruvbox-light-hard theme"></a><br><sub><code>gruvbox-light-hard</code></sub></td><td align="center"><a href="docs/screenshots/themes/tokyo-night.png"><img src="docs/screenshots/themes/tokyo-night.png" width="240" alt="gitgud with the tokyo-night theme"></a><br><sub><code>tokyo-night</code></sub></td></tr>
<tr><td align="center"><a href="docs/screenshots/themes/solarized-dark.png"><img src="docs/screenshots/themes/solarized-dark.png" width="240" alt="gitgud with the solarized-dark theme"></a><br><sub><code>solarized-dark</code></sub></td><td align="center"><a href="docs/screenshots/themes/solarized-light.png"><img src="docs/screenshots/themes/solarized-light.png" width="240" alt="gitgud with the solarized-light theme"></a><br><sub><code>solarized-light</code></sub></td><td align="center"><a href="docs/screenshots/themes/one-dark.png"><img src="docs/screenshots/themes/one-dark.png" width="240" alt="gitgud with the one-dark theme"></a><br><sub><code>one-dark</code></sub></td><td align="center"><a href="docs/screenshots/themes/monokai.png"><img src="docs/screenshots/themes/monokai.png" width="240" alt="gitgud with the monokai theme"></a><br><sub><code>monokai</code></sub></td></tr>
<tr><td align="center"><a href="docs/screenshots/themes/rose-pine.png"><img src="docs/screenshots/themes/rose-pine.png" width="240" alt="gitgud with the rose-pine theme"></a><br><sub><code>rose-pine</code></sub></td><td align="center"><a href="docs/screenshots/themes/rose-pine-moon.png"><img src="docs/screenshots/themes/rose-pine-moon.png" width="240" alt="gitgud with the rose-pine-moon theme"></a><br><sub><code>rose-pine-moon</code></sub></td><td align="center"><a href="docs/screenshots/themes/rose-pine-dawn.png"><img src="docs/screenshots/themes/rose-pine-dawn.png" width="240" alt="gitgud with the rose-pine-dawn theme"></a><br><sub><code>rose-pine-dawn</code></sub></td><td align="center"><a href="docs/screenshots/themes/kanagawa.png"><img src="docs/screenshots/themes/kanagawa.png" width="240" alt="gitgud with the kanagawa theme"></a><br><sub><code>kanagawa</code></sub></td></tr>
<tr><td align="center"><a href="docs/screenshots/themes/everforest-dark.png"><img src="docs/screenshots/themes/everforest-dark.png" width="240" alt="gitgud with the everforest-dark theme"></a><br><sub><code>everforest-dark</code></sub></td><td align="center"><a href="docs/screenshots/themes/everforest-light.png"><img src="docs/screenshots/themes/everforest-light.png" width="240" alt="gitgud with the everforest-light theme"></a><br><sub><code>everforest-light</code></sub></td></tr>
</table>

</details>

### More

<table>
<tr>
<td width="50%"><a href="docs/screenshots/branches.png"><img src="docs/screenshots/branches.png" alt="The Branches pane on its Remote tab"></a><br><sub>Branches with Local / Remote / Tags tabs; <code>↑1 ↓1</code> is how far a branch is from its upstream.</sub></td>
<td width="50%"><a href="docs/screenshots/commit-form.png"><img src="docs/screenshots/commit-form.png" alt="The commit form"></a><br><sub>The commit form: subject and description.</sub></td>
</tr>
<tr>
<td width="50%"><a href="docs/screenshots/maximized.png"><img src="docs/screenshots/maximized.png" alt="The Commits list maximized"></a><br><sub><code>.</code> maximizes the focused list.</sub></td>
<td width="50%"><a href="docs/screenshots/help.png"><img src="docs/screenshots/help.png" alt="The keybinding help popup"></a><br><sub><code>?</code> lists every key.</sub></td>
</tr>
<tr>
<td width="50%"><a href="docs/screenshots/discard.png"><img src="docs/screenshots/discard.png" alt="Confirming the discard of a folder's changes"></a><br><sub><code>d</code> discards a file's or folder's changes, after asking.</sub></td>
<td width="50%"><a href="docs/screenshots/zoom.png"><img src="docs/screenshots/zoom.png" alt="The diff zoomed to full screen"></a><br><sub><code>z</code> zooms the diff to full screen.</sub></td>
</tr>
<tr>
<td width="50%"><a href="docs/screenshots/new-branch.png"><img src="docs/screenshots/new-branch.png" alt="The new branch dialog"></a><br><sub><code>n</code> starts a branch from the selected one.</sub></td>
<td width="50%"><a href="docs/screenshots/amend.png"><img src="docs/screenshots/amend.png" alt="Amending the last commit"></a><br><sub><code>A</code> amends the last commit, warning if it is already pushed.</sub></td>
</tr>
</table>

<sub>The pictures are generated from the real app by [`tools/screenshots.py`](tools/screenshots.py) (see [Development](#development)).</sub>

## Installation

### Requirements

- **git** on your `PATH`. gitgud runs the `git` executable for everything, so it behaves exactly like
  your own git (hooks, signing, credential helpers, config). A recent git is recommended (2.20+); the
  oldest it can work with is 2.11, which introduced `status --porcelain=v2`.
- A terminal with **UTF-8** and at least **80×24** cells. True colour is optional: without it the themes
  fall back to 256 or 16 colours (see [Colour depth](#colour-depth)). Mouse support is optional too.
- Linux, macOS or Windows 10+ (Windows Terminal recommended). macOS and Linux are what gitgud is developed
  and tested on; the Windows build compiles and is released, but its runtime behaviour has not been
  tested on real machines yet, so reports are welcome.

### Download a release

Every release has one archive per platform plus a `SHA256SUMS` file:

| Platform | Archive |
|---|---|
| Linux (x86-64) | `gitgud-<version>-linux-amd64.tar.gz` |
| macOS (Apple silicon) | `gitgud-<version>-macos-arm64.tar.gz` |
| Windows (x86-64) | `gitgud-<version>-windows-amd64.zip` |

Download the one for your system from the project's **Releases** page, then:

```bash
# Linux / macOS
tar -xzf gitgud-v0.0.1-preview-macos-arm64.tar.gz
sudo install -m 755 gitgud-v0.0.1-preview-macos-arm64/gitgud /usr/local/bin/gitgud
# no root access? use ~/.local/bin (make sure it is on your PATH)
mkdir -p ~/.local/bin && install -m 755 gitgud-v0.0.1-preview-macos-arm64/gitgud ~/.local/bin/gitgud
```

```powershell
# Windows (PowerShell): unzip, then put gitgud.exe in a folder on your PATH
Expand-Archive gitgud-v0.0.1-preview-windows-amd64.zip -DestinationPath .
New-Item -ItemType Directory -Force $env:USERPROFILE\bin | Out-Null
Move-Item gitgud-v0.0.1-preview-windows-amd64\gitgud.exe $env:USERPROFILE\bin\
```

To verify the download, compare the checksum of the archive (`shasum -a 256 <archive>` on macOS,
`sha256sum <archive>` on Linux, `Get-FileHash <archive>` in PowerShell) with its line in `SHA256SUMS`.

> **macOS:** the binary is not code-signed. If Gatekeeper blocks a browser-downloaded copy, clear the
> quarantine flag once: `xattr -d com.apple.quarantine /usr/local/bin/gitgud`.

### Build from source

You need [Odin](https://odin-lang.org/) (the version CI uses is pinned in
[`.github/actions/setup-odin`](.github/actions/setup-odin/action.yml); a current `dev-` nightly works).

```bash
git clone <repository-url> gitgud && cd gitgud
bash build.sh release            # Linux / macOS  ->  ./build/gitgud
build.bat release                # Windows        ->  build\gitgud.exe

sudo install -m 755 build/gitgud /usr/local/bin/gitgud     # optional: put it on your PATH
```

`ODIN=/path/to/odin bash build.sh release` selects an Odin that is not on your `PATH`, and
`GITGUD_VERSION=v1.2.3 bash build.sh release` sets the version shown in the status bar
(local builds show `v0.0.1-preview`).

### Check the installation

```bash
gitgud --version       # prints the version
gitgud --themes        # lists the colour themes with colour swatches
gitgud --help
```

The first time it runs, gitgud creates its [config directory](#where-the-config-file-lives)
with a default `config` file and a `gitgud.log`. To uninstall, delete the binary and that directory.

## Getting Started

### Open a repository

Run `gitgud` from anywhere inside a git working tree (it finds the repository root itself):

```bash
cd ~/code/my-project
gitgud
```

Outside a repository it shows git's error in the status bar and keeps running, so you can `cd`
and restart. Quit with `q` (or `Ctrl+C`). Press `?` at any time for the list of keys.

### The screen

```
╭  gitgud  main *  ────────────────────────────────────────────────────────────────╮
│┏  1 Status  ━━━━━━━━━━━━━━━━━┓┌  Diff  ─────────────────────────────────────────┐│
│┃▶  M a.txt                   ┃│diff --git a/a.txt b/a.txt                       ││
│┃  ?? untracked.txt           ┃│index f384549..484e254 100644                    ││
│┃                             ┃│--- a/a.txt                                      ││
│┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┛│+++ b/a.txt                                      ││
│┌  2 Local · Remote · Tags ───┐│@@ -2,3 +2,4 @@ one                              ││
││    hotfix                   ││ two                                             ││
││    feature/login            ││ three                                           ││
││▶ * main                     ││ four                                            ││
│└─────────────────────────────┘│+more                                            ││
│┌  3 Commits · main  ─────────┐│                                                 ││
││▶ 7dba93a 3h   commit number…││                                                 ││
││  8c65b43 3h   commit number…││                                                 ││
││  cb88796 3h   commit number…││                                                 ││
││  bf44bab 3h   commit number…││                                                 ││
│└─────────────────────────────┘│                                                 ││
│┌  4 Stash · 3  ──────────────┐│                                                 ││
││▶ stash@{0} 2h   WIP on main…││                                                 ││
│└─────────────────────────────┘└─────────────────────────────────────────────────┘│
│ ? help  q quit  1-4 pane  j/k move  Enter open  Space stage  a stage  v0.0.1-preview │
╰──────────────────────────────────────────────────────────────────────────────────╯
```

| Pane | Key | Shows |
|---|---|---|
| **Status** | `1` | Changed files, as a folder tree (or a flat list). `XY` shows staged / unstaged state like `git status`. |
| **Branches** | `2` | Tabs for **Local** branches, **Remote** branches and **Tags** (switch with `[` and `]`). The checked-out branch is marked `*`. Next to a branch, `↑2` means 2 commits to push, `↓1` means 1 to pull (both can show: `↑2 ↓1`), and `gone` means its upstream branch was deleted. The title bar shows the same for the current branch. |
| **Commits** | `3` | The history of whatever is selected in Branches. |
| **Stash** | `4` | Your stashes. It is one line tall (the title shows the count) and grows while focused. |
| **Diff** | `Enter` | Always on the right: the change, commit or stash selected in the focused list. |

The focused pane has a thick border. The bottom bar shows only keys that do something right now, then,
on the right, what gitgud is busy with and its version. gitgud never blocks: every git command runs
in the background, so you can keep moving while a push or a slow `status` runs.

### Your first commit

1. **See what changed.** You start in the Status pane. `j` / `k` (or the arrow keys) move through the
   files and the diff on the right follows the selection.
2. **Stage.** `Space` stages the selected file, or unstages it if it is already staged. On a folder
   (tree view) it stages everything inside. `a` stages everything, or unstages everything when it is
   all staged already.
3. **Commit.** Press `c`. Type the subject, `Tab` to the description, `Enter` to commit (`Alt+Enter`
   adds a line break in the description, `Esc` cancels). If a hook rejects the commit, its output is
   shown in the form and your text is kept.
4. **Push.** `P` pushes the checked-out branch. A branch without an upstream is published to `origin`
   (or to the only remote) and set to track it.
5. **Pull.** `p` pulls with your `pull_strategy` (default `ff-only`: it fast-forwards or fails, and
   never creates a merge commit by surprise).

Failures (a rejected push, a diverged pull) open a dialog with git's own message.

gitgud runs one repository-changing operation at a time (stage, check out, commit, push, pull). If you
start another while one is still running you get "Busy: still pushing, try again in a moment" instead of
two commands racing on the index; reading (browsing, diffs) is never blocked. Quitting while a git
command is still running waits for it to finish and says so, so an operation is never cut in half.

### Stashes, branches and syncing

| Key | Where | What it does |
|---|---|---|
| `Space` | Stash | **Apply** the selected stash (it stays in the list) |
| `u` | Stash | **Pop** it: apply, then delete it (asks; if applying conflicts, the stash is kept) |
| `d` | Stash | **Drop** it (asks, `y` only). The dialog shows `git stash store <hash>`, which brings it back for a while |
| `n` | Branches | **New branch** from the selected branch, tag or remote branch (from `HEAD` when another pane is focused). A small dialog asks for the name, keeps what you typed if git refuses it, and checks the new branch out |
| `d` | Branches | **Delete** the selected local branch (git refuses an unmerged one, then gitgud asks again before forcing it), tag, or remote branch (asks strictly: it changes the server) |
| `f` | anywhere | **Fetch** all remotes and forget remote branches that were deleted there |
| `A` | anywhere | **Amend** the last commit: the commit form opens with its message, whatever is staged is added to it. If the commit is already on the remote the form warns that pushing will need a force-push |
| `y` | any list | **Copy** to the clipboard: the full hash (Commits), the name (Branches, Stash) or the path (Status) |

<p align="center"><img src="docs/screenshots/stash-drop.png" alt="Confirming a stash drop" width="700"></p>

Stashes are identified by their commit, not by their position in the list, so if the list changes in another
terminal while you are looking at it, `Space`, `u` and `d` still act on the stash you selected (or tell you it is gone).
Everything that changes the repository runs one at a time, like stage, commit and push.

*Copy* uses your system's clipboard tool (`pbcopy`, `clip`, `wl-copy`, `xclip`, `xsel`). Over ssh, or if there is none,
gitgud asks the terminal to do it with the OSC 52 escape sequence, which most modern terminals support
(iTerm2, kitty, WezTerm, Windows Terminal, Alacritty, foot, tmux with `set-clipboard on`; Terminal.app does not).

### Filtering a list

`/` opens a prompt at the bottom of the screen for the list you are in. As you type, the list keeps only the rows
that contain the text (any case): a path in Status, a hash, author, subject or branch name in Commits, a branch or
tag name in Branches, a stash's name or message. In the Status tree, folders that contain a match are shown open.

<p align="center"><img src="docs/screenshots/filter.png" alt="Status filtered by 'app'" width="700"></p>

`Enter` keeps the filter (the title shows `· /app`), `Esc` clears it, and while it is open `↑` `↓` still move
through the matches. Commits are filtered among those already loaded.

### Staying up to date

- **Staged and unstaged changes are shown separately.** A file with both (`MM`) shows its diff in two parts, *Staged:
  will be committed* and *Unstaged: not staged yet*, so you can see what the commit will contain.

  <p align="center"><img src="docs/screenshots/staged-unstaged.png" alt="A file's diff split into staged and unstaged parts" width="700"></p>
- **The lists refresh by themselves.** When another terminal commits, stages, checks out, stashes or fetches, gitgud
  notices within about a second. When the window regains focus (terminals that report focus: iTerm2, kitty, WezTerm,
  Windows Terminal, tmux with `focus-events on`, ...) everything is reloaded, which also picks up files you edited in an
  editor. `r` always reloads, and `auto_refresh = false` turns the automatic part off.
- **History loads as you scroll.** The Commits pane starts with 300 commits and loads the next 300 when you get near the
  end, until the history is complete.
- **Odd names are shown safely.** Control characters in file names, branch names or commit messages are displayed as
  visible symbols (`␛`, `␊`, `␉`), never sent to your terminal.

### When there is no repository

If you start gitgud outside a git repository, or `git` is not installed, the Status pane says so instead of showing
"Loading…": which folder you are in, and what to do. Press `i` to create a repository there (`git init`, after asking),
`r` to look again, or `q` to quit.

<p align="center"><img src="docs/screenshots/not-a-repo.png" alt="gitgud started outside a repository" width="700"></p>

### Discarding changes

In the Status pane (`d` means "delete the selected thing" and follows the pane: see [Stashes, branches and
syncing](#stashes-branches-and-syncing) for the others), `d` throws away the changes of the selected file, or of **every changed file under the selected
folder** (tree view). gitgud always asks first, and says exactly what will happen:

<p align="center"><img src="docs/screenshots/discard.png" alt="The confirmation dialog for discarding the changes in a folder" width="760"></p>

| The file is... | Discarding it... |
|---|---|
| modified, deleted, or staged | puts it back as in the last commit; staged changes are discarded too |
| new and staged (`A`) | removes it from the index and deletes the file |
| renamed (staged) | undoes the rename: the new name goes, the old file comes back |
| untracked (`??`) | deletes the file (and the folders it leaves empty) |
| in conflict | is skipped: resolve the conflict first |

Only `y` confirms: `Enter` deliberately does not, and `n`, `Esc` and `q` cancel. **It cannot be undone**, because
git does not keep discarded edits (stash them first if you are unsure). `d` only acts on the list you
are looking at, so it never touches something you did not mean.

### The command palette

Press **`Ctrl+P`** anywhere. The palette lists the app's settings and commands; type to filter
(`thm` finds "Settings: Theme"), `↑` `↓` to move, `Enter` to choose, `Esc` to go back.

- **Run a command** without remembering its key: `Git: Push`, `View: Toggle the full-screen diff`, `Go to: Stash` ...
  The key that runs it is shown on the right.
- **Change a setting**: choose a *Settings* entry, then a value. The new value takes effect at once and is
  written to your [config file](#where-the-config-file-lives).
  - **Theme** previews live: move through the list and the whole app changes colour; `Enter` keeps one, `Esc` goes back.
  - **Colours**, **Status view** (tree / flat), **Left column width** (also previewed live), **Pull strategy**,
    **Auto refresh** and **Log level** (applies on the next start).
- **Edit keyboard shortcuts**: *Settings: Keyboard shortcuts* lists every action with its keys. Pick one, choose
  *Change the shortcut…* (or *Add another shortcut…*), and **press the key you want**. If another action
  already uses that key it moves to this one; the palette tells you which. *Reset to the default* and
  *Remove all shortcuts* undo changes. `quit` and `palette` always keep a key, so you cannot lock yourself out.

The palette edits your config file in place: comments, ordering and the settings you did not touch stay as
they are. If the file cannot be written (a read-only config directory) you get a "Not saved" message and the
change lasts only until you quit.

### Everyday tasks

| I want to... | Do this |
|---|---|
| Switch to a local branch | `2`, move to it, `Space` (or `o` from any pane) |
| Check out a remote branch | `2`, `]` for the Remote tab, select it, `Space`. gitgud asks before creating a local tracking branch. |
| Check out a tag (detached HEAD) | `2`, `]` `]` for Tags, select, `Space` |
| Browse a branch's history | `2`, select the branch, then `3` (or `Enter`): the Commits pane lists its commits |
| Read a commit | `3`, select it, `Enter` to focus the diff and scroll with `j` / `k` |
| Look at a stash | `4`: the diff shows the stash's patch |
| Apply, pop or drop a stash | `4`, select it, `Space` (apply), `u` (pop) or `d` (drop) |
| Start a branch | `n` (from the selected branch if Branches is focused), type the name, `Enter` |
| Delete a branch or tag | `2`, select it, `d` |
| Download new commits | `f` |
| Fix the last commit | `A` (edit the message, add what is staged) |
| Find a file, commit or branch | `/`, type; `Esc` clears |
| Copy a commit hash, branch name or path | `y` |
| Read a long diff | `z` makes the diff full screen; `Esc` or `z` goes back |
| Get a big list | `.` maximizes the focused list; `Tab` / `1`–`4` switch lists while staying maximized |
| Pick up changes made outside gitgud | Nothing to do: gitgud reloads by itself (`r` forces it). See [Staying up to date](#staying-up-to-date) |
| Change the theme | `Ctrl+P`, `theme`, `Enter`, move to preview, `Enter` (or set `theme = ...` in the [config file](#configuration)) |
| Throw away changes to a file or folder | In Status, select it and press `d`, then `y` to confirm (see [Discarding changes](#discarding-changes)) |
| Rebind a key | `Ctrl+P`, `shortcuts`, pick the action, *Change the shortcut…*, press the new key |
| Run a command without its key | `Ctrl+P`, type a few letters of its name |

### Moving around

| Keys | Action |
|---|---|
| `1` `2` `3` `4` | Jump to the Status / Branches / Commits / Stash pane |
| `Tab` / `Shift+Tab` | Next / previous list (never the diff) |
| `j` `k` / arrows, `PgUp` `PgDn`, `g` `G` | Move, page, jump to the top / bottom (scrolls the diff when it has focus) |
| `Enter` / `Esc` | Move focus inward (list → diff; Branches → its commits → diff) / back out |
| `Space` | The action for the selection in the focused pane: stage in Status, check out in Branches |
| `s` `o` | The same two actions, usable from any pane |
| `d` | Delete the selected item, asking first: discard changes (Status), drop a stash (Stash), delete a branch or tag (Branches) |
| `Space` `u` | Stash: apply / pop the selected stash |
| `n` `f` `A` | New branch, fetch, amend the last commit |
| `/` `y` | Filter the focused list; copy its selected hash / name / path |
| `c` `a` `P` `p` `[` `]` | Commit, stage all, push, pull, previous / next Branches tab: they work whichever pane has focus |
| `Ctrl+P` | Command palette: run commands, change settings, edit shortcuts |
| `?` | Show all keys. `q` quits |

The mouse works too: click a pane or a row to focus it, click a tab name in the Branches title to switch
tabs, and scroll with the wheel. Every key above can be changed, see [Key bindings](#key-bindings).

## Configuration

gitgud reads one plain-text file when it starts. You can edit it by hand (restart gitgud to apply) or change
the common settings from inside the app with the [command palette](#the-command-palette) (`Ctrl+P`), which
applies them immediately and writes the file for you. Both ways produce the same file.

### Where the config file lives

| OS | Directory |
|---|---|
| Linux, macOS | `$XDG_CONFIG_HOME/gitgud/`, or `~/.config/gitgud/` when `XDG_CONFIG_HOME` is not set |
| Windows | `%APPDATA%\gitgud\` |

The directory is created on first run and contains:

- `config`: the settings file. A commented default is written when it is missing; an existing file is
  never rewritten, so your edits are safe across upgrades. Delete it to get a fresh default
  (which also lists every theme and key).
- `gitgud.log`: the log (never printed on screen). Configuration problems are reported here.

### File format

```ini
# Lines starting with '#' are comments. Comments must be on their own line.
# One `name = value` per line; spaces around '=' are optional.
theme = catppuccin-mocha
left_width = 42
key.commit = ctrl+k
```

Unknown settings and invalid values keep the default for that setting and write a warning to `gitgud.log`,
so a typo never stops gitgud from starting.

When the palette saves a setting it rewrites only that line (or appends it, or inserts it below its commented
default such as `# key.commit = c`), keeps everything else byte for byte, and replaces the file atomically.

### Settings

| Setting | Values | Default | Meaning |
|---|---|---|---|
| `theme` | a theme name, see [Themes](#themes) | `default` | Colour theme. |
| `colors` | `auto`, `truecolor`, `256`, `16` | `auto` | Colour depth. `auto` detects it from `COLORTERM` / `TERM`. |
| `status_view` | `tree`, `flat` | `tree` | Status pane as a folder tree (stage a whole folder at once) or one row per file. |
| `left_width` | `15` – `85` | `38` | Width of the four lists, as a percent of the screen. |
| `pull_strategy` | `ff-only`, `merge`, `rebase` | `ff-only` | How `p` integrates remote changes. |
| `auto_refresh` | `true`, `false` | `true` | Reload the lists when git's files change or the window regains focus. |
| `log_level` | `off`, `debug`, `info`, `warn`, `error` | `info` | How much goes to `gitgud.log`. |
| `log_max_size` | bytes | `1048576` | When the log grows past this it is rotated to `gitgud.log.1`; `.1`–`.3` are kept. |
| `key.<action>` | key list, see below | per action | Rebind a shortcut. |

### Themes

gitgud ships with 22 colour themes:

| Theme | Variants |
|---|---|
| `default` | your terminal's own 16 colours (the default; no background is painted) |
| Catppuccin | `catppuccin-mocha`, `catppuccin-macchiato`, `catppuccin-frappe`, `catppuccin-latte` (light) |
| Dracula | `dracula` |
| Nord | `nord` |
| Gruvbox | `gruvbox-dark`, `gruvbox-dark-hard`, `gruvbox-light`, `gruvbox-light-hard` (the "hard" variants use the high-contrast background) |
| Tokyo Night | `tokyo-night` |
| Solarized | `solarized-dark`, `solarized-light` |
| One Dark | `one-dark` |
| Monokai | `monokai` |
| Rosé Pine | `rose-pine`, `rose-pine-moon`, `rose-pine-dawn` (light) |
| Kanagawa | `kanagawa` |
| Everforest | `everforest-dark`, `everforest-light` |

Set one with `theme = <name>`; `gitgud --themes` previews all of them with a swatch of their colours.
Names are case-insensitive and `_` / spaces count as dashes; short names such as `catppuccin`, `gruvbox`,
`solarized`, `tokyonight`, `onedark`, `rosepine` and `everforest` pick the usual variant (`gruvbox-hard` picks `gruvbox-dark-hard`). An unknown name
keeps the default theme and logs the list of valid names to `gitgud.log`.

The named themes use exact RGB colours and paint their own background; `default` keeps your terminal's
palette (and its transparency, if any).

#### Colour depth

`colors = auto` detects what the terminal can show: `COLORTERM=truecolor` (or `24bit`) means 24-bit colour,
a `TERM` ending in `256color` means 256 colours, anything else means 16. On terminals without true colour
(macOS Terminal.app, tmux without `COLORTERM`) the RGB values are mapped to the nearest 256- or 16-colour
value, so every theme still works, just less precisely. If detection guesses wrong (common over ssh or
inside tmux), force it:

```ini
colors = truecolor
```

For tmux, also make sure it passes true colour through (`set -ga terminal-overrides ",*-256color:Tc"`).

The palettes are the published colours of each theme, checked against their official sources; see
[Inspiration](#inspiration) for where they come from.

### Key bindings

Every shortcut is configurable with a `key.<action>` line. The value is a comma-separated list of keys; the
action then responds to any of them:

For example (comments go on their own line, never after a value):

```ini
# Ctrl+N / Ctrl+E as extra keys for moving down / up
key.down   = j, down, ctrl+n
key.up     = k, up, ctrl+e
key.commit = ctrl+k
key.push   = ctrl+g
# "none" unbinds an action
key.pull   = none
```

**Key syntax.** A key is a single character (`j`, `G`, `?`, `.`) or one of these names: `space enter esc
tab backtab backspace delete insert up down left right pgup pgdn home end f1` … `f12` `comma plus`. Add
modifiers with `+`: `ctrl+z`, `alt+x`, `shift+up`. Use `none` to unbind an action. (`comma` and `plus`
exist because `,` separates keys and `+` separates modifiers.)

**Conflicts.** A key you set wins over another action's default, which is then dropped. (`Ctrl+P` opens the
command palette by default, so bind other actions elsewhere or move `palette` first.) If two of your own
settings claim the same key, the action that comes first in the table below keeps it. Both cases, and
invalid key lists, are logged. The commit form and confirmation dialogs keep fixed keys.

**Global keys.** All shortcuts work whichever pane has focus, except the ones that mean "the selection
here": `activate` (`Space`), `delete` (`d`), `copy` (`y`), the stash keys, moving, and `Enter` / `Esc`. Those act on the list
you are looking at, so a destructive key never touches a list you did not mean. Actions with no default key
(`discard`, `stash_apply`, `stash_drop`, `branch_delete`) are the explicit forms of what `d` and `Space` do in a pane; they
are in the palette and you can bind a key to them. `stage` and `checkout` are the pane-independent
versions of what `Space` does in the Status and Branches panes.

All actions and their defaults:

| Action (`key.<action>`) | Default | What it does |
|---|---|---|
| `quit` | `q`, `Ctrl+C` | Quit |
| `pane_1` | `1` | Focus pane 1 (Status) |
| `pane_2` | `2` | Focus pane 2 (Branches) |
| `pane_3` | `3` | Focus pane 3 (Commits) |
| `pane_4` | `4` | Focus pane 4 (Stash) |
| `pane_next` | `Tab` | Focus the next pane |
| `pane_prev` | `Shift+Tab` | Focus the previous pane |
| `zoom` | `z` | Toggle the full-screen diff |
| `maximize` | `.` | Maximize the focused list (Tab / 1-4 then switch lists, still maximized) |
| `focus_in` | `Enter` | Move focus inward (Branches: to its commits, then the diff) |
| `focus_out` | `Esc` | Move focus back out (or leave maximize) |
| `refs_prev` | `[` | Branches pane: previous tab (local / remote / tags) |
| `refs_next` | `]` | Branches pane: next tab (local / remote / tags) |
| `up` | `k`, `↑` | Move up |
| `down` | `j`, `↓` | Move down |
| `page_up` | `PgUp` | Page up |
| `page_down` | `PgDn` | Page down |
| `top` | `g`, `Home` | Jump to top |
| `bottom` | `G`, `End` | Jump to bottom |
| `refresh` | `r` | Reload every list |
| `init` | `i` | Create a git repository in this folder (offered when there is none) |
| `delete` | `d` | Delete the selected item, asking first: discard changes (Status), drop a stash (Stash) |
| `discard` | (none: use the palette) | Discard all changes to the selected file or folder (Status pane, asks first) |
| `filter` | `/` | Filter the focused list: type to keep only rows containing the text (Enter keeps it, Esc clears it) |
| `copy` | `y` | Copy to the clipboard: commit hash (Commits), branch / tag name (Branches), file path (Status), stash name (Stash) |
| `amend` | `A` | Amend the last commit: edit its message and add what is staged |
| `fetch` | `f` | Fetch all remotes and forget branches deleted there |
| `branch_new` | `n` | Create a branch (from the selected ref in the Branches pane, else from HEAD) and switch to it |
| `branch_delete` | (none: use the palette) | Delete the selected branch, tag or remote branch (Branches pane, asks first) |
| `stash_apply` | (none: use the palette) | Apply the selected stash, keeping it (Stash pane; Space does this too) |
| `stash_pop` | `u` | Apply the selected stash and drop it (Stash pane, asks first) |
| `stash_drop` | (none: use the palette) | Delete the selected stash (Stash pane, asks first) |
| `stage_all` | `a` | Stage / unstage all changes |
| `stage` | `s` | Stage / unstage the selected change or folder (from any pane) |
| `checkout` | `o` | Check out the selected branch / tag (from any pane) |
| `activate` | `Space` | Stage (Status pane) or check out (Branches pane) the selection here |
| `fold` | `←` | Fold the selected folder (Status tree view) |
| `unfold` | `→` | Unfold the selected folder (Status tree view) |
| `commit` | `c` | Commit the staged changes (opens the commit form) |
| `push` | `P` | Push the checked-out branch |
| `pull` | `p` | Pull into the checked-out branch |
| `suspend` | `Ctrl+Z` | Suspend to the shell |
| `help` | `?` | Show this help |
| `palette` | `Ctrl+P` | Open the command palette (commands, settings, shortcuts) |

### Environment variables

| Variable | Effect |
|---|---|
| `XDG_CONFIG_HOME` | Linux / macOS: where the `gitgud/` config directory lives |
| `APPDATA` | Windows: where the `gitgud\` config directory lives |
| `COLORTERM`, `TERM` | Used by `colors = auto` to detect the colour depth |
| `ODIN`, `GITGUD_VERSION` | Build time only: Odin executable, version string (see [Build from source](#build-from-source)) |

### An example config

```ini
# ~/.config/gitgud/config
theme         = tokyo-night
status_view   = tree
left_width    = 40
pull_strategy = ff-only
log_level     = warn

# jump panes with Alt+number as well
key.pane_1 = 1, alt+1
key.pane_2 = 2, alt+2
# Space always stages, from any pane, and never checks out a branch
# (gitgud logs that Space was taken away from `activate`; that is expected)
key.stage = space, s
```

### Troubleshooting

| Problem | What to check |
|---|---|
| Colours look washed out or wrong | Set `colors = 256` or `16`, or try `theme = default`. Under tmux, enable true-colour passthrough and set `colors = truecolor`. |
| A theme's background shows as stripes or a different shade | Your terminal has less than true colour: use `colors = truecolor` if it supports it, otherwise accept the 256-colour approximation. |
| "Not saved: ..." after changing something in the palette | The config file or its directory is not writable (the message says why). The change works until you quit; fix the permissions or edit the file elsewhere. |
| The lists do not refresh when I come back to the window | Your terminal does not report focus changes (macOS Terminal.app does not; tmux needs `set -g focus-events on`). Changes made with git in another terminal are still noticed within a second; for edits in an editor press `r`. |
| `y` copies nothing in my terminal | gitgud uses a clipboard tool when there is one and OSC 52 otherwise (always over ssh). Terminals that ignore OSC 52 (Terminal.app, the VS Code terminal by default) need a tool such as `pbcopy` / `xclip` on the same machine. In tmux set `set -g set-clipboard on`. |
| A setting has no effect | Settings are read at startup: restart. Then look for a warning in `gitgud.log`. |
| A key does nothing | Press `?` for the live key list. Another action of yours may have taken the key (see Conflicts); check `gitgud.log`. |
| "git: command not found" or errors on every pane | `git` must be on the `PATH` that gitgud is started with. |
| "Busy: still ..." in the status bar | One change to the repository runs at a time. Wait for the activity label on the right to clear and try again. |
| gitgud pauses for a while when quitting | A git command (usually a push or pull over a slow connection) is still running; gitgud prints "waiting for ... to finish" and exits when it is done. `Ctrl+C` in the shell stops it immediately. |
| `P` / `p` fail with an authentication error | ssh runs in batch mode and cannot prompt inside the TUI. Use an ssh agent or a git credential helper. |
| Wrong config directory | See [Where the config file lives](#where-the-config-file-lives); on Linux / macOS `XDG_CONFIG_HOME` overrides `~/.config`. |

## Development

### Build and test

```bash
bash build.sh                # debug build -> ./build/gitgud  (reports memory leaks on exit)
bash build.sh release        # optimised (-o:speed)
bash build.sh profile        # optimised + Spall tracing (see Profiling)
bash build.sh bench          # headless frame benchmark
odin test src/tui            # unit tests; also src/git and src/app
```

On Windows use `build.bat` with the same modes. See [ARCHITECTURE.md](ARCHITECTURE.md) for how the
code is organised and [PLAN.md](PLAN.md) for the roadmap.

### Screenshots

The pictures in this README come from the real app: `tools/screenshots.py` builds a small demo repository,
runs gitgud in a pseudo-terminal, feeds it keys, reads the terminal screen and draws it as a PNG. After a UI
change, refresh them with:

```bash
python3 -m venv /tmp/shotenv && /tmp/shotenv/bin/pip install pillow pyte fonttools
bash build.sh release
/tmp/shotenv/bin/python tools/screenshots.py                  # everything, into docs/screenshots/
/tmp/shotenv/bin/python tools/screenshots.py --only palette   # one scene
```

### CI & releases

- **Pull requests / `main`** ([ci.yml](.github/workflows/ci.yml)): the Linux runner runs the unit tests,
  compile-checks the Linux / macOS / Windows targets, and builds.
- **Releases** ([release.yml](.github/workflows/release.yml)):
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
├── docs/screenshots/      # The README pictures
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
