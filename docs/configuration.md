# Configuration

gitgud reads one plain-text file when it starts. You can edit it by hand (restart gitgud to apply) or change
the common settings from inside the app with the [command palette](getting-started.md#the-command-palette) (`Ctrl+P`), which
applies them immediately and writes the file for you. Both ways produce the same file.

## Where the config file lives

| OS | Directory |
|---|---|
| Linux, macOS | `$XDG_CONFIG_HOME/gitgud/`, or `~/.config/gitgud/` when `XDG_CONFIG_HOME` is not set |
| Windows | `%APPDATA%\gitgud\` |

The directory is created on first run and contains:

- `config`: the settings file. It only ever holds the settings you change; everything missing keeps
  its built-in default, so upgrades never have to rewrite it. On first run it is created with a short
  header comment — the tables below and the palette (`Ctrl+P`) document every option.
- `gitgud.log`: the log (never printed on screen). Configuration problems are reported here.

## File format

```ini
# Lines starting with '#' are comments. Comments must be on their own line.
# One `name = value` per line; spaces around '=' are optional.
theme = catppuccin-mocha
left_width = 42
key.commit = ctrl+k
```

Unknown settings and invalid values keep the default for that setting and write a warning to `gitgud.log`,
so a typo never stops gitgud from starting.

When the palette saves a setting it rewrites only that line (appending it when it is not there), keeps
everything else byte for byte, and replaces the file atomically.

## Settings

| Setting | Values | Default | Meaning |
|---|---|---|---|
| `theme` | a theme name, see [Themes](#themes) | `default` | Colour theme. |
| `status_view` | `tree`, `flat` | `tree` | Status pane as a folder tree (stage a whole folder at once) or one row per file. |
| `left_width` | `15` – `85` | `38` | Width of the four lists, as a percent of the screen. |
| `pull_strategy` | `ff-only`, `merge`, `rebase` | `ff-only` | How `p` integrates remote changes. |
| `auto_refresh` | `true`, `false` | `true` | Reload the lists when git's files change or the window regains focus. |
| `log_level` | `off`, `debug`, `info`, `warn`, `error` | `info` | How much goes to `gitgud.log`. |
| `log_max_size` | bytes | `1048576` | When the log grows past this it is rotated to `gitgud.log.1`; `.1`–`.3` are kept. |
| `key.<action>` | key list, see below | per action | Rebind a shortcut. |

## Themes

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
An unknown name
keeps the default theme and logs the list of valid names to `gitgud.log`.

The named themes use exact RGB colours and paint their own background; `default` keeps your terminal's
palette (and its transparency, if any).

### Colour depth

The colour depth is detected automatically: `COLORTERM=truecolor` (or `24bit`) means 24-bit colour,
a `TERM` ending in `256color` means 256 colours, anything else means 16. On terminals without true colour
(macOS Terminal.app, tmux without `COLORTERM`) the RGB values are mapped to the nearest 256- or 16-colour
value, so every theme still works, just less precisely. For tmux, make sure it passes true colour through
(`set -ga terminal-overrides ",*-256color:Tc"`).

The palettes are the published colours of each theme, checked against their official sources; see
[Inspiration](development.md#inspiration) for where they come from.

## Key bindings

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

## Environment variables

| Variable | Effect |
|---|---|
| `XDG_CONFIG_HOME` | Linux / macOS: where the `gitgud/` config directory lives |
| `APPDATA` | Windows: where the `gitgud\` config directory lives |
| `COLORTERM`, `TERM` | Used to detect the colour depth automatically |
| `ODIN`, `GITGUD_VERSION` | Build time only: Odin executable, version string (see [Build from source](installation.md#build-from-source)) |

## An example config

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

## Troubleshooting

| Problem | What to check |
|---|---|
| Colours look washed out or wrong | Try `theme = default`; under tmux enable true-colour passthrough (see [Colour depth](#colour-depth)). |
| A theme's background shows as stripes or a different shade | Your terminal has less than true colour, so the colours are approximated; `theme = default` uses exact palette slots instead. |
| "Not saved: ..." after changing something in the palette | The config file or its directory is not writable (the message says why). The change works until you quit; fix the permissions or edit the file elsewhere. |
| The lists do not refresh when I come back to the window | Your terminal does not report focus changes (macOS Terminal.app does not; tmux needs `set -g focus-events on`). Changes made with git in another terminal are still noticed within a second; for edits in an editor press `r`. |
| `y` copies nothing in my terminal | gitgud uses a clipboard tool when there is one and OSC 52 otherwise (always over ssh). Terminals that ignore OSC 52 (Terminal.app, the VS Code terminal by default) need a tool such as `pbcopy` / `xclip` on the same machine. In tmux set `set -g set-clipboard on`. |
| A setting has no effect | Settings are read at startup: restart. Then look for a warning in `gitgud.log`. |
| A key does nothing | Press `?` for the live key list. Another action of yours may have taken the key (see Conflicts); check `gitgud.log`. |
| "git: command not found" or errors on every pane | `git` must be on the `PATH` that gitgud is started with. |
| "Busy: still ..." in the status bar | One change to the repository runs at a time. Wait for the `⟳` label at the right end of the top border to clear and try again. |
| gitgud pauses for a while when quitting | A git command (usually a push or pull over a slow connection) is still running; gitgud prints "waiting for ... to finish" and exits when it is done. `Ctrl+C` in the shell stops it immediately. |
| `P` / `p` fail with an authentication error | ssh runs in batch mode and cannot prompt inside the TUI. Use an ssh agent or a git credential helper. |
| Wrong config directory | See [Where the config file lives](#where-the-config-file-lives); on Linux / macOS `XDG_CONFIG_HOME` overrides `~/.config`. |
