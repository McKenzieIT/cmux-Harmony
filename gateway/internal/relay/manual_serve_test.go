//go:build manual

package relay

import (
	"context"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmux"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmuxtest"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/pairing"
)

// TestManualServe runs the gateway against the demo cmux so the clients can be
// exercised by hand. It is excluded from normal test runs:
//
//	go test -tags manual -run TestManualServe ./internal/relay -v -timeout 40m
//
// By default it listens on 127.0.0.1:9477 and prints a link for this
// computer's browser. Set CMUX_DEMO_LISTEN=0.0.0.0:9477 to serve the LAN as
// well; the address printed (and the QR code) then uses this computer's LAN
// address, so a phone on the same network can open it. Other knobs:
// CMUX_DEMO_HOST (address to advertise), CMUX_DEMO_MINUTES (lifetime,
// default 30) and CMUX_DEMO_STOP_FILE (the server stops when this file
// appears).
func TestManualServe(t *testing.T) {
	const token = "demo-token-0123456789abcdef"
	listen := getenv("CMUX_DEMO_LISTEN", "127.0.0.1:9477")
	minutes := 30
	if n, err := strconv.Atoi(os.Getenv("CMUX_DEMO_MINUTES")); err == nil && n > 0 {
		minutes = n
	}

	demo := cmuxtest.NewDemo()
	log := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelDebug}))
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	resolver := &cmux.Resolver{Explicit: demo.Endpoint()}
	hub := NewHub(log, "demo", listen)
	rpc := cmux.NewRPC(log, resolver, "", hub.OnRPCState)
	rpc.SetUnsolicitedHandler(hub.OnUnsolicited)
	hub.SetRPC(rpc)
	events := cmux.NewEvents(log, resolver, "")
	events.Sink = hub.Broadcast
	events.OnState = hub.OnEventsState
	go rpc.Run(ctx)
	go events.Run(ctx)

	ln, err := net.Listen("tcp", listen)
	if err != nil {
		t.Fatal(err)
	}
	srv := &http.Server{Handler: NewServer(log, hub, token, "demo").Handler()}
	go srv.Serve(ln)

	info := pairing.Info{Version: pairing.Version, Port: 9477, Token: token, Name: "Demo Mac"}
	_, port, _ := net.SplitHostPort(ln.Addr().String())
	info.Port, _ = strconv.Atoi(port)
	switch host := os.Getenv("CMUX_DEMO_HOST"); {
	case host != "":
		info.Host = host
	case strings.HasPrefix(listen, "127.0.0.1") || strings.HasPrefix(listen, "localhost"):
		info.Host = "127.0.0.1"
	default:
		if hosts, err := pairing.LANHosts(); err == nil && len(hosts) > 0 {
			info.Host = hosts[0]
		}
	}
	fmt.Printf("\nOPEN %s\n\n", info.WebURL())
	if qr, err := info.QR(); err == nil {
		fmt.Println(qr)
	}

	stopFile := os.Getenv("CMUX_DEMO_STOP_FILE")
	deadline := time.Now().Add(time.Duration(minutes) * time.Minute)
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

func getenv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
