package cmux

import (
	"encoding/json"
	"errors"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestRewriteResponseKeepsEverythingButID(t *testing.T) {
	upstream := `{"id":41,"ok":true,"result":{"text":"<b> & c","n":[1,2]}}`
	out, err := RewriteResponse([]byte(upstream), json.RawMessage(`"abc"`))
	if err != nil {
		t.Fatal(err)
	}
	s := string(out)
	for _, want := range []string{`"id":"abc"`, `"ok":true`, `"text":"<b> & c"`, `"n":[1,2]`} {
		if !strings.Contains(s, want) {
			t.Fatalf("rewritten response lacks %s: %s", want, s)
		}
	}
	if strings.Contains(s, `"id":41`) || strings.Contains(s, `\u003c`) {
		t.Fatalf("old id leaked or text was HTML-escaped: %s", s)
	}
}

func TestRewriteResponseKeepsError(t *testing.T) {
	upstream := `{"id":41,"ok":false,"error":{"code":"not_found","message":"no such surface","data":{"a":1}}}`
	out, err := RewriteResponse([]byte(upstream), json.RawMessage(`12`))
	if err != nil {
		t.Fatal(err)
	}
	s := string(out)
	for _, want := range []string{`"id":12`, `"ok":false`, `"code":"not_found"`, `"data":{"a":1}`} {
		if !strings.Contains(s, want) {
			t.Fatalf("rewritten error lacks %s: %s", want, s)
		}
	}
	if strings.Contains(s, `"result"`) {
		t.Fatalf("failed response must not carry a result: %s", s)
	}
}

func TestRewriteResponseRejectsGarbage(t *testing.T) {
	if _, err := RewriteResponse([]byte(`{nope`), json.RawMessage(`1`)); err == nil {
		t.Fatal("expected an error for malformed upstream JSON")
	}
}

func TestFrames(t *testing.T) {
	errFrame := string(ErrorFrame(json.RawMessage(`3`), CodeUpstreamDown, "cmux is away"))
	for _, want := range []string{`"id":3`, `"ok":false`, `"code":"gateway_upstream_down"`, `"message":"cmux is away"`} {
		if !strings.Contains(errFrame, want) {
			t.Fatalf("error frame lacks %s: %s", want, errFrame)
		}
	}

	okFrame := string(OKFrame(json.RawMessage(`"x"`), json.RawMessage(`{"a":null}`)))
	if !strings.Contains(okFrame, `"result":{"a":null}`) || !strings.Contains(okFrame, `"id":"x"`) {
		t.Fatalf("ok frame: %s", okFrame)
	}

	ev := string(GatewayEvent("upstream_state", map[string]bool{"rpc_connected": true}))
	for _, want := range []string{`"type":"gateway"`, `"event":"upstream_state"`, `"rpc_connected":true`} {
		if !strings.Contains(ev, want) {
			t.Fatalf("gateway event lacks %s: %s", want, ev)
		}
	}
}

func TestParseStreamHead(t *testing.T) {
	h, err := ParseStreamHead([]byte(`{"type":"event","boot_id":"b1","seq":9,"name":"workspace.renamed","payload":{"a":1}}`))
	if err != nil || h.Type != "event" || h.BootID != "b1" || h.Seq != 9 || h.Name != "workspace.renamed" {
		t.Fatalf("ParseStreamHead = %+v, %v", h, err)
	}
	h, err = ParseStreamHead([]byte(`{"type":"error","ok":false,"error":{"code":"slow_consumer","message":"too slow"}}`))
	if err != nil || h.Type != "error" || h.Error == nil || h.Error.Code != "slow_consumer" {
		t.Fatalf("ParseStreamHead = %+v, %v", h, err)
	}
}

func TestErrorImplementsError(t *testing.T) {
	var err error = &Error{Code: "x", Message: "y"}
	if err.Error() != "x: y" || !errors.Is(err, err) {
		t.Fatalf("Error: %v", err)
	}
}

func TestExplicitEndpoints(t *testing.T) {
	ep, err := Explicit("tcp://127.0.0.1:9000")
	if err != nil || ep.Network != "tcp" || ep.Address != "127.0.0.1:9000" || !ep.Exists {
		t.Fatalf("tcp endpoint = %+v, %v", ep, err)
	}
	if _, err := Explicit("tcp://127.0.0.1"); err == nil {
		t.Fatal("tcp endpoint without a port should fail")
	}
	if _, err := Explicit("http://example.com"); err == nil {
		t.Fatal("unknown schemes should fail")
	}
}

func TestCandidatesExplicitWins(t *testing.T) {
	if c := Candidates("tcp://127.0.0.1:9000"); len(c) != 1 || c[0].Address != "127.0.0.1:9000" {
		t.Fatalf("explicit location must be the only candidate: %+v", c)
	}
}

func TestCandidatesEnvAndOrder(t *testing.T) {
	custom := filepath.Join(t.TempDir(), "custom.sock")
	t.Setenv("CMUX_SOCKET_PATH", custom)
	c := Candidates("")
	if len(c) == 0 || c[0].Address != custom || c[0].Source != "env CMUX_SOCKET_PATH" {
		t.Fatalf("env override should come first: %+v", c)
	}
}

func TestResolverUsesExistingSocket(t *testing.T) {
	if runtime.GOOS == "darwin" {
		t.Skip("a real cmux socket may exist on a Mac")
	}
	r := &Resolver{}
	if _, err := r.Resolve(); err == nil {
		t.Fatal("no cmux socket should exist on a test machine")
	} else if !errors.Is(err, ErrSocketNotFound) {
		t.Fatalf("expected ErrSocketNotFound, got %v", err)
	}
	// An explicit path is returned even when it does not exist, so the dial error is visible.
	r.Explicit = "unix:///definitely/missing.sock"
	ep, err := r.Resolve()
	if err != nil || ep.Address != filepath.Clean("/definitely/missing.sock") || ep.Exists {
		t.Fatalf("explicit resolve = %+v, %v", ep, err)
	}
}
