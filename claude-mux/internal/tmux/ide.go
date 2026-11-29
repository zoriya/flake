package tmux

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"claude-mux/internal/paths"
	"claude-mux/internal/state"
)

// ConnectIDE connects every idle Claude of dir's project to the IDE listening on
// port (nvim's claudecode server). Claude only looks for an IDE during the 30s
// after it starts, so a session that outlived its nvim, or started before it,
// never finds the new one by itself; the only way in afterwards is `/ide`.
//
// Busy sessions, and ones with a half-typed prompt, are left alone: `/ide` would
// land in the middle of them. Warm-pool sessions are rebooted instead, since
// running `/ide` writes a transcript and would surface them in the picker; a
// fresh Claude finds the IDE on its own.
func (s *Server) ConnectIDE(dir string, port int) {
	submit := submitKeys()
	out, err := s.run("list-panes", "-a", "-F",
		"#{session_name}\t#{pane_id}\t#{window_id}\t#{pane_pid}\t#{"+sessionIDOption+"}")
	if err != nil {
		return
	}
	rewarm := false
	for _, ln := range strings.Split(out, "\n") {
		f := strings.SplitN(ln, "\t", 5)
		if len(f) != 5 || f[4] == "" || (f[0] != Slug(dir) && f[0] != s.warmSlug(dir)) {
			continue
		}
		if state.Get(f[4]) != "idle" || connectedTo(f[3], port) {
			continue
		}
		if f[0] == s.warmSlug(dir) {
			s.withoutUnlinkHook(func() { _, _ = s.run("kill-window", "-t", f[2]) })
			rewarm = true
			continue
		}
		s.selectIDE(f[1], submit)
	}
	if rewarm {
		s.Prewarm(dir)
	}
}

// selectIDE runs `/ide` in pane and picks Neovim in the dialog it opens.
func (s *Server) selectIDE(pane string, submit []string) {
	screen, err := s.run("capture-pane", "-p", "-e", "-t", pane)
	if err != nil || !promptEmpty(screen) {
		return
	}
	// The trailing space closes the slash-command autocomplete, which would
	// otherwise swallow the submit key.
	_, _ = s.run("send-keys", "-t", pane, "-l", "/ide ")
	time.Sleep(300 * time.Millisecond)
	_, _ = s.run(append([]string{"send-keys", "-t", pane}, submit...)...)

	var rows []string
	for i := 0; i < 20 && rows == nil; i++ {
		time.Sleep(150 * time.Millisecond)
		screen, _ = s.run("capture-pane", "-p", "-t", pane)
		rows = ideRows(screen)
	}
	cursor, target := -1, -1
	for i, r := range rows {
		if strings.Contains(r, "❯") {
			cursor = i
		}
		label := strings.TrimSpace(strings.NewReplacer("❯", "", "✔", "").Replace(r))
		if target == -1 && strings.HasPrefix(label, "Neovim") && !strings.Contains(r, "✔") {
			target = i
		}
	}
	if cursor == -1 || target == -1 {
		_, _ = s.run("send-keys", "-t", pane, "Escape")
		return
	}
	for ; cursor > target; cursor-- {
		_, _ = s.run("send-keys", "-t", pane, "Up")
	}
	for ; cursor < target; cursor++ {
		_, _ = s.run("send-keys", "-t", pane, "Down")
	}
	_, _ = s.run("send-keys", "-t", pane, "Enter")
}

// promptEmpty reports whether Claude's prompt (the last `❯` line on screen) holds
// nothing but its dimmed placeholder.
func promptEmpty(screen string) bool {
	lines := strings.Split(screen, "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		l := strings.TrimPrefix(lines[i], "\x1b[39m")
		if rest, ok := strings.CutPrefix(l, "❯\u00a0"); ok {
			rest = strings.TrimSpace(rest)
			return rest == "" || strings.HasPrefix(rest, "\x1b[2m") || rest == "\x1b[0m"
		}
	}
	return false
}

// ideRows returns the option rows of the `/ide` dialog on screen, or nil while it
// has not painted yet. The IDEs whose workspace does not match are listed after
// the options and cannot be picked, so they are not rows.
func ideRows(screen string) []string {
	lines := strings.Split(screen, "\n")
	start := -1
	for i, l := range lines {
		if strings.TrimSpace(l) == "Select IDE" {
			start = i
		}
	}
	if start == -1 || !strings.Contains(screen, "Esc to cancel") {
		return nil
	}
	var rows []string
	for _, l := range lines[start+1:] {
		t := strings.TrimSpace(l)
		if strings.HasPrefix(t, "Tip:") || strings.HasPrefix(t, "Found ") || strings.HasPrefix(t, "Enter to confirm") {
			break
		}
		if t == "" || strings.HasPrefix(t, "Connect to an IDE") {
			continue
		}
		rows = append(rows, l)
	}
	return rows
}

// connectedTo reports whether process pid holds an established TCP connection to
// localhost:port. It reads /proc, so it always says no off Linux; the `/ide`
// dialog then shows the IDE already ticked and selectIDE backs out.
func connectedTo(pid string, port int) bool {
	fds, err := os.ReadDir(filepath.Join("/proc", pid, "fd"))
	if err != nil {
		return false
	}
	inodes := map[string]bool{}
	for _, fd := range fds {
		if l, err := os.Readlink(filepath.Join("/proc", pid, "fd", fd.Name())); err == nil {
			if ino, ok := strings.CutPrefix(l, "socket:["); ok {
				inodes[strings.TrimSuffix(ino, "]")] = true
			}
		}
	}
	suffix := fmt.Sprintf(":%04X", port)
	for _, name := range []string{"/proc/net/tcp", "/proc/net/tcp6"} {
		f, err := os.Open(name)
		if err != nil {
			continue
		}
		sc := bufio.NewScanner(f)
		for sc.Scan() {
			// sl local_address rem_address st ... inode
			fs := strings.Fields(sc.Text())
			if len(fs) > 9 && strings.HasSuffix(fs[2], suffix) && fs[3] == "01" && inodes[fs[9]] {
				f.Close()
				return true
			}
		}
		f.Close()
	}
	return false
}

// submitKeys returns the tmux keys that submit Claude's prompt: whatever
// keybindings.json binds to chat:submit, else Enter.
func submitKeys() []string {
	var cfg struct {
		Bindings []struct {
			Context  string            `json:"context"`
			Bindings map[string]string `json:"bindings"`
		} `json:"bindings"`
	}
	data, err := os.ReadFile(filepath.Join(paths.ClaudeConfigDir(), "keybindings.json"))
	if err != nil || json.Unmarshal(data, &cfg) != nil {
		return []string{"Enter"}
	}
	var chords []string
	for _, b := range cfg.Bindings {
		if b.Context != "Chat" {
			continue
		}
		for chord, action := range b.Bindings {
			if action == "chat:submit" {
				chords = append(chords, chord)
			}
		}
	}
	if len(chords) == 0 {
		return []string{"Enter"}
	}
	sort.Strings(chords)
	var keys []string
	for _, k := range strings.Fields(chords[0]) {
		parts := strings.Split(k, "+")
		var b strings.Builder
		for _, m := range parts[:len(parts)-1] {
			switch m {
			case "ctrl":
				b.WriteString("C-")
			case "shift":
				b.WriteString("S-")
			case "alt", "meta", "opt":
				b.WriteString("M-")
			}
		}
		key := parts[len(parts)-1]
		switch key {
		case "enter", "return":
			key = "Enter"
		case "escape", "esc":
			key = "Escape"
		case "tab":
			key = "Tab"
		case "space":
			key = "Space"
		}
		b.WriteString(key)
		keys = append(keys, b.String())
	}
	return keys
}
