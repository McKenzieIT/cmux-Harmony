package cli

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/config"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/pairing"
)

func run(t *testing.T, version string, args ...string) (int, string, string) {
	t.Helper()
	var out, errOut bytes.Buffer
	code := Main(args, &out, &errOut, version)
	return code, out.String(), errOut.String()
}

func TestVersionAndUsage(t *testing.T) {
	if code, out, _ := run(t, "1.2.3", "version"); code != 0 || !strings.Contains(out, "cmux-harmony-gateway 1.2.3") {
		t.Fatalf("version = %d %q", code, out)
	}
	if code, out, _ := run(t, "dev", "--help"); code != 0 || !strings.Contains(out, "Usage:") {
		t.Fatalf("help = %d %q", code, out)
	}
	if code, _, errOut := run(t, "dev"); code != 2 || !strings.Contains(errOut, "Usage:") {
		t.Fatalf("no args = %d %q", code, errOut)
	}
	if code, _, errOut := run(t, "dev", "bogus"); code != 2 || !strings.Contains(errOut, "unknown command") {
		t.Fatalf("bogus = %d %q", code, errOut)
	}
}

func TestTokenPersistsAndRotates(t *testing.T) {
	t.Setenv(config.EnvConfigDir, t.TempDir())
	code, out, _ := run(t, "dev", "token")
	if code != 0 {
		t.Fatalf("token exit %d", code)
	}
	first := strings.TrimSpace(out)
	_, out, _ = run(t, "dev", "token")
	if strings.TrimSpace(out) != first {
		t.Fatal("token should be stable until rotated")
	}
	_, out, _ = run(t, "dev", "token", "--rotate")
	if rotated := strings.TrimSpace(out); rotated == first || len(rotated) != len(first) {
		t.Fatalf("rotate produced %q", rotated)
	}
}

func TestPairJSON(t *testing.T) {
	t.Setenv(config.EnvConfigDir, t.TempDir())
	code, out, _ := run(t, "dev", "token")
	if code != 0 {
		t.Fatalf("token exit %d", code)
	}
	token := strings.TrimSpace(out)

	code, out, errOut := run(t, "dev", "pair", "--json", "--advertise-host", "192.168.1.9")
	if code != 0 {
		t.Fatalf("pair exit %d: %s", code, errOut)
	}
	var p pairOutput
	if err := json.Unmarshal([]byte(out), &p); err != nil {
		t.Fatalf("pair --json printed %q: %v", out, err)
	}
	if p.Token != token || p.Host != "192.168.1.9" || p.Port != 9477 || p.Name == "" {
		t.Fatalf("pair output = %+v", p)
	}
	info, err := pairing.Parse(p.URI)
	if err != nil || info.Token != token || info.Host != p.Host || info.Port != p.Port || info.Name != p.Name {
		t.Fatalf("pairing link does not round-trip: %+v %v", info, err)
	}
}

func TestPairHumanReadable(t *testing.T) {
	t.Setenv(config.EnvConfigDir, t.TempDir())
	code, out, _ := run(t, "dev", "pair", "--advertise-host", "10.1.1.1")
	if code != 0 || !strings.Contains(out, "scan this code") || !strings.Contains(out, "10.1.1.1:9477") {
		t.Fatalf("pair = %d %q", code, out)
	}
}

func TestStatusWithoutCmux(t *testing.T) {
	t.Setenv(config.EnvConfigDir, t.TempDir())
	// Port 1 on loopback: nothing listens there, so the probe must fail.
	code, out, errOut := run(t, "dev", "status", "--cmux-socket", "tcp://127.0.0.1:1")
	if code != 1 || !strings.Contains(out, "Config") || errOut == "" {
		t.Fatalf("status = %d out=%q err=%q", code, out, errOut)
	}
}

func TestSplitListen(t *testing.T) {
	if h, p, err := splitListen("0.0.0.0:9477"); err != nil || h != "0.0.0.0" || p != 9477 {
		t.Fatalf("splitListen = %q %d %v", h, p, err)
	}
	if _, _, err := splitListen("9477"); err == nil {
		t.Fatal("port-only listen should fail")
	}
}
