// Package cli implements the cmux-harmony-gateway command line.
package cli

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/config"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/pairing"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/relay"
)

const usage = `cmux-harmony-gateway - relay between cmux (Mac) and cmux Harmony (HarmonyOS phone)

Usage:
  cmux-harmony-gateway run        Serve phones on the LAN and print the pairing QR code
  cmux-harmony-gateway pair       Print the pairing QR code and manual-entry details
  cmux-harmony-gateway token      Print the pairing token (--rotate replaces it)
  cmux-harmony-gateway status     Check the cmux socket and show connection details
  cmux-harmony-gateway service    install | uninstall | restart | status  (launchd)
  cmux-harmony-gateway version

Settings persist in the config file printed by "status".
`

var (
	errUsage = errors.New("usage")
	errHelp  = errors.New("help")
)

type env struct {
	stdout, stderr io.Writer
	version        string
}

// Main runs the command line and returns the process exit code.
func Main(args []string, stdout, stderr io.Writer, version string) int {
	e := &env{stdout: stdout, stderr: stderr, version: version}
	if len(args) == 0 {
		fmt.Fprint(stderr, usage)
		return 2
	}
	cmd, rest := args[0], args[1:]
	var err error
	switch cmd {
	case "run":
		err = e.runCmd(rest)
	case "pair":
		err = e.pairCmd(rest)
	case "token":
		err = e.tokenCmd(rest)
	case "status":
		err = e.statusCmd(rest)
	case "service":
		err = e.serviceCmd(rest)
	case "version", "--version", "-v":
		fmt.Fprintf(stdout, "cmux-harmony-gateway %s (protocol %d)\n", version, relay.Protocol)
		return 0
	case "help", "--help", "-h":
		fmt.Fprint(stdout, usage)
		return 0
	default:
		fmt.Fprintf(stderr, "unknown command %q\n\n%s", cmd, usage)
		return 2
	}
	switch {
	case err == nil:
		return 0
	case errors.Is(err, errHelp):
		return 0
	case errors.Is(err, errUsage):
		return 2
	default:
		fmt.Fprintf(stderr, "error: %v\n", err)
		return 1
	}
}

func (e *env) flagSet(name string) *flag.FlagSet {
	fs := flag.NewFlagSet(name, flag.ContinueOnError)
	fs.SetOutput(e.stderr)
	return fs
}

func parse(fs *flag.FlagSet, args []string) error {
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return errHelp
		}
		return err
	}
	if fs.NArg() > 0 {
		return fmt.Errorf("%w: unexpected argument %q", errUsage, fs.Arg(0))
	}
	return nil
}

func newLogger(level string, w io.Writer) (*slog.Logger, error) {
	var lvl slog.Level
	if err := lvl.UnmarshalText([]byte(level)); err != nil {
		return nil, fmt.Errorf("invalid --log-level %q", level)
	}
	return slog.New(slog.NewTextHandler(w, &slog.HandlerOptions{Level: lvl})), nil
}

// splitListen splits a listen address into the bind host and port.
func splitListen(addr string) (string, int, error) {
	host, portText, err := net.SplitHostPort(addr)
	if err != nil {
		return "", 0, fmt.Errorf("listen address must be host:port, got %q", addr)
	}
	port, err := strconv.Atoi(portText)
	if err != nil || port < 1 || port > 65535 {
		return "", 0, fmt.Errorf("invalid port in %q", addr)
	}
	return host, port, nil
}

// pickHost chooses the address phones are told to connect to.
func pickHost(advertise string) (string, []string, error) {
	if advertise != "" {
		return advertise, []string{advertise}, nil
	}
	hosts, err := pairing.LANHosts()
	if err != nil {
		return "", nil, err
	}
	if len(hosts) == 0 {
		return "", nil, errors.New("no LAN address found; pass --advertise-host")
	}
	return hosts[0], hosts, nil
}

func tokenHint(tok string) string {
	if len(tok) <= 8 {
		return tok
	}
	return tok[:4] + "…" + tok[len(tok)-4:]
}

func hostName() string {
	h, err := os.Hostname()
	if err != nil || h == "" {
		return "Mac"
	}
	if i := strings.IndexByte(h, '.'); i >= 0 {
		h = h[:i]
	}
	return h
}

func configPath() string {
	p, err := config.Path()
	if err != nil {
		return "gateway.json"
	}
	return p
}

func logPath() string {
	p, err := config.Path()
	if err != nil {
		return "gateway.log"
	}
	return filepath.Join(filepath.Dir(p), "gateway.log")
}
