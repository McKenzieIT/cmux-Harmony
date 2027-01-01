package cmux

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"strings"
	"testing"
	"time"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmuxtest"
)

func testLogger(t *testing.T) *slog.Logger {
	return slog.New(slog.NewTextHandler(io.Discard, nil))
}

func startRPC(t *testing.T, endpoint, password string) *RPC {
	t.Helper()
	r := NewRPC(testLogger(t), &Resolver{Explicit: endpoint}, password, nil)
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(func() {
		cancel()
		r.Shutdown()
		<-r.Done()
	})
	go r.Run(ctx)
	return r
}

func waitConnected(t *testing.T, r *RPC) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := r.WaitConnected(ctx); err != nil {
		t.Fatalf("RPC did not connect: %v (state %+v)", err, r.Snapshot())
	}
}

func waitState(t *testing.T, r *RPC, cond func(State) bool) State {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if st := r.Snapshot(); cond(st) {
			return st
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("state never matched: %+v", r.Snapshot())
	return State{}
}

func call(t *testing.T, r *RPC, method, origID string) string {
	t.Helper()
	c := &Call{Method: method, Params: json.RawMessage(`{"k":1}`), OrigID: json.RawMessage(origID), Reply: make(chan []byte, 1)}
	if err := r.Enqueue(c); err != nil {
		t.Fatalf("enqueue: %v", err)
	}
	select {
	case line := <-c.Reply:
		return string(line)
	case <-time.After(5 * time.Second):
		t.Fatalf("no reply for %s", method)
		return ""
	}
}

func TestRPCRelaysAndRewritesID(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	fake.On("mobile.workspace.list", func(req cmuxtest.Request, reply cmuxtest.ReplyFunc) {
		reply(true, map[string]any{"echo": req.Method, "params": req.Params}, "", "")
	})
	r := startRPC(t, fake.Endpoint(), "")
	waitConnected(t, r)

	line := call(t, r, "mobile.workspace.list", `"phone-1"`)
	var got struct {
		ID     string `json:"id"`
		OK     bool   `json:"ok"`
		Result struct {
			Echo   string          `json:"echo"`
			Params json.RawMessage `json:"params"`
		} `json:"result"`
	}
	if err := json.Unmarshal([]byte(line), &got); err != nil {
		t.Fatalf("reply is not JSON: %v: %s", err, line)
	}
	if got.ID != "phone-1" || !got.OK || got.Result.Echo != "mobile.workspace.list" {
		t.Fatalf("unexpected reply: %s", line)
	}
	if string(got.Result.Params) != `{"k":1}` {
		t.Fatalf("params not passed through: %s", got.Result.Params)
	}
	if hs := r.HostStatus(); !strings.Contains(string(hs), "Fake Mac") {
		t.Fatalf("host status not captured during handshake: %s", hs)
	}
}

func TestRPCPassesCmuxErrorsThrough(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	fake.On("feed.permission.reply", func(_ cmuxtest.Request, reply cmuxtest.ReplyFunc) {
		reply(false, nil, "invalid_params", "requires mode ∈ once|always|all|bypass|deny")
	})
	r := startRPC(t, fake.Endpoint(), "")
	waitConnected(t, r)

	line := call(t, r, "feed.permission.reply", `99`)
	for _, want := range []string{`"id":99`, `"ok":false`, `"code":"invalid_params"`} {
		if !strings.Contains(line, want) {
			t.Fatalf("reply %s lacks %s", line, want)
		}
	}
}

func TestRPCFailsPendingWhenCmuxDrops(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	release := make(chan struct{})
	fake.On("slow", func(_ cmuxtest.Request, _ cmuxtest.ReplyFunc) { <-release })
	r := startRPC(t, fake.Endpoint(), "")
	waitConnected(t, r)

	c := &Call{Method: "slow", OrigID: json.RawMessage(`7`), Reply: make(chan []byte, 1)}
	if err := r.Enqueue(c); err != nil {
		t.Fatalf("enqueue: %v", err)
	}
	time.Sleep(150 * time.Millisecond) // let the request reach the fake
	fake.DropAll()
	close(release)

	select {
	case line := <-c.Reply:
		if !strings.Contains(string(line), CodeUpstreamClosed) || !strings.Contains(string(line), `"id":7`) {
			t.Fatalf("pending call not failed cleanly: %s", line)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("pending call was never answered")
	}
	waitConnected(t, r) // reconnects by itself
	if line := call(t, r, "mobile.host.status", `1`); !strings.Contains(line, `"ok":true`) {
		t.Fatalf("call after reconnect failed: %s", line)
	}
}

func TestRPCAnswersDownWhileDisconnected(t *testing.T) {
	fake := cmuxtest.New()
	endpoint := fake.Endpoint()
	fake.Close() // nothing is listening any more
	r := startRPC(t, endpoint, "")

	if line := call(t, r, "anything", `1`); !strings.Contains(line, CodeUpstreamDown) {
		t.Fatalf("expected an upstream-down error, got: %s", line)
	}
}

func TestRPCPasswordMode(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	fake.SetPassword("s3cret")

	wrong := startRPC(t, fake.Endpoint(), "wrong-password")
	st := waitState(t, wrong, func(s State) bool { return s.Refused })
	if st.Connected || !strings.Contains(st.Hint, "Socket control mode") && !strings.Contains(st.Hint, "password") {
		t.Fatalf("wrong password should be refused with a hint: %+v", st)
	}

	right := startRPC(t, fake.Endpoint(), "s3cret")
	waitConnected(t, right)
}

func TestRPCDetectsRefusal(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	fake.SetPassword("s3cret") // the gateway sends no password, so the probe is rejected
	r := startRPC(t, fake.Endpoint(), "")
	st := waitState(t, r, func(s State) bool { return s.Refused })
	if !strings.Contains(st.Hint, "Socket control mode") {
		t.Fatalf("refusal hint should mention the socket mode: %+v", st)
	}
}

func TestRPCDoReturnsResult(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	r := startRPC(t, fake.Endpoint(), "")
	waitConnected(t, r)

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	res, err := r.Do(ctx, "mobile.host.status", json.RawMessage(`{}`))
	if err != nil {
		t.Fatalf("Do: %v", err)
	}
	if !strings.Contains(string(res), "Fake Mac") {
		t.Fatalf("unexpected result: %s", res)
	}
}

func TestReadLineAcceptsLongLines(t *testing.T) {
	long := strings.Repeat("x", 200*1024) + "\n"
	br := bufio.NewReaderSize(strings.NewReader(long), 64<<10)
	line, err := readLine(br)
	if err != nil || len(line) != 200*1024 {
		t.Fatalf("readLine = %d bytes, %v", len(line), err)
	}
}

func TestReadLineStripsCRLF(t *testing.T) {
	br := bufio.NewReader(strings.NewReader("{\"a\":1}\r\n"))
	line, err := readLine(br)
	if err != nil || string(line) != `{"a":1}` {
		t.Fatalf("readLine = %q, %v", line, err)
	}
}

// TestRPCOutlivesTheHandshakeDeadline guards against the handshake's fixed
// deadlines leaking into the live connection: calls must still succeed well
// after handshakeWait, without a reconnect.
func TestRPCOutlivesTheHandshakeDeadline(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	dropped := make(chan struct{}, 8)
	r := NewRPC(testLogger(t), &Resolver{Explicit: fake.Endpoint()}, "", func(s State) {
		if !s.Connected {
			dropped <- struct{}{}
		}
	})
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(func() {
		cancel()
		r.Shutdown()
		<-r.Done()
	})
	go r.Run(ctx)
	waitConnected(t, r)

	time.Sleep(handshakeWait + 1500*time.Millisecond)
	select {
	case <-dropped:
		t.Fatal("the connection dropped after the handshake deadline")
	default:
	}
	if line := call(t, r, "mobile.host.status", `1`); !strings.Contains(line, `"ok":true`) {
		t.Fatalf("call after the handshake deadline failed: %s", line)
	}
	if !r.Snapshot().Connected {
		t.Fatal("RPC should still be connected")
	}
}
