package cmux

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmuxtest"
)

func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func recvLine(t *testing.T, lines <-chan string) string {
	t.Helper()
	select {
	case l := <-lines:
		return l
	case <-time.After(5 * time.Second):
		t.Fatal("no line forwarded from the events stream")
		return ""
	}
}

func TestEventsForwardsLinesAndResumes(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	lines := make(chan string, 32)
	e := NewEvents(testLogger(t), &Resolver{Explicit: fake.Endpoint()}, "")
	e.Sink = func(line []byte) { lines <- string(line) }
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(func() {
		cancel()
		e.Shutdown()
		<-e.Done()
	})
	go e.Run(ctx)

	waitFor(t, "first subscription", func() bool { return len(fake.Subscribes()) == 1 })
	if sub := fake.Subscribes()[0]; !strings.Contains(sub, `"after_seq":0`) {
		t.Fatalf("first subscription should start from 0: %s", sub)
	}
	if ack := recvLine(t, lines); !strings.Contains(ack, `"type":"ack"`) {
		t.Fatalf("expected the ack first, got: %s", ack)
	}

	fake.EmitEvent("workspace.renamed", map[string]string{"title": "refactor"})
	ev := recvLine(t, lines)
	if !strings.Contains(ev, `"name":"workspace.renamed"`) || !strings.Contains(ev, `"seq":1`) {
		t.Fatalf("event not forwarded verbatim: %s", ev)
	}

	fake.Restart()
	waitFor(t, "second subscription", func() bool { return len(fake.Subscribes()) >= 2 })
	if sub := fake.Subscribes()[1]; !strings.Contains(sub, `"after_seq":1`) {
		t.Fatalf("reconnect should resume after the last seen seq: %s", sub)
	}
}

func TestEventsRecoversAfterDrop(t *testing.T) {
	fake := cmuxtest.New()
	defer fake.Close()
	lines := make(chan string, 32)
	connected := make(chan bool, 32)
	e := NewEvents(testLogger(t), &Resolver{Explicit: fake.Endpoint()}, "")
	e.Sink = func(line []byte) { lines <- string(line) }
	e.OnState = func(ok bool, _ error) { connected <- ok }
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(func() {
		cancel()
		e.Shutdown()
		<-e.Done()
	})
	go e.Run(ctx)

	<-connected
	recvLine(t, lines) // ack
	fake.DropAll()
	if ok := <-connected; ok {
		t.Fatal("expected a disconnect notification")
	}
	waitFor(t, "resubscription", func() bool { return len(fake.Subscribes()) >= 2 })
	if ack := recvLine(t, lines); !strings.Contains(ack, `"type":"ack"`) { // the new subscription is acked again
		t.Fatalf("expected a fresh ack after reconnect: %s", ack)
	}
	fake.EmitEvent("feed.item.resolved", map[string]string{"id": "f1"})
	if ev := recvLine(t, lines); !strings.Contains(ev, `"name":"feed.item.resolved"`) {
		t.Fatalf("event after reconnect not forwarded: %s", ev)
	}
}
