//go:build manual

package relay

import (
	"context"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"testing"
	"time"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmux"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmuxtest"
)

// TestManualServe runs the gateway against the demo cmux so the web client can
// be exercised by hand in a browser. It is excluded from normal test runs:
//
//	go test -tags manual -run TestManualServe ./internal/relay -v -timeout 30m
//
// The server listens on 127.0.0.1:9477 and stops when the file named by
// CMUX_DEMO_STOP_FILE appears.
func TestManualServe(t *testing.T) {
	const token = "demo-token-0123456789abcdef"
	const addr = "127.0.0.1:9477"

	demo := cmuxtest.NewDemo()
	log := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelDebug}))
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	resolver := &cmux.Resolver{Explicit: demo.Endpoint()}
	hub := NewHub(log, "demo", addr)
	rpc := cmux.NewRPC(log, resolver, "", hub.OnRPCState)
	rpc.SetUnsolicitedHandler(hub.OnUnsolicited)
	hub.SetRPC(rpc)
	events := cmux.NewEvents(log, resolver, "")
	events.Sink = hub.Broadcast
	events.OnState = hub.OnEventsState
	go rpc.Run(ctx)
	go events.Run(ctx)

	ln, err := net.Listen("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	srv := &http.Server{Handler: NewServer(log, hub, token, "demo").Handler()}
	go srv.Serve(ln)

	fmt.Printf("\nOPEN http://%s/#v=1&t=%s&n=Demo+Mac\n\n", addr, token)
	stopFile := os.Getenv("CMUX_DEMO_STOP_FILE")
	deadline := time.Now().Add(25 * time.Minute)
	for time.Now().Before(deadline) {
		if stopFile != "" {
			if _, err := os.Stat(stopFile); err == nil {
				break
			}
		}
		time.Sleep(500 * time.Millisecond)
	}
	shutdownCtx, done := context.WithTimeout(context.Background(), 2*time.Second)
	defer done()
	_ = srv.Shutdown(shutdownCtx)
	cancel()
	rpc.Shutdown()
	events.Shutdown()
	<-rpc.Done()
	<-events.Done()
	demo.Close()
}
