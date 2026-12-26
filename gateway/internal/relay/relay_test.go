package relay

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmux"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmuxtest"
)

type harness struct {
	fake  *cmuxtest.Fake
	hub   *Hub
	token string
	base  string
	url   string
}

func startRelay(t *testing.T) *harness {
	t.Helper()
	fake := cmuxtest.New()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	ctx, cancel := context.WithCancel(context.Background())
	resolver := &cmux.Resolver{Explicit: fake.Endpoint()}
	hub := NewHub(log, "test", "127.0.0.1:0")
	rpc := cmux.NewRPC(log, resolver, "", hub.OnRPCState)
	rpc.SetUnsolicitedHandler(hub.OnUnsolicited)
	hub.SetRPC(rpc)
	events := cmux.NewEvents(log, resolver, "")
	events.Sink = hub.Broadcast
	events.OnState = hub.OnEventsState
	go rpc.Run(ctx)
	go events.Run(ctx)
	srv := httptest.NewServer(NewServer(log, hub, "secret", "test").Handler())
	t.Cleanup(func() {
		srv.Close()
		cancel()
		rpc.Shutdown()
		events.Shutdown()
		<-rpc.Done()
		<-events.Done()
		fake.Close()
	})
	return &harness{
		fake:  fake,
		hub:   hub,
		token: "secret",
		base:  srv.URL,
		url:   "ws" + strings.TrimPrefix(srv.URL, "http") + "/ws",
	}
}

func dial(t *testing.T, url, token string) (*websocket.Conn, *http.Response, error) {
	t.Helper()
	header := http.Header{}
	if token != "" {
		header.Set("Authorization", "Bearer "+token)
	}
	dialer := websocket.Dialer{HandshakeTimeout: 5 * time.Second}
	ws, resp, err := dialer.Dial(url, header)
	if ws != nil {
		t.Cleanup(func() { ws.Close() })
	}
	return ws, resp, err
}

func dialOK(t *testing.T, h *harness) *websocket.Conn {
	t.Helper()
	ws, _, err := dial(t, h.url, h.token)
	if err != nil {
		t.Fatalf("dial with the right token failed: %v", err)
	}
	return ws
}

func read(t *testing.T, ws *websocket.Conn) map[string]any {
	t.Helper()
	_ = ws.SetReadDeadline(time.Now().Add(5 * time.Second))
	_, data, err := ws.ReadMessage()
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	var m map[string]any
	if err := json.Unmarshal(data, &m); err != nil {
		t.Fatalf("frame is not a JSON object: %v: %s", err, data)
	}
	return m
}

// readUntil skips gateway notifications until a frame satisfies cond.
func readUntil(t *testing.T, ws *websocket.Conn, cond func(map[string]any) bool) map[string]any {
	t.Helper()
	for i := 0; i < 50; i++ {
		m := read(t, ws)
		if cond(m) {
			return m
		}
	}
	t.Fatal("no matching frame arrived")
	return nil
}

func send(t *testing.T, ws *websocket.Conn, line string) {
	t.Helper()
	if err := ws.WriteMessage(websocket.TextMessage, []byte(line)); err != nil {
		t.Fatalf("write: %v", err)
	}
}

// withID matches the response to the request whose id is id. JSON numbers
// decode to float64, so compare through their textual form.
func withID(id string) func(map[string]any) bool {
	return func(m map[string]any) bool { return fmt.Sprint(m["id"]) == id }
}

func upstreamData(m map[string]any) map[string]any {
	data, _ := m["data"].(map[string]any)
	if up, ok := data["upstream"].(map[string]any); ok { // hello carries the full status
		return up
	}
	return data
}

func isEvent(name string) func(map[string]any) bool {
	return func(m map[string]any) bool { v, _ := m["event"].(string); return v == name }
}

// upstreamReady reports whether a gateway frame says both cmux links are up.
func upstreamReady(m map[string]any) bool {
	if m["type"] != "gateway" {
		return false
	}
	switch m["event"] {
	case "upstream_state", "hello":
	default:
		return false
	}
	data := upstreamData(m)
	rpc, _ := data["rpc_connected"].(bool)
	ev, _ := data["events_connected"].(bool)
	return rpc && ev
}

func awaitUpstream(t *testing.T, ws *websocket.Conn) {
	t.Helper()
	readUntil(t, ws, upstreamReady)
}

func TestAuthIsRequired(t *testing.T) {
	h := startRelay(t)
	for name, token := range map[string]string{"missing": "", "wrong": "nope"} {
		_, resp, err := dial(t, h.url, token)
		if err == nil {
			t.Fatalf("%s token should be rejected", name)
		}
		if resp == nil || resp.StatusCode != http.StatusUnauthorized {
			t.Fatalf("%s token: expected 401, got %v", name, resp)
		}
	}
	dialOK(t, h)
}

func TestHealthIsPublic(t *testing.T) {
	h := startRelay(t)
	resp, err := http.Get(h.base + "/healthz")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 || !strings.Contains(string(body), `"gateway":"cmux-harmony"`) {
		t.Fatalf("healthz = %d %s", resp.StatusCode, body)
	}
}

func TestHelloAndRelay(t *testing.T) {
	h := startRelay(t)
	ws := dialOK(t, h)
	hello := read(t, ws)
	if hello["type"] != "gateway" || hello["event"] != "hello" {
		t.Fatalf("first frame must be the gateway hello: %v", hello)
	}
	if !upstreamReady(hello) {
		awaitUpstream(t, ws)
	}

	send(t, ws, `{"id":"a1","method":"mobile.workspace.list","params":{"x":1}}`)
	resp := readUntil(t, ws, withID("a1"))
	if resp["ok"] != true {
		t.Fatalf("relayed call failed: %v", resp)
	}
	result, _ := resp["result"].(map[string]any)
	if result["echo"] != "mobile.workspace.list" {
		t.Fatalf("result not returned: %v", resp)
	}

	send(t, ws, `{"id":"s","method":"gateway.status","params":null}`)
	st := readUntil(t, ws, withID("s"))
	result, _ = st["result"].(map[string]any)
	up, _ := result["upstream"].(map[string]any)
	if result["protocol"] != float64(Protocol) || up["rpc_connected"] != true {
		t.Fatalf("gateway.status: %v", st)
	}
	if _, ok := up["host_status"]; !ok {
		t.Fatalf("gateway.status should include host_status: %v", st)
	}

	send(t, ws, `not json at all`)
	bad := read(t, ws)
	if bad["ok"] != false || !strings.Contains(bad["error"].(map[string]any)["code"].(string), cmux.CodeBadRequest) {
		t.Fatalf("garbage should get a bad-request error: %v", bad)
	}

	send(t, ws, `{"id":2,"method":"gateway.nope"}`)
	if m := readUntil(t, ws, withID("2")); !strings.Contains(m["error"].(map[string]any)["code"].(string), cmux.CodeUnknownMethod) {
		t.Fatalf("unknown gateway method: %v", m)
	}

	// A request without an id is fire-and-forget; the next one must still line up.
	send(t, ws, `{"method":"workspace.rename","params":{"workspace_id":"w","title":"t"}}`)
	send(t, ws, `{"id":3,"method":"mobile.terminal.input","params":{"text":"ls"}}`)
	if m := readUntil(t, ws, withID("3")); m["ok"] != true {
		t.Fatalf("request after fire-and-forget failed: %v", m)
	}
}

func TestEventsReachEveryPhone(t *testing.T) {
	h := startRelay(t)
	a, b := dialOK(t, h), dialOK(t, h)
	awaitUpstream(t, a)
	awaitUpstream(t, b)

	h.fake.EmitEvent("workspace.renamed", map[string]string{"title": "x"})
	for _, ws := range []*websocket.Conn{a, b} {
		m := readUntil(t, ws, func(m map[string]any) bool { return m["type"] == "event" })
		if m["name"] != "workspace.renamed" || m["protocol"] != "cmux-events" {
			t.Fatalf("event not forwarded verbatim: %v", m)
		}
	}
	if h.hub.ClientCount() != 2 {
		t.Fatalf("expected 2 phones, got %d", h.hub.ClientCount())
	}
}

func TestUpstreamDownIsReportedAndCallsFailFast(t *testing.T) {
	h := startRelay(t)
	ws := dialOK(t, h)
	awaitUpstream(t, ws)

	h.fake.Close() // cmux goes away for good
	readUntil(t, ws, func(m map[string]any) bool {
		return m["event"] == "upstream_state" && upstreamData(m)["rpc_connected"] == false
	})
	send(t, ws, `{"id":"late","method":"mobile.workspace.list","params":{}}`)
	m := readUntil(t, ws, withID("late"))
	code := m["error"].(map[string]any)["code"].(string)
	if !strings.Contains(code, cmux.CodeUpstreamDown) {
		t.Fatalf("call while cmux is down should fail fast, got: %v", m)
	}
}

func TestTokenCompare(t *testing.T) {
	if !tokenEqual("abc", "abc") || tokenEqual("abc", "abd") || tokenEqual("abc", "abcd") {
		t.Fatal("tokenEqual misbehaves")
	}
}

func TestNullParamsAreNotForwarded(t *testing.T) {
	h := startRelay(t)
	ws := dialOK(t, h)
	hello := read(t, ws)
	if !upstreamReady(hello) {
		awaitUpstream(t, ws)
	}
	send(t, ws, `{"id":"np","method":"mobile.workspace.list","params":null}`)
	m := readUntil(t, ws, withID("np"))
	if m["ok"] != true {
		t.Fatalf("call failed: %v", m)
	}
	// The fake echoes the params it received; there must be none.
	if result, _ := m["result"].(map[string]any); result["params"] != nil {
		t.Fatalf("null params should not reach cmux: %v", m)
	}
}
