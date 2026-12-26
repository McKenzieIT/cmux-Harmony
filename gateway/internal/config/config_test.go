package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLoadDefaultsWhenMissing(t *testing.T) {
	t.Setenv(EnvConfigDir, t.TempDir())
	c, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	if c.Listen != DefaultListen || c.Token != "" {
		t.Fatalf("defaults = %+v", c)
	}
}

func TestEnsureTokenPersists(t *testing.T) {
	t.Setenv(EnvConfigDir, t.TempDir())
	c, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	tok, err := c.EnsureToken()
	if err != nil {
		t.Fatal(err)
	}
	if len(tok) != 43 || strings.ContainsAny(tok, "+/= ") {
		t.Fatalf("token should be 43 url-safe base64 chars: %q", tok)
	}
	again, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	if tok2, _ := again.EnsureToken(); tok2 != tok {
		t.Fatalf("token changed across loads: %q vs %q", tok, tok2)
	}
	p, _ := Path()
	if st, err := os.Stat(p); err != nil || st.Size() == 0 {
		t.Fatalf("config file missing: %v", err)
	}
}

func TestSaveAndReload(t *testing.T) {
	t.Setenv(EnvConfigDir, filepath.Join(t.TempDir(), "nested"))
	c := &Config{Listen: "127.0.0.1:1000", SocketPath: "/tmp/cmux.sock", AdvertiseHost: "10.0.0.5", Name: "studio", Token: "t"}
	if err := c.Save(); err != nil {
		t.Fatal(err)
	}
	got, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	if *got != *c {
		t.Fatalf("reload = %+v, want %+v", got, c)
	}
}

func TestNewTokenIsRandom(t *testing.T) {
	if NewToken() == NewToken() {
		t.Fatal("tokens must not repeat")
	}
}
