package cli

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmux"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/config"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/service"
)

// capabilitiesNeeded are the cmux capabilities the phone app relies on.
var capabilitiesNeeded = []string{"terminal.replay.v1", "terminal.render_grid.v1", "feed.v1"}

func (e *env) statusCmd(args []string) error {
	fs := e.flagSet("status")
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	socket := fs.String("cmux-socket", cfg.SocketPath, "explicit cmux control socket path")
	password := fs.String("cmux-password", os.Getenv(EnvCmuxPassword), "cmux socket password (Password mode)")
	if err := parse(fs, args); err != nil {
		return err
	}
	token, err := cfg.EnsureToken()
	if err != nil {
		return err
	}

	fmt.Fprintf(e.stdout, "Config      %s\n", configPath())
	fmt.Fprintf(e.stdout, "Listen      %s\n", cfg.Listen)
	fmt.Fprintf(e.stdout, "Token       %s\n", tokenHint(token))

	fmt.Fprintln(e.stdout, "cmux sockets:")
	candidates := cmux.Candidates(*socket)
	if len(candidates) == 0 {
		fmt.Fprintln(e.stdout, "  none")
	}
	for _, c := range candidates {
		mark := "-"
		if c.Exists {
			mark = "ok"
		}
		fmt.Fprintf(e.stdout, "  [%-2s] %s   (%s)\n", mark, c.Address, c.Source)
	}

	ep, err := (&cmux.Resolver{Explicit: *socket}).Resolve()
	if err != nil {
		fmt.Fprintln(e.stdout, "\ncmux is not running, or its control socket is not in any of these places.")
		return err
	}
	fmt.Fprintf(e.stdout, "\nProbing %s ...\n", ep.Address)
	raw, err := cmux.Probe(ep, *password, 5*time.Second)
	if err != nil {
		return err
	}
	var st struct {
		MacDisplayName   string   `json:"mac_display_name"`
		MacAppVersion    string   `json:"mac_app_version"`
		TerminalFidelity string   `json:"terminal_fidelity"`
		WorkspaceCount   int      `json:"workspace_count"`
		Capabilities     []string `json:"capabilities"`
	}
	if err := json.Unmarshal(raw, &st); err != nil {
		return fmt.Errorf("unexpected mobile.host.status payload: %w", err)
	}

	have := map[string]bool{}
	for _, c := range st.Capabilities {
		have[c] = true
	}
	var missing []string
	for _, c := range capabilitiesNeeded {
		if !have[c] {
			missing = append(missing, c)
		}
	}
	fmt.Fprintln(e.stdout, "cmux answered:")
	fmt.Fprintf(e.stdout, "  Mac           %s\n", orUnknown(st.MacDisplayName))
	fmt.Fprintf(e.stdout, "  cmux version  %s\n", orUnknown(st.MacAppVersion))
	fmt.Fprintf(e.stdout, "  Workspaces    %d\n", st.WorkspaceCount)
	fmt.Fprintf(e.stdout, "  Terminal      %s\n", orUnknown(st.TerminalFidelity))
	fmt.Fprintf(e.stdout, "  Capabilities  %d advertised\n", len(st.Capabilities))
	if len(missing) > 0 {
		fmt.Fprintf(e.stdout, "  WARNING: this cmux does not advertise %s; the app may not work fully.\n", strings.Join(missing, ", "))
	}

	svc, err := service.Status()
	switch {
	case errors.Is(err, service.ErrUnsupported):
	case err != nil:
		return err
	case !svc.Installed:
		fmt.Fprintln(e.stdout, "Service     not installed (run: cmux-harmony-gateway service install)")
	case svc.Loaded:
		fmt.Fprintf(e.stdout, "Service     running (%s)\n", svc.PlistPath)
	default:
		fmt.Fprintf(e.stdout, "Service     installed but not running (%s)\n", svc.PlistPath)
	}
	return nil
}

func orUnknown(s string) string {
	if s == "" {
		return "unknown"
	}
	return s
}
