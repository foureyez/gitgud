package app

import "core:encoding/base64"
import "core:os"
import "core:strings"
import "core:time"

import "../git"

// Copying to the clipboard, as far as a terminal program can.
//
//  * On your own machine the platform's clipboard tool is used (pbcopy, clip,
//    wl-copy, xclip, xsel): it works in every terminal.
//  * Over ssh a clipboard tool would fill the *remote* machine's clipboard, and
//    if there is no tool at all, the text is sent to the terminal itself with the
//    OSC 52 escape sequence, which iTerm2, kitty, WezTerm, Windows Terminal,
//    Alacritty, foot and most others (and tmux, with `set-clipboard on`) turn
//    into a local clipboard write. Terminals that ignore it (Terminal.app, the
//    VS Code terminal by default) just do nothing.

// clipboard_commands lists the clipboard tools to try on this system, best first.
// Over ssh it is empty: the local terminal has to do the copying (OSC 52).
clipboard_commands :: proc(wayland, over_ssh: bool) -> [][]string {
	if over_ssh { return nil }
	list := make([dynamic][]string, context.temp_allocator)
	when ODIN_OS == .Darwin {
		append(&list, CMD_PBCOPY)
	} else when ODIN_OS == .Windows {
		append(&list, CMD_CLIP)
	} else {
		if wayland { append(&list, CMD_WL_COPY) }
		append(&list, CMD_XCLIP)
		append(&list, CMD_XSEL)
		if !wayland { append(&list, CMD_WL_COPY) }
	}
	return list[:]
}

@(private = "file")
CMD_PBCOPY := []string{"pbcopy"}
@(private = "file")
CMD_CLIP := []string{"clip"}
@(private = "file")
CMD_WL_COPY := []string{"wl-copy"}
@(private = "file")
CMD_XCLIP := []string{"xclip", "-selection", "clipboard"}
@(private = "file")
CMD_XSEL := []string{"xsel", "--clipboard", "--input"}

// osc52_sequence is the escape sequence that asks the terminal to put `text` on
// the system clipboard ("c").
osc52_sequence :: proc(text: string, allocator := context.temp_allocator) -> string {
	encoded, _ := base64.encode(transmute([]byte)text, allocator = context.temp_allocator)
	return strings.concatenate({"\x1b]52;c;", encoded, "\a"}, allocator)
}

// clipboard_run pipes text into a clipboard tool and waits for it.
@(private = "file")
clipboard_run :: proc(command: []string, text: string) -> bool {
	r, w, perr := os.pipe()
	if perr != nil { return false }
	proc_, err := os.process_start(os.Process_Desc{command = command, stdin = r})
	os.close(r)
	if err != nil { // the tool is not installed
		os.close(w)
		return false
	}
	_, _ = os.write_string(w, text)
	os.close(w)
	state, werr := os.process_wait(proc_, 3 * time.Second)
	if werr != nil { _ = os.process_kill(proc_) } // wedged: do not wait for it forever
	return werr == nil && state.success && state.exit_code == 0
}

// clipboard_copy puts text on the clipboard with a local tool, if there is one
// and we are not over ssh. When it returns false the caller falls back to OSC 52.
// Runs on a worker thread.
clipboard_copy :: proc(text: string) -> bool {
	_, wayland := os.lookup_env("WAYLAND_DISPLAY", context.temp_allocator)
	_, ssh_tty := os.lookup_env("SSH_TTY", context.temp_allocator)
	_, ssh_conn := os.lookup_env("SSH_CONNECTION", context.temp_allocator)
	for command in clipboard_commands(wayland, ssh_tty || ssh_conn) {
		if clipboard_run(command, text) { return true }
	}
	return false
}

// copy_selected copies what identifies the selected item of the list you are
// looking at: the full hash of a commit, the name of a branch or tag, the path
// of a file or folder, the name of a stash. It runs off the UI thread.
copy_selected :: proc(state: ^App_State) {
	text, label := copy_target(state)
	if text == "" { return }
	run_job(state, Job{kind = .Copy, dir = state.repo_dir, ref = text, key = label})
}

// copy_target is the text to copy and a short description of it for the status line.
copy_target :: proc(state: ^App_State) -> (text, label: string) {
	#partial switch context_pane(state) {
	case .Status:
		v := &state.views[.Status]
		if folder := view_selected_folder(v); folder != "" { return folder, folder }
		s, ok := v.source.(git.Status)
		sel := view_selected_src(v)
		if !ok || sel < 0 || sel >= len(s.entries) { return }
		return s.entries[sel].path, s.entries[sel].path
	case .Branches:
		r, ok := selected_ref(state)
		if !ok { return }
		return r.name, r.name
	case .Stash:
		v := &state.views[.Stashes]
		l, ok := v.source.(git.Stash_List)
		sel := view_selected_src(v)
		if !ok || sel < 0 || sel >= len(l.stashes) { return }
		return l.stashes[sel].ref, l.stashes[sel].ref
	case .Commits:
		v := &state.views[.Commits]
		l, ok := v.source.(git.Commit_List)
		sel := view_selected_src(v)
		if !ok || sel < 0 || sel >= len(l.commits) { return }
		return l.commits[sel].hash, git.commit_short(l.commits[sel])
	}
	return
}
