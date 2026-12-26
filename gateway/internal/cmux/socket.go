package cmux

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// Endpoint is where a control socket lives.
type Endpoint struct {
	Network string // "unix" or "tcp"
	Address string
	Source  string // how the endpoint was chosen, for logs and `status`
	Exists  bool   // a socket file is present; always true for tcp
}

func (e Endpoint) String() string { return e.Address }

// Channels are cmux's pre-release channels, which use per-channel /tmp sockets.
var Channels = []string{"debug", "nightly", "rc", "staging"}

// ErrSocketNotFound is returned when no candidate control socket exists.
var ErrSocketNotFound = errors.New("cmux control socket not found")

// Explicit parses a user-supplied socket location: "tcp://host:port" (mainly
// for tests and tunnels), "unix:///path", or a bare absolute path.
func Explicit(s string) (Endpoint, error) {
	switch {
	case strings.HasPrefix(s, "tcp://"):
		addr := strings.TrimPrefix(s, "tcp://")
		if _, _, err := net.SplitHostPort(addr); err != nil {
			return Endpoint{}, fmt.Errorf("tcp endpoint must be host:port: %w", err)
		}
		return Endpoint{Network: "tcp", Address: addr, Source: "explicit", Exists: true}, nil
	case strings.HasPrefix(s, "unix://"):
		p := strings.TrimPrefix(s, "unix://")
		if !strings.HasPrefix(p, "/") {
			return Endpoint{}, errors.New("unix endpoint must be an absolute path")
		}
		return Endpoint{Network: "unix", Address: filepath.Clean(p), Source: "explicit", Exists: socketExists(p)}, nil
	}
	if strings.Contains(s, "://") {
		return Endpoint{}, fmt.Errorf("unsupported socket scheme %q (use tcp:// or unix://)", s)
	}
	if s == "" || !filepath.IsAbs(s) {
		return Endpoint{}, errors.New("socket path must be absolute")
	}
	return Endpoint{Network: "unix", Address: filepath.Clean(s), Source: "explicit", Exists: socketExists(s)}, nil
}

// Candidates lists the control sockets to try, in priority order. A non-empty
// explicit location wins; otherwise the endpoints cmux documents are probed:
// the state directory, the last-socket-path marker, the legacy /tmp socket and
// the per-channel sockets.
func Candidates(explicit string) []Endpoint {
	if explicit != "" {
		ep, err := Explicit(explicit)
		if err != nil {
			return nil
		}
		return []Endpoint{ep}
	}
	seen := map[string]bool{}
	var out []Endpoint
	add := func(path, source string) {
		if path == "" || seen[path] || runtime.GOOS == "windows" && !filepath.IsAbs(path) {
			return
		}
		seen[path] = true
		out = append(out, Endpoint{Network: "unix", Address: path, Source: source, Exists: socketExists(path)})
	}

	for _, key := range []string{"CMUX_SOCKET_PATH", "CMUX_SOCKET"} {
		if v := os.Getenv(key); v != "" {
			add(v, "env "+key)
		}
	}
	if home, err := os.UserHomeDir(); err == nil {
		state := filepath.Join(home, ".local", "state", "cmux")
		add(filepath.Join(state, "cmux.sock"), "state dir")
		add(filepath.Join(state, "cmux-"+strconv.Itoa(os.Getuid())+".sock"), "state dir (per-user)")
		if b, err := os.ReadFile(filepath.Join(state, "last-socket-path")); err == nil && len(b) < 4096 {
			if p := strings.TrimSpace(string(b)); filepath.IsAbs(p) && strings.HasSuffix(p, ".sock") {
				add(p, "last-socket-path marker")
			}
		}
	}
	add("/tmp/cmux.sock", "legacy /tmp")
	for _, ch := range Channels {
		add("/tmp/cmux-"+ch+".sock", "channel "+ch)
	}
	return out
}

// Resolver picks the endpoint to dial, re-running discovery on every attempt so
// the gateway keeps working across cmux restarts.
type Resolver struct {
	Explicit string
	Log      *slog.Logger
}

// Resolve returns the first candidate whose socket exists. With an explicit
// location it is returned even when missing so the dial error is visible.
func (r *Resolver) Resolve() (Endpoint, error) {
	cands := Candidates(r.Explicit)
	if len(cands) == 0 {
		return Endpoint{}, ErrSocketNotFound
	}
	for _, c := range cands {
		if c.Exists {
			return c, nil
		}
	}
	if r.Explicit != "" {
		return cands[0], nil
	}
	var paths []string
	for _, c := range cands {
		paths = append(paths, c.Address)
	}
	return Endpoint{}, fmt.Errorf("%w (looked in %s)", ErrSocketNotFound, strings.Join(paths, ", "))
}

// Dial opens a control-socket connection.
func Dial(ep Endpoint, timeout time.Duration) (net.Conn, error) {
	d := net.Dialer{Timeout: timeout}
	return d.DialContext(context.Background(), ep.Network, ep.Address)
}

func socketExists(path string) bool {
	st, err := os.Stat(path)
	if err != nil {
		return false
	}
	return st.Mode()&os.ModeSocket != 0
}
