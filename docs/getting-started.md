# Getting Started

## Open a repository

Run `gitgud` from anywhere inside a git working tree (it finds the repository root itself):

```bash
cd ~/code/my-project
gitgud
```

Outside a repository it shows git's error in the status bar and keeps running, so you can `cd`
and restart. Quit with `q` (or `Ctrl+C`). Press `?` at any time for the list of keys.

## The screen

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
on the right, the result of your last action and the version. While something runs, the right end of the top
border shows it (`⟳ Pushing…`). gitgud never blocks: every git command runs
in the background, so you can keep moving while a push or a slow `status` runs.

## Your first commit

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

## Stashes, branches and syncing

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


Stashes are identified by their commit, not by their position in the list, so if the list changes in another
terminal while you are looking at it, `Space`, `u` and `d` still act on the stash you selected (or tell you it is gone).
Everything that changes the repository runs one at a time, like stage, commit and push.

*Copy* uses your system's clipboard tool (`pbcopy`, `clip`, `wl-copy`, `xclip`, `xsel`). Over ssh, or if there is none,
gitgud asks the terminal to do it with the OSC 52 escape sequence, which most modern terminals support
(iTerm2, kitty, WezTerm, Windows Terminal, Alacritty, foot, tmux with `set-clipboard on`; Terminal.app does not).

## Filtering a list

`/` opens a prompt at the bottom of the screen for the list you are in. As you type, the list keeps only the rows
that contain the text (any case): a path in Status, a hash, author, subject or branch name in Commits, a branch or
tag name in Branches, a stash's name or message. In the Status tree, folders that contain a match are shown open.


`Enter` keeps the filter (the title shows `· /app`), `Esc` clears it, and while it is open `↑` `↓` still move
through the matches. Commits are filtered among those already loaded.

## Staying up to date

- **Staged and unstaged changes are shown separately.** A file with both (`MM`) shows its diff in two parts, *Staged:
  will be committed* and *Unstaged: not staged yet*, so you can see what the commit will contain.

- **The lists refresh by themselves.** When another terminal commits, stages, checks out, stashes or fetches, gitgud
  notices right away (on Windows within about a second). When the window regains focus (terminals that report focus: iTerm2, kitty, WezTerm,
  Windows Terminal, tmux with `focus-events on`, ...) everything is reloaded, which also picks up files you edited in an
  editor. `r` always reloads, and `auto_refresh = false` turns the automatic part off.
- **History loads as you scroll.** The Commits pane starts with 300 commits and loads the next 300 when you get near the
  end, until the history is complete.
- **Odd names are shown safely.** Control characters in file names, branch names or commit messages are displayed as
  visible symbols (`␛`, `␊`, `␉`), never sent to your terminal.

## When there is no repository

If you start gitgud outside a git repository, or `git` is not installed, the Status pane says so instead of showing
"Loading…": which folder you are in, and what to do. Press `i` to create a repository there (`git init`, after asking),
`r` to look again, or `q` to quit.


## Discarding changes

In the Status pane (`d` means "delete the selected thing" and follows the pane: see [Stashes, branches and
syncing](#stashes-branches-and-syncing) for the others), `d` throws away the changes of the selected file, or of **every changed file under the selected
folder** (tree view). gitgud always asks first, and says exactly what will happen:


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

## The command palette

Press **`Ctrl+P`** anywhere. The palette lists the app's settings and commands; type to filter
(`thm` finds "Settings: Theme"), `↑` `↓` to move, `Enter` to choose, `Esc` to go back.

- **Run a command** without remembering its key: `Git: Push`, `View: Toggle the full-screen diff`, `Go to: Stash` ...
  The key that runs it is shown on the right.
- **Change a setting**: choose a *Settings* entry, then a value. The new value takes effect at once and is
  written to your [config file](configuration.md#where-the-config-file-lives).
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

## Everyday tasks

| I want to... | Do this |
|---|---|
| Switch to a local branch | `2`, move to it, `Space` (or `o` from any pane) |
| Check out a remote branch | `2`, `]` for the Remote tab, select it, `Space`. gitgud asks before creating a local tracking branch. |
| Check out a tag (detached HEAD) | `2`, `]` `]` for Tags, select, `Space` |
| Browse a branch's history | `2`, select the branch, then `3` (or `Enter`): the Commits pane lists its commits |
| Read a commit | `3`, select it, `Enter` to focus the diff; `j` / `k` jump hunk to hunk |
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
| Change the theme | `Ctrl+P`, `theme`, `Enter`, move to preview, `Enter` (or set `theme = ...` in the [config file](configuration.md)) |
| Throw away changes to a file or folder | In Status, select it and press `d`, then `y` to confirm (see [Discarding changes](#discarding-changes)) |
| Rebind a key | `Ctrl+P`, `shortcuts`, pick the action, *Change the shortcut…*, press the new key |
| Run a command without its key | `Ctrl+P`, type a few letters of its name |

## Moving around

| Keys | Action |
|---|---|
| `1` `2` `3` `4` | Jump to the Status / Branches / Commits / Stash pane |
| `Tab` / `Shift+Tab` | Next / previous list (never the diff) |
| `j` `k` / arrows, `PgUp` `PgDn`, `g` `G` | Move, page, jump to the top / bottom. In the focused diff, `j` / `k` select the next / previous file or hunk (`@@`), marked by a highlighted strip down its first column; `PgUp` `PgDn` and the wheel scroll by lines |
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
tabs, and scroll with the wheel. Every key above can be changed, see [Key bindings](configuration.md#key-bindings).
