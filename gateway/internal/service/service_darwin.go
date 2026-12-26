//go:build darwin

package service

import (
	"errors"
	"fmt"
	"html"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// PlistPath returns where the LaunchAgent definition lives.
func PlistPath() (string, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(home, "Library", "LaunchAgents", Label+".plist"), nil
}

// Install writes the LaunchAgent for the running binary and starts it.
func Install(logPath string) (string, error) {
	exe, err := executable()
	if err != nil {
		return "", err
	}
	path, err := PlistPath()
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return "", err
	}
	if err := os.WriteFile(path, []byte(plistContent(exe, logPath)), 0o644); err != nil {
		return "", err
	}
	if err := Restart(); err != nil {
		return path, fmt.Errorf("installed %s but could not start it: %w", path, err)
	}
	return path, nil
}

// Uninstall stops the LaunchAgent and removes its definition.
func Uninstall() error {
	_ = bootout()
	path, err := PlistPath()
	if err != nil {
		return err
	}
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}

// Restart reloads the LaunchAgent definition.
func Restart() error {
	_ = bootout()
	path, err := PlistPath()
	if err != nil {
		return err
	}
	if _, err := os.Stat(path); err != nil {
		return errors.New("the LaunchAgent is not installed; run: cmux-harmony-gateway service install")
	}
	return run("launchctl", "bootstrap", domain(), path)
}

// Status reports whether the LaunchAgent is installed and loaded.
func Status() (Info, error) {
	path, err := PlistPath()
	if err != nil {
		return Info{}, err
	}
	st := Info{PlistPath: path}
	if _, err := os.Stat(path); err == nil {
		st.Installed = true
	} else if !errors.Is(err, os.ErrNotExist) {
		return st, err
	}
	out, err := exec.Command("launchctl", "print", domain()+"/"+Label).CombinedOutput()
	st.Loaded = err == nil
	if !st.Loaded {
		st.Detail = firstLine(strings.TrimSpace(string(out)))
	}
	return st, nil
}

func domain() string { return fmt.Sprintf("gui/%d", os.Getuid()) }

func bootout() error {
	return run("launchctl", "bootout", domain()+"/"+Label)
}

func run(name string, args ...string) error {
	out, err := exec.Command(name, args...).CombinedOutput()
	if err != nil {
		return fmt.Errorf("%s %s: %w: %s", name, strings.Join(args, " "), err, firstLine(strings.TrimSpace(string(out))))
	}
	return nil
}

func firstLine(s string) string {
	if i := strings.IndexByte(s, '\n'); i >= 0 {
		return s[:i]
	}
	return s
}

// executable returns the absolute, symlink-free path of the running binary,
// which launchd needs since it does not inherit the shell's PATH.
func executable() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	if real, err := filepath.EvalSymlinks(exe); err == nil {
		exe = real
	}
	abs, err := filepath.Abs(exe)
	if err != nil {
		return "", err
	}
	if strings.HasPrefix(abs, "/tmp/") || strings.Contains(abs, "/Temp/") {
		return "", fmt.Errorf("%s lives in a temporary folder; move it somewhere permanent first (e.g. ~/.local/bin)", abs)
	}
	return abs, nil
}

func plistContent(exe, logPath string) string {
	esc := html.EscapeString
	return fmt.Sprintf(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>%s</string>
    <key>ProgramArguments</key>
    <array>
        <string>%s</string>
        <string>run</string>
        <string>--no-qr</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>StandardOutPath</key>
    <string>%s</string>
    <key>StandardErrorPath</key>
    <string>%s</string>
</dict>
</plist>
`, esc(Label), esc(exe), esc(logPath), esc(logPath))
}
