#!/usr/bin/env python3
"""Generate the documentation screenshots from the real gitgud binary, drawn by Ghostty.

It builds a demo repository, runs gitgud in a pseudo-terminal and feeds it keys (the
screen is also read with pyte, so scenes can wait for what they need). Everything the
app writes is mirrored into a real Ghostty window, which is then captured with
`screencapture`. Nothing is mocked and no font is faked: every image is what a modern
terminal really draws.

    python3 -m venv /tmp/shotenv && /tmp/shotenv/bin/pip install pillow pyte pyobjc-framework-Quartz
    bash build.sh release
    /tmp/shotenv/bin/python tools/screenshots.py                 # everything
    /tmp/shotenv/bin/python tools/screenshots.py --only overview,palette
    /tmp/shotenv/bin/python tools/screenshots.py --only none --themes nord,dracula

Requirements: macOS, Ghostty (1.3 or newer) in /Applications, and Screen Recording
permission for the app you run this from (System Settings > Privacy & Security). Each
picture opens its own Ghostty instance with a private config, so your own Ghostty
windows and settings are not touched; keep the screen unlocked and do not cover the
new window while the tool runs.

The pictures are written to docs/screenshots/.
"""
import argparse
import errno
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
import Quartz
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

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
        self.log = bytearray()  # everything the app has written so far
        self.mirror = None  # a Viewer that shows the same bytes

    def settle(self, seconds=0.5):
        end = time.time() + seconds
        while time.time() < end:
            if select.select([self.fd], [], [], 0.05)[0]:
                try:
                    data = os.read(self.fd, 65536)
                except OSError:
                    return
                self.stream.feed(data)
                self.log.extend(data)
                if self.mirror:
                    self.mirror.write(data)

    def send(self, data, wait=0.4):
        if isinstance(data, str):
            data = data.encode()
        os.write(self.fd, data)
        self.settle(wait)

    def text(self):
        return "\n".join(self.screen.display)

    def close(self):
        if self.mirror:
            self.mirror.close()
        try:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        except Exception:
            pass


# ───────────────────────── Ghostty ─────────────────────────

GHOSTTY_APP = "/Applications/Ghostty.app"


class CaptureError(Exception):
    """A window that did not show up or could not be captured; usually transient, so the picture is retried."""


OPEN_VIEWERS = []  # every Viewer not yet closed, so a failed attempt can clean up after itself


def ghostty_windows(pid):
    """The on-screen, normal-level windows of a process, as (window id, width, height in points)."""
    found = []
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, Quartz.kCGNullWindowID):
        if w.get("kCGWindowOwnerPID") == pid and w.get("kCGWindowLayer") == 0:
            b = w["kCGWindowBounds"]
            if b["Width"] > 100 and b["Height"] > 100:
                found.append((w["kCGWindowNumber"], b["Width"], b["Height"]))
    return found


class Viewer:
    """A private Ghostty instance showing the bytes it is given, like a terminal showing a program.

    The window runs `cat` on a FIFO that the Session writes the app's output to, so what
    Ghostty draws is exactly what the app printed.
    """

    def __init__(self, tmp, rows, cols, args):
        self.rows, self.cols = rows, cols
        self.dir = tempfile.mkdtemp(dir=tmp)
        self.fifo = os.path.join(self.dir, "stream")
        os.mkfifo(self.fifo)
        size_file = os.path.join(self.dir, "size")
        script = os.path.join(self.dir, "viewer.sh")
        with open(script, "w") as f:
            # Report the real grid size once the window has settled, then show the stream.
            # `-echo` alone looks like a password prompt to Ghostty, which would draw a padlock; `-icanon` avoids that.
            f.write(f"#!/bin/sh\nsleep 1\nstty -echo -icanon\nstty size > '{size_file}'\nexec cat '{self.fifo}'\n")
        os.chmod(script, 0o755)
        conf = os.path.join(self.dir, "ghostty.conf")
        lines = [
            "config-default-files = false",
            f"command = {script}",
            f"theme = {args.ghostty_theme}",
            f"font-size = {args.font_size}",
            f"window-width = {cols + 6}",  # window managers (tiling ones, e.g. AeroSpace) may make it bigger: the
            f"window-height = {rows + 4}",  # app only uses its top-left corner and the rest is cropped away
            "window-padding-x = 10",
            "window-padding-y = 8",
            "macos-titlebar-style = transparent",
            "window-theme = dark",
            "title = gitgud",
            "cursor-style = block",
            "cursor-style-blink = false",
            "background-opacity = 1",
            "confirm-close-surface = false",
            "resize-overlay = never",
            "window-save-state = never",
            "quit-after-last-window-closed = true",
            "auto-update = off",
            "shell-integration = none",
            "macos-auto-secure-input = false",  # no padlock over the status bar when a password field has focus
            "macos-secure-input-indication = false",
        ]
        if args.font_family:
            lines.append(f"font-family = {args.font_family}")
        with open(conf, "w") as f:
            f.write("\n".join(lines) + "\n")

        subprocess.run(["open", "-n", "-a", GHOSTTY_APP, "--args", f"--config-file={conf}"], check=True)
        self.pid = self._find_pid(conf)
        self.fd = self._open_fifo()
        OPEN_VIEWERS.append(self)
        self.window = self._wait_window(size_file)

    @staticmethod
    def _find_pid(conf):
        for _ in range(100):
            out = subprocess.run(["pgrep", "-f", "--", f"--config-file={conf}"], capture_output=True, text=True).stdout.split()
            if out:
                return int(out[0])
            time.sleep(0.1)
        raise SystemExit("Ghostty did not start (is it installed in /Applications?)")

    def _open_fifo(self):
        for _ in range(200):  # the window's `cat` opens the other end when it is up
            try:
                return os.open(self.fifo, os.O_WRONLY | os.O_NONBLOCK)
            except OSError as e:
                if e.errno != errno.ENXIO:
                    raise
                time.sleep(0.1)
        raise CaptureError("the Ghostty window did not open its terminal")

    def _wait_window(self, size_file):
        flags = fcntl.fcntl(self.fd, fcntl.F_GETFL)
        fcntl.fcntl(self.fd, fcntl.F_SETFL, flags & ~os.O_NONBLOCK)
        for _ in range(100):
            wins = ghostty_windows(self.pid)
            if wins and os.path.exists(size_file) and open(size_file).read().strip():
                break
            time.sleep(0.1)
        else:
            raise CaptureError("no Ghostty window appeared; is Screen Recording permission granted and the screen unlocked?")
        rows, cols = map(int, open(size_file).read().split())
        if rows < self.rows or cols < self.cols:
            raise SystemExit(
                f"the Ghostty window is {cols}x{rows} cells but the app needs {self.cols}x{self.rows}: "
                "the screen is too small for it; use a smaller --font-size"
            )
        self.window_width_pt = wins[0][1]
        return wins[0][0]

    def calibrate(self, tmp_png):
        """Find where the app's rows x cols cells are inside the (possibly larger) window."""
        fill = "\x1b[0m\x1b[?1049l\x1b[2J\x1b[48;2;255;0;255m"
        fill += "".join(f"\x1b[{r};1H" + " " * self.cols for r in range(1, self.rows + 1)) + "\x1b[0m"
        self.write(fill.encode())
        time.sleep(0.8)
        img = self.capture(tmp_png)
        r, g, b, _ = img.split()
        mask = ImageChops.multiply(
            ImageChops.multiply(r.point(lambda v: 255 if v > 200 else 0), g.point(lambda v: 255 if v < 80 else 0)),
            b.point(lambda v: 255 if v > 200 else 0),
        )
        self.crop = mask.getbbox()
        if not self.crop:
            raise SystemExit("could not find the terminal grid in the capture")
        self.scale = img.width / self.window_width_pt

    def write(self, data):
        os.write(self.fd, data)

    def show(self, log):
        """Start from a clean terminal and replay everything the app has printed."""
        self.write(b"\x1b[0m\x1b[?1049l\x1b[2J\x1b[3J\x1b[H" + bytes(log))

    def capture(self, path):
        for _ in range(8):
            wins = ghostty_windows(self.pid)
            if wins:
                self.window = wins[0][0]
                done = subprocess.run(["screencapture", "-x", "-o", f"-l{self.window}", path], capture_output=True)
                if done.returncode == 0 and os.path.exists(path) and os.path.getsize(path) > 1000:
                    return Image.open(path).convert("RGBA")
            time.sleep(0.6)
        raise CaptureError("screencapture produced nothing: is Screen Recording permission granted and the screen unlocked?")

    def close(self):
        if self in OPEN_VIEWERS:
            OPEN_VIEWERS.remove(self)
        try:
            os.close(self.fd)
        except OSError:
            pass
        for _ in range(30):  # `cat` ends with the FIFO, which closes the window and quits this instance
            try:
                os.kill(self.pid, 0)
            except OSError:
                break
            time.sleep(0.1)
        else:
            os.kill(self.pid, signal.SIGTERM)
        shutil.rmtree(self.dir, ignore_errors=True)


TITLE_FONT = "/System/Library/Fonts/Helvetica.ttc"


def decorate(grid, scale, title="gitgud"):
    """Put the terminal grid in a macOS-style window: title bar, rounded corners and a soft shadow."""
    px = lambda points: round(points * scale)
    bg = grid.getpixel((2, 2))[:3]
    luma = 0.2126 * bg[0] + 0.7152 * bg[1] + 0.0722 * bg[2]
    bar_h, radius, margin = px(30), px(10), px(28)
    w, h = grid.width, grid.height + bar_h
    win = Image.new("RGBA", (w, h), bg + (255,))
    win.paste(grid, (0, bar_h))
    d = ImageDraw.Draw(win)
    for i, colour in enumerate(("#ff5f57", "#febc2e", "#28c840")):
        cx, cy, r = px(18) + i * px(20), bar_h // 2, px(6)
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=colour)
    font = ImageFont.truetype(TITLE_FONT, px(13))
    ink = (70, 70, 70) if luma > 140 else (150, 150, 150)
    d.text((w // 2, bar_h // 2), title, font=font, fill=ink, anchor="mm")
    mask = Image.new("L", win.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), radius, fill=255)
    win.putalpha(mask)
    # A hairline so a window never melts into a page of the same colour.
    line = (255, 255, 255, 40) if luma <= 140 else (0, 0, 0, 40)
    ImageDraw.Draw(win).rounded_rectangle((0, 0, w - 1, h - 1), radius, outline=line, width=max(1, px(0.5)))

    canvas = Image.new("RGBA", (w + 2 * margin, h + 2 * margin), (0, 0, 0, 0))
    shadow = Image.new("L", canvas.size, 0)
    shadow.paste(mask.point(lambda a: int(a * 0.5)), (margin, margin + margin // 3))
    shadow = shadow.filter(ImageFilter.GaussianBlur(margin / 2.4))
    canvas.paste(Image.new("RGBA", canvas.size, (0, 0, 0, 255)), (0, 0), shadow)
    canvas.alpha_composite(win, (margin, margin))
    return canvas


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

    def session(self, theme="default", rows=32, cols=120, extra_config="", cwd=None):
        home = tempfile.mkdtemp(dir=self.tmp)
        cfgdir = os.path.join(home, ".config", "gitgud")
        os.makedirs(cfgdir)
        with open(os.path.join(cfgdir, "config"), "w") as f:
            f.write(f"theme = {theme}\ncolors = truecolor\n{extra_config}")
        s = Session(self.args.binary, cwd or self.work, home, rows, cols)
        s.mirror = Viewer(self.tmp, rows, cols, self.args)
        s.mirror.calibrate(os.path.join(self.tmp, "calibrate.png"))
        s.mirror.show(b"")
        s.settle(1.6)
        s.mirror.show(s.log)  # everything printed while the window was starting
        time.sleep(0.4)
        return s

    def save(self, session, name, title="gitgud"):
        path = os.path.join(self.args.out, name + ".png")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        session.settle(0.4)
        time.sleep(0.5)  # let Ghostty draw what it was sent
        viewer = session.mirror
        shot = viewer.capture(os.path.join(self.tmp, "capture.png"))
        img = decorate(shot.crop(viewer.crop), viewer.scale, title)
        limit = 1000 if name.startswith("themes/") else 1700  # the gallery shows themes small
        if img.width > limit:
            img = img.resize((limit, round(img.height * limit / img.width)), Image.LANCZOS)
        # Terminal text has few distinct colours: 256 look the same and the file is much smaller.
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


def scene_palette(ctx):
    s = ctx.session()
    s.send("\x10", 0.7)
    ctx.save(s, "palette")
    s.close()


SCENES = {
    "overview": scene_overview,
    "palette": scene_palette,
}


def attempt(scene, *args, **kwargs):
    """Run a scene, trying again when a window could not be captured."""
    for n in range(1, 4):
        try:
            return scene(*args, **kwargs)
        except CaptureError as e:
            print(f"  attempt {n} failed: {e}")
            for v in list(OPEN_VIEWERS):
                v.close()
    sys.exit("giving up: the window could not be captured three times")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--binary", default=os.path.join(ROOT, "build", "gitgud"))
    ap.add_argument("--out", default=os.path.join(ROOT, "docs", "screenshots"))
    ap.add_argument("--only", help="comma-separated scene names (default: all, or 'none' for only the themes); one of: " + ", ".join(SCENES))
    ap.add_argument("--themes", help="comma-separated theme names, or 'all' (default: all unless --only is given)")
    ap.add_argument("--font-size", type=int, default=14, help="Ghostty font size in points")
    ap.add_argument("--font-family", help="font family for Ghostty (default: its built-in JetBrains Mono)")
    ap.add_argument("--ghostty-theme", default="One Half Dark", help="Ghostty colour theme for the terminal's own 16 colours")
    args = ap.parse_args()

    if not os.path.isdir(GHOSTTY_APP):
        sys.exit(f"{GHOSTTY_APP} not found: the pictures are drawn by Ghostty")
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
            attempt(SCENES[name], ctx)

        want = args.themes if args.themes else ("all" if not args.only else "")
        if want:
            names = all_themes(args.binary) if want == "all" else want.split(",")
            print(f"themes ({len(names)}):")
            for t in names:
                attempt(scene_overview, ctx, t, name=f"themes/{t}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
