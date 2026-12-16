#!/usr/bin/env python3
"""Generate the README screenshots from the real gitgud binary.

It builds a demo repository, runs gitgud in a pseudo-terminal, feeds it keys, reads
the terminal screen (colours included) with pyte and draws it as a PNG with Pillow.
Nothing is mocked: every image is what the app really draws.

    python3 -m venv /tmp/shotenv && /tmp/shotenv/bin/pip install pillow pyte
    bash build.sh release
    /tmp/shotenv/bin/python tools/screenshots.py                 # everything
    /tmp/shotenv/bin/python tools/screenshots.py --only overview,palette
    /tmp/shotenv/bin/python tools/screenshots.py --only none --themes nord,dracula

The pictures are written to docs/screenshots/. The renderer needs a monospace font
with box-drawing characters; it uses Menlo (macOS) and falls back to DejaVu Sans Mono
(Linux). Set --font to use another file.
"""
import argparse
import os
import pty
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import fcntl
import termios

import pyte
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ───────────────────────── the demo repository ─────────────────────────

AUTHOR = "Dev User"
EMAIL = "dev@example.com"


def git(cwd, *args, when=None, check=True):
    env = dict(os.environ, GIT_AUTHOR_NAME=AUTHOR, GIT_AUTHOR_EMAIL=EMAIL, GIT_COMMITTER_NAME=AUTHOR,
               GIT_COMMITTER_EMAIL=EMAIL, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null",
               LC_ALL="C")
    if when is not None:
        stamp = f"{int(when)} +0000"
        env["GIT_AUTHOR_DATE"] = env["GIT_COMMITTER_DATE"] = stamp
    res = subprocess.run(["git", *args], cwd=cwd, env=env, capture_output=True, text=True)
    if check and res.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {res.stderr}")
    return res.stdout


def write(cwd, path, text):
    full = os.path.join(cwd, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)


def lines(*items):
    return "\n".join(items) + "\n"


STYLE_V1 = lines(
    "package tui",
    "",
    "Color :: enum u8 {",
    "\tDefault,",
    "\tBlack,",
    "\tRed,",
    "\tGreen,",
    "\tYellow,",
    "\tBlue,",
    "\tMagenta,",
    "\tCyan,",
    "\tWhite,",
    "}",
    "",
    "Style :: struct {",
    "\tfg:   Color,",
    "\tbg:   Color,",
    "\tmods: Modifiers,",
    "}",
    "",
    "style_fg :: proc(s: Style, c: Color) -> Style {",
    "\tr := s",
    "\tr.fg = c",
    "\treturn r",
    "}",
)

STYLE_V2 = lines(
    "package tui",
    "",
    "// Color is nil (the terminal's own colour), one of the 16 palette colours or RGB.",
    "Color :: union {",
    "\tColor_Ansi,",
    "\tRGB,",
    "}",
    "",
    "RGB :: struct {",
    "\tr, g, b: u8,",
    "}",
    "",
    "Style :: struct {",
    "\tfg:   Color,",
    "\tbg:   Color,",
    "\tmods: Modifiers,",
    "}",
    "",
    "style_fg :: proc(s: Style, c: Color) -> Style {",
    "\tr := s",
    "\tr.fg = c",
    "\treturn r",
    "}",
    "",
    "hex :: proc \"contextless\" (v: u32) -> Color {",
    "\treturn RGB{u8(v >> 16), u8(v >> 8), u8(v)}",
    "}",
)

STATE_V1 = lines(
    "package app",
    "",
    "App_State :: struct {",
    "\tviews:  [View_Id]View,",
    "\tfocus:  Panel,",
    "\trepo:   Repo_State,",
    "\tstatus: string,",
    "}",
    "",
    "handle_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {",
    "\taction, ok := tui.binding_find(state.keymap.bindings, ke)",
    "\tif !ok { return false }",
    "\treturn apply_action(state, action)",
    "}",
)

STATE_V2 = lines(
    "package app",
    "",
    "App_State :: struct {",
    "\tviews:   [View_Id]View,",
    "\tfocus:   Panel,",
    "\trepo:    Repo_State,",
    "\tstatus:  string,",
    "\tpalette: Palette, // the command palette overlay",
    "}",
    "",
    "handle_key :: proc(state: ^App_State, ke: tui.Key_Event) -> (quit: bool) {",
    "\tif state.modal.kind == .Palette { return handle_palette_key(state, ke) }",
    "\taction, ok := tui.binding_find(state.keymap.bindings, ke)",
    "\tif !ok { return false }",
    "\treturn apply_action(state, action)",
    "}",
    "",
    "shutdown_tasks :: proc(state: ^App_State) {",
    "\ttui.tasks_wait()",
    "}",
)

RENDER_V1 = lines(
    "package app",
    "",
    "render :: proc(state: ^App_State, buf: ^tui.Buffer) {",
    "\tcompute_frame(state, buf.area)",
    "\trender_frame(state, buf)",
    "}",
    "",
    "paint_status_bar :: proc(state: ^App_State, area: tui.Rect, buf: ^tui.Buffer) {",
    "\ttui.buffer_fill(buf, area, ' ', S.status)",
    "\ttui.hints_render(hint_bindings(state), buf, area, S.key, S.status)",
    "}",
)

RENDER_V2 = lines(
    "package app",
    "",
    "render :: proc(state: ^App_State, buf: ^tui.Buffer) {",
    "\tcompute_frame(state, buf.area)",
    "\trender_frame(state, buf)",
    "}",
    "",
    "paint_status_bar :: proc(state: ^App_State, area: tui.Rect, buf: ^tui.Buffer) {",
    "\ttui.buffer_fill(buf, area, ' ', S.status)",
    "\ttui.hints_render(hint_bindings(state), buf, area, S.key, S.status)",
    "\tversion := fmt.tprintf(\" %s \", version_label())",
    "\ttui.buffer_set_string(buf, area.x + area.width - u16(len(version)), area.y, version, S.status)",
    "}",
)

BUFFER = lines(
    "package tui",
    "",
    "Cell :: struct {",
    "\tchar:  rune,",
    "\tstyle: Style_Id,",
    "}",
    "",
    "buffer_set :: proc(b: ^Buffer, x, y: u16, ch: rune, style: Style) -> u16 {",
    "\treturn buffer_set_id(b, x, y, ch, style_intern(b.styles, style))",
    "}",
)


def make_demo(root):
    """Create the demo repository under root/work (with an `origin` remote) and return its path."""
    work = os.path.join(root, "work")
    remote = os.path.join(root, "origin.git")
    os.makedirs(work)
    git(work, "init", "-q", "-b", "main")
    git(work, "config", "commit.gpgsign", "false")
    git(root, "init", "-q", "--bare", "-b", "main", remote)

    now = time.time()
    h = 3600

    def commit(message, when_ago_h, files=None):
        for path, text in (files or {}).items():
            write(work, path, text)
        git(work, "add", "-A")
        git(work, "commit", "-q", "-m", message, when=now - when_ago_h * h)

    commit("Initial commit", 24 * 12, {
        "README.md": lines("# gitgud-demo", "", "A small project used to show gitgud.", ""),
        "src/main.odin": lines("package main", "", "main :: proc() {", "\tapp.run()", "}"),
    })
    commit("Add the TUI buffer and style types", 24 * 11, {"src/tui/style.odin": STYLE_V1, "src/tui/buffer.odin": BUFFER})
    commit("Add application state and key handling", 24 * 9, {"src/app/state.odin": STATE_V1})
    commit("Render the status bar", 24 * 8, {"src/app/render.odin": RENDER_V1})
    commit("Document the layout in docs/architecture.md", 24 * 7, {
        "docs/architecture.md": lines("# Architecture", "", "gitgud is split into three layers: tui, git and app.", "")})
    git(work, "tag", "v0.0.0")
    commit("Load git data in background workers", 24 * 5, {
        "src/app/tasks.odin": lines("package app", "", "spawn :: proc(job: Job) {", "\ttui.run_task(int(job.kind), new_clone(job), job_worker)", "}")})
    commit("Show the version in the status bar", 24 * 4, {"src/app/render.odin": RENDER_V2})
    commit("Fix the stash count when the list is empty", 24 * 3, {
        "src/app/views.odin": lines("package app", "", "stash_suffix :: proc(n: int) -> string {", "\treturn \" · %d\" if n > 0 else \"\"", "}")})
    commit("Intern styles so a cell stays 8 bytes", 52, {"src/tui/buffer.odin": BUFFER + lines("", "// style ids keep the frame diff fast")})
    commit("Add RGB colours and hex parsing", 30, {"src/tui/style.odin": STYLE_V2})
    commit("Run one repository mutation at a time", 9, {
        "src/app/tasks.odin": lines("package app", "", "run_job :: proc(state: ^App_State, job: Job) -> bool {",
                                    "\tif is_mutation(job.kind) && state.mutating != .None { return false }", "\tspawn(job)", "\treturn true", "}")})
    commit("Wait for workers before shutdown", 3, {"src/app/state.odin": STATE_V1 + lines("", "shutdown_tasks :: proc(state: ^App_State) {", "\ttui.tasks_wait()", "}")})
    git(work, "tag", "-a", "v0.0.1-preview", "-m", "First preview")

    # Branches: a feature branch with its own commits, a release branch that only exists on the remote.
    git(work, "checkout", "-q", "-b", "feature/command-palette")
    commit("Add the command palette overlay", 6, {"src/app/palette.odin": lines("package app", "", "Palette :: struct {", "\tquery: tui.Text_Edit,", "\tpage:  Palette_Page,", "}")})
    commit("Edit shortcuts from the palette", 2, {"src/app/state.odin": STATE_V2})
    git(work, "checkout", "-q", "main")
    git(work, "checkout", "-q", "-b", "fix/commit-form-focus")
    commit("Keep the cursor in the commit subject", 5, {"src/app/commit.odin": lines("package app", "", "focus_subject :: proc(f: ^Commit_Form) {", "\tf.field = .Subject", "}")})
    git(work, "checkout", "-q", "main")
    git(work, "checkout", "-q", "-b", "release/0.0.1")
    git(work, "checkout", "-q", "main")
    git(work, "remote", "add", "origin", remote)
    git(work, "push", "-q", "-u", "origin", "main", "feature/command-palette", "release/0.0.1", "--tags")
    git(work, "branch", "-q", "-D", "release/0.0.1")
    git(work, "fetch", "-q", "origin")

    # Someone else pushes to main, and we commit locally on main and on the feature branch:
    # main ends up one commit ahead and one behind, the feature branch one ahead.
    other = os.path.join(root, "other")
    git(root, "clone", "-q", remote, other)
    write(other, "CHANGELOG.md", lines("# Changelog", "", "## 0.0.1-preview", "- first preview"))
    git(other, "add", "-A")
    git(other, "commit", "-q", "-m", "Update the changelog", when=now - 1 * h)
    git(other, "push", "-q", "origin", "main")
    git(work, "fetch", "-q", "origin")
    commit("Show the palette key in the hint bar", 0.5, {"src/app/keys.odin": lines("package app", "", "HINT_GROUPS := []Hint_Group {", "\t{{.Quit}, \"quit\", \"\"},", "\t{{.Palette}, \"palette\", \"\"},", "}")})
    git(work, "checkout", "-q", "feature/command-palette")
    commit("Polish the palette footer", 0.3, {"src/app/palette.odin": lines("package app", "", "Palette :: struct {", "\tquery:  tui.Text_Edit,", "\tpage:   Palette_Page,", "\tnotice: string,", "}")})
    git(work, "checkout", "-q", "main")

    # Two stashes.
    write(work, "docs/notes.md", "scratch\n")
    write(work, "src/app/views.odin", lines("package app", "", "stash_suffix :: proc(n: int) -> string {", "\treturn fmt.tprintf(\" · %d\", n)", "}"))
    git(work, "add", "-A")
    git(work, "stash", "push", "-q", "-m", "experiment: faster diff index", when=now - 2 * 24 * h)
    write(work, "src/app/render.odin", RENDER_V2 + lines("", "// TODO: draw the scrollbar thumb in the accent colour"))
    git(work, "stash", "push", "-q", "-m", "WIP: scrollbar thumb colour", when=now - 4 * h)

    # The working tree the screenshots show: modified, staged, renamed and untracked files.
    write(work, "src/app/state.odin", STATE_V2.replace("palette: Palette, // the command palette overlay", "palette: Palette, // the command palette overlay\n\tmutating: Task_Kind, // one repository change at a time"))
    write(work, "src/tui/buffer.odin", BUFFER.replace("char:  rune,", "char:  rune,\n\t_:     u16,"))
    write(work, "src/app/tasks.odin", lines("package app", "", "run_job :: proc(state: ^App_State, job: Job) -> bool {",
                                              "\tif is_mutation(job.kind) {", "\t\tif state.mutating != .None { return false }", "\t\tstate.mutating = job.kind", "\t}",
                                              "\tspawn(job)", "\treturn true", "}"))
    git(work, "add", "src/tui/buffer.odin")  # staged
    write(work, "src/tui/buffer.odin", BUFFER.replace("char:  rune,", "char:  rune,\n\t_:     u16,") + lines("", "// unstaged: documented the id table"))  # ... and edited again: staged AND unstaged
    git(work, "mv", "docs/architecture.md", "docs/ARCHITECTURE.md")  # a staged rename
    write(work, "docs/notes.md", "ideas: theme previews, per-repo config\n")  # untracked
    write(work, "docs/roadmap.md", "# Roadmap\n")  # untracked
    return work


# ───────────────────────── driving the app ─────────────────────────

class Session:
    """The real gitgud in a pseudo-terminal, with its screen read through pyte."""

    def __init__(self, binary, cwd, home, rows=32, cols=120, extra_env=None):
        env = dict(os.environ, HOME=home, TERM="xterm-256color", COLORTERM="truecolor", LC_ALL="en_US.UTF-8")
        env.pop("XDG_CONFIG_HOME", None)
        env.update(extra_env or {})
        self.rows, self.cols = rows, cols
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(cwd)
            os.execve(binary, [binary], env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        self.screen = pyte.Screen(cols, rows)
        self.stream = pyte.ByteStream(self.screen)

    def settle(self, seconds=0.5):
        end = time.time() + seconds
        while time.time() < end:
            if select.select([self.fd], [], [], 0.05)[0]:
                try:
                    self.stream.feed(os.read(self.fd, 65536))
                except OSError:
                    return

    def send(self, data, wait=0.4):
        if isinstance(data, str):
            data = data.encode()
        os.write(self.fd, data)
        self.settle(wait)

    def text(self):
        return "\n".join(self.screen.display)

    def close(self):
        try:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        except Exception:
            pass


# ───────────────────────── drawing the screen ─────────────────────────

# The 16 palette colours of the terminal the pictures pretend to be (used by the
# `default` theme, which leaves colours to the terminal). A dark "One Half" style palette.
ANSI = {
    "black": "282c34", "red": "e06c75", "green": "98c379", "brown": "e5c07b", "blue": "61afef",
    "magenta": "c678dd", "cyan": "56b6c2", "white": "dcdfe4",
    "brightblack": "5c6370", "brightred": "e06c75", "brightgreen": "98c379", "brightbrown": "e5c07b",
    "brightblue": "61afef", "brightmagenta": "c678dd", "brightcyan": "56b6c2", "brightwhite": "ffffff",
}
DEFAULT_FG, DEFAULT_BG = "dcdfe4", "282c34"


def font_candidates():
    return {
        "regular": ["/System/Library/Fonts/Menlo.ttc", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
                    "/usr/share/fonts/dejavu/DejaVuSansMono.ttf"],
        "bold": ["/System/Library/Fonts/Menlo.ttc", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf",
                 "/usr/share/fonts/dejavu/DejaVuSansMono-Bold.ttf"],
        "fallback": ["/Library/Fonts/Arial Unicode.ttf", "/System/Library/Fonts/Apple Symbols.ttf",
                     "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"],
    }


# Box-drawing characters are drawn as lines that fill the whole cell, like a terminal
# does, instead of using font glyphs (which leave gaps between rows). Each entry:
# (left, right, up, down, weight, rounded) with weight 1 = light, 2 = heavy.
BOX = {
    "─": (1, 1, 0, 0, 1, False), "│": (0, 0, 1, 1, 1, False),
    "┌": (0, 1, 0, 1, 1, False), "┐": (1, 0, 0, 1, 1, False), "└": (0, 1, 1, 0, 1, False), "┘": (1, 0, 1, 0, 1, False),
    "╭": (0, 1, 0, 1, 1, True), "╮": (1, 0, 0, 1, 1, True), "╰": (0, 1, 1, 0, 1, True), "╯": (1, 0, 1, 0, 1, True),
    "━": (1, 1, 0, 0, 2, False), "┃": (0, 0, 1, 1, 2, False),
    "┏": (0, 1, 0, 1, 2, False), "┓": (1, 0, 0, 1, 2, False), "┗": (0, 1, 1, 0, 2, False), "┛": (1, 0, 1, 0, 2, False),
}


class Renderer:
    def __init__(self, size=15, font_path=None):
        from fontTools.ttLib import TTFont, TTCollection  # noqa: F401  (glyph coverage checks)
        cands = font_candidates()
        regular = font_path or next(p for p in cands["regular"] if os.path.exists(p))
        bold = font_path or next(p for p in cands["bold"] if os.path.exists(p))
        self.fonts = {}
        self.fonts["regular"] = ImageFont.truetype(regular, size, index=0)
        self.fonts["bold"] = ImageFont.truetype(bold, size, index=1 if bold.endswith(".ttc") else 0)
        self.fallbacks = [ImageFont.truetype(p, size) for p in cands["fallback"] if os.path.exists(p)]
        self.coverage = {}
        self.cw = round(self.fonts["regular"].getlength("M"))
        ascent, descent = self.fonts["regular"].getmetrics()
        self.ch = ascent + descent + 3
        self.ascent = ascent

    def has_glyph(self, font, ch):
        key = (id(font), ch)
        if key not in self.coverage:
            try:
                mask = font.getmask(ch)
                # A missing glyph renders as the font's .notdef box or nothing; compare with a char that cannot exist.
                missing = font.getmask("\uffff")
                self.coverage[key] = bool(mask.getbbox()) and (mask.size != missing.size or bytes(mask) != bytes(missing))
            except Exception:
                self.coverage[key] = False
        return self.coverage[key]

    def pick(self, ch, bold):
        primary = self.fonts["bold" if bold else "regular"]
        for font in [primary, self.fonts["regular"], *self.fallbacks]:
            if self.has_glyph(font, ch):
                return font
        return primary

    def draw_box(self, d, ch, px, py, color):
        left, right, up, down, weight, rounded = BOX[ch]
        width = 1 if weight == 1 else 3
        cx, cy = px + self.cw // 2, py + self.ch // 2
        x1, y1 = px + self.cw - 1, py + self.ch - 1
        r = min(self.cw, self.ch) // 2 - 1
        if rounded:
            # Straight parts start where the arc ends.
            if right and down:
                d.arc([cx, cy, cx + 2 * r, cy + 2 * r], 180, 270, fill=color, width=width)
                d.line([cx + r, cy, x1, cy], fill=color, width=width)
                d.line([cx, cy + r, cx, y1], fill=color, width=width)
            elif left and down:
                d.arc([cx - 2 * r, cy, cx, cy + 2 * r], 270, 360, fill=color, width=width)
                d.line([px, cy, cx - r, cy], fill=color, width=width)
                d.line([cx, cy + r, cx, y1], fill=color, width=width)
            elif right and up:
                d.arc([cx, cy - 2 * r, cx + 2 * r, cy], 90, 180, fill=color, width=width)
                d.line([cx + r, cy, x1, cy], fill=color, width=width)
                d.line([cx, py, cx, cy - r], fill=color, width=width)
            else:
                d.arc([cx - 2 * r, cy - 2 * r, cx, cy], 0, 90, fill=color, width=width)
                d.line([px, cy, cx - r, cy], fill=color, width=width)
                d.line([cx, py, cx, cy - r], fill=color, width=width)
            return
        if left: d.line([px, cy, cx, cy], fill=color, width=width)
        if right: d.line([cx, cy, x1, cy], fill=color, width=width)
        if up: d.line([cx, py, cx, cy], fill=color, width=width)
        if down: d.line([cx, cy, cx, y1], fill=color, width=width)

    @staticmethod
    def rgb(name, default):
        if name == "default":
            name = default
        name = ANSI.get(name, name)
        return tuple(int(name[i:i + 2], 16) for i in (0, 2, 4))

    def draw(self, screen, title="gitgud", pad=14, bar=34):
        cols, rows = screen.columns, screen.lines
        w, h = cols * self.cw, rows * self.ch
        img = Image.new("RGB", (w, h), self.rgb("default", DEFAULT_BG))
        d = ImageDraw.Draw(img)

        for y in range(rows):
            row = screen.buffer[y]
            for x in range(cols):
                c = row[x]
                fg, bg = self.rgb(c.fg, DEFAULT_FG), self.rgb(c.bg, DEFAULT_BG)
                if c.reverse:
                    fg, bg = bg, fg
                px, py = x * self.cw, y * self.ch
                if bg != self.rgb("default", DEFAULT_BG):
                    d.rectangle([px, py, px + self.cw - 1, py + self.ch - 1], fill=bg)
                ch = c.data
                if ch in BOX:
                    self.draw_box(d, ch, px, py, fg)
                elif ch == "█":
                    d.rectangle([px, py, px + self.cw - 1, py + self.ch - 1], fill=fg)
                elif ch and ch != " ":
                    font = self.pick(ch, c.bold)
                    d.text((px, py + 1), ch, font=font, fill=fg)
                    if c.underscore:
                        d.line([px, py + self.ch - 3, px + self.cw, py + self.ch - 3], fill=fg)

        # A terminal-window frame around it, on a transparent background.
        win_w, win_h = w + 2 * pad, h + 2 * pad + bar
        out = Image.new("RGBA", (win_w + 24, win_h + 24), (0, 0, 0, 0))
        shadow = Image.new("RGBA", out.size, (0, 0, 0, 0))
        sd = ImageDraw.Draw(shadow)
        sd.rounded_rectangle([14, 20, 14 + win_w, 20 + win_h], radius=12, fill=(0, 0, 0, 90))
        from PIL import ImageFilter
        out = Image.alpha_composite(out, shadow.filter(ImageFilter.GaussianBlur(9)))
        window = Image.new("RGBA", (win_w, win_h), (0, 0, 0, 0))
        wd = ImageDraw.Draw(window)
        frame = self.rgb("default", DEFAULT_BG)
        wd.rounded_rectangle([0, 0, win_w - 1, win_h - 1], radius=12, fill=frame + (255,))
        bar_color = tuple(max(c - 8, 0) for c in frame)
        wd.rounded_rectangle([0, 0, win_w - 1, bar + 10], radius=12, fill=bar_color + (255,))
        wd.rectangle([0, bar - 6, win_w - 1, bar + 10], fill=frame + (255,))
        for i, color in enumerate(((255, 95, 86), (255, 189, 46), (39, 201, 63))):
            wd.ellipse([16 + i * 22, bar // 2 - 6, 28 + i * 22, bar // 2 + 6], fill=color + (255,))
        tfont = self.fonts["regular"]
        tw = tfont.getlength(title)
        wd.text(((win_w - tw) / 2, bar // 2 - 8), title, font=tfont, fill=(150, 154, 163, 255))
        window.paste(img, (pad, bar + pad))
        out.alpha_composite(window, (6, 6))
        return out


# ───────────────────────── the scenes ─────────────────────────

THEME_LIST = None  # filled from `gitgud --themes`


def all_themes(binary):
    out = subprocess.run([binary, "--themes"], capture_output=True, text=True).stdout
    names = []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[1] in ("dark", "light"):
            names.append(parts[0])
    return names


class Context:
    def __init__(self, args, work, tmp):
        self.args, self.work, self.tmp = args, work, tmp
        self.renderer = Renderer(args.size, args.font)

    def session(self, theme="default", rows=32, cols=120, extra_config="", cwd=None):
        home = tempfile.mkdtemp(dir=self.tmp)
        cfgdir = os.path.join(home, ".config", "gitgud")
        os.makedirs(cfgdir)
        with open(os.path.join(cfgdir, "config"), "w") as f:
            f.write(f"theme = {theme}\ncolors = truecolor\n{extra_config}")
        s = Session(self.args.binary, cwd or self.work, home, rows, cols)
        s.settle(1.6)
        return s

    def save(self, session, name, title="gitgud"):
        path = os.path.join(self.args.out, name + ".png")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        img = self.renderer.draw(session.screen, title)
        # A terminal picture has few distinct colours: 256 are indistinguishable and the file is 4x smaller.
        img.quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE).save(path, optimize=True)
        print(f"  {os.path.relpath(path, ROOT)}  ({os.path.getsize(path) // 1024} KB)")


def select_status_row(s, needle, tries=14):
    """Move the Status selection down until the highlighted row contains `needle`."""
    for _ in range(tries):
        for line in s.screen.display[2:16]:
            left = line[:s.cols // 3]  # only the Status pane: the diff next to it may mention the same name
            if "▶" in left and needle in left:
                return True
        s.send("j", 0.15)
    return False


def scene_overview(ctx, theme="default", name=None):
    s = ctx.session(theme, rows=36)
    select_status_row(s, "state.odin")
    s.settle(0.5)
    ctx.save(s, name or "overview")
    s.close()


def scene_branches(ctx):
    s = ctx.session(rows=36)
    s.send("2")  # Branches pane, Local tab: ↑ / ↓ show how far each branch is from its upstream
    for _ in range(4):
        if any("▶" in line and "feature" in line for line in s.screen.display[2:30]):
            break
        s.send("k", 0.2)
    s.settle(0.5)
    ctx.save(s, "branches")
    s.close()


def scene_commit_form(ctx):
    s = ctx.session()
    s.send("c", 0.6)
    s.send("Run one repository mutation at a time", 0.2)
    s.send("\t", 0.2)
    s.send("Stage, check out, commit, push and pull no longer overlap.", 0.2)
    s.send("\x1b\r", 0.2)
    s.send("A second keypress now reports \"Busy\" instead of racing.", 0.6)
    ctx.save(s, "commit-form")
    s.close()


def scene_discard(ctx):
    s = ctx.session(rows=36)
    for _ in range(14):  # select the src/ folder row
        if any("▶" in line and "src/" in line for line in s.screen.display[2:16]):
            break
        s.send("j", 0.15)
    s.send("d", 0.7)
    ctx.save(s, "discard")
    s.close()


def scene_staged_unstaged(ctx):
    s = ctx.session(rows=36)
    select_status_row(s, "buffer.odin")
    s.settle(0.6)
    ctx.save(s, "staged-unstaged")
    s.close()


def scene_filter(ctx):
    s = ctx.session(rows=36)
    s.send("/", 0.4)
    s.send("app", 0.7)
    ctx.save(s, "filter")
    s.close()


def scene_new_branch(ctx):
    s = ctx.session(rows=36)
    s.send("2", 0.4)
    s.send("n", 0.6)
    s.send("feature/stash-commands", 0.5)
    ctx.save(s, "new-branch")
    s.close()


def scene_amend(ctx):
    s = ctx.session(rows=36)
    s.send("A", 1.0)
    ctx.save(s, "amend")
    s.close()


def scene_stash_drop(ctx):
    s = ctx.session(rows=36)
    s.send("4", 0.5)
    s.send("d", 0.7)
    ctx.save(s, "stash-drop")
    s.close()


def scene_not_a_repo(ctx):
    empty = "/tmp/notes"  # a short, neutral path for the picture
    os.makedirs(empty, exist_ok=True)
    s = ctx.session(rows=28, cwd=empty)
    ctx.save(s, "not-a-repo")
    s.close()


def scene_zoom(ctx):
    s = ctx.session()
    s.send("z", 0.6)
    ctx.save(s, "zoom")
    s.close()


def scene_maximized(ctx):
    s = ctx.session()
    s.send("3")
    s.send(".", 0.6)
    ctx.save(s, "maximized")
    s.close()


def scene_help(ctx):
    s = ctx.session(rows=36)
    s.send("?", 0.6)
    ctx.save(s, "help")
    s.close()


def scene_palette(ctx):
    s = ctx.session()
    s.send("\x10", 0.7)
    ctx.save(s, "palette")
    s.send("push", 0.5)
    ctx.save(s, "palette-search")
    s.close()


def scene_palette_themes(ctx):
    s = ctx.session()
    s.send("\x10", 0.5)
    s.send("theme", 0.3)
    s.send("\r", 0.5)
    for _ in range(4):  # move to catppuccin-latte? no: a dark one a few steps down, previewed live
        s.send("\x1b[B", 0.25)
    s.settle(0.6)
    ctx.save(s, "palette-themes")
    s.close()


def scene_palette_shortcuts(ctx):
    s = ctx.session()
    s.send("\x10", 0.5)
    s.send("shortcuts", 0.3)
    s.send("\r", 0.5)
    s.send("commit", 0.4)
    ctx.save(s, "palette-shortcuts")
    s.send("\r", 0.4)
    s.send("\r", 0.5)
    ctx.save(s, "palette-capture")
    s.close()


def scene_palette_settings(ctx):
    s = ctx.session()
    s.send("\x10", 0.5)
    s.send("left", 0.3)
    s.send("\r", 0.5)
    s.send("\x1b[B", 0.5)
    ctx.save(s, "palette-width")
    s.close()


SCENES = {
    "overview": scene_overview,
    "branches": scene_branches,
    "commit-form": scene_commit_form,
    "discard": scene_discard,
    "staged-unstaged": scene_staged_unstaged,
    "filter": scene_filter,
    "new-branch": scene_new_branch,
    "amend": scene_amend,
    "stash-drop": scene_stash_drop,
    "not-a-repo": scene_not_a_repo,
    "zoom": scene_zoom,
    "maximized": scene_maximized,
    "help": scene_help,
    "palette": scene_palette,
    "palette-themes": scene_palette_themes,
    "palette-shortcuts": scene_palette_shortcuts,
    "palette-settings": scene_palette_settings,
}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--binary", default=os.path.join(ROOT, "build", "gitgud"))
    ap.add_argument("--out", default=os.path.join(ROOT, "docs", "screenshots"))
    ap.add_argument("--only", help="comma-separated scene names (default: all, or 'none' for only the themes); one of: " + ", ".join(SCENES))
    ap.add_argument("--themes", help="comma-separated theme names, or 'all' (default: all unless --only is given)")
    ap.add_argument("--size", type=int, default=15, help="font size in pixels")
    ap.add_argument("--font", help="monospace font file to use instead of the default")
    args = ap.parse_args()

    if not os.path.exists(args.binary):
        sys.exit(f"{args.binary} not found: run `bash build.sh release` first")

    tmp = tempfile.mkdtemp(prefix="gitgud-shots-")
    try:
        print("building the demo repository ...")
        work = make_demo(tmp)
        ctx = Context(args, work, tmp)

        scenes = [] if args.only == "none" else (args.only.split(",") if args.only else list(SCENES))
        for name in scenes:
            if name not in SCENES:
                sys.exit(f"unknown scene {name!r}; choose from: {', '.join(SCENES)}")
            print(f"scene {name}:")
            SCENES[name](ctx)

        want = args.themes if args.themes else ("all" if not args.only else "")
        if want:
            names = all_themes(args.binary) if want == "all" else want.split(",")
            print(f"themes ({len(names)}):")
            for t in names:
                scene_overview(ctx, t, name=f"themes/{t}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
