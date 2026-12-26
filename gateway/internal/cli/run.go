package cli

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmux"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/config"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/pairing"
	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/relay"
)

// EnvCmuxPassword is an alternative to --cmux-password for cmux's Password mode.
const EnvCmuxPassword = "CMUX_HARMONY_CMUX_PASSWORD"

func (e *env) runCmd(args []string) error {
	fs := e.flagSet("run")
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	logLevel := fs.String("log-level", "info", "debug | info | warn | error")
	listen := fs.String("listen", cfg.Listen, "host:port to serve on")
	socket := fs.String("cmux-socket", cfg.SocketPath, "explicit cmux control socket path (default: auto-detect)")
	password := fs.String("cmux-password", os.Getenv(EnvCmuxPassword), "cmux socket password (Password mode)")
	advertise := fs.String("advertise-host", cfg.AdvertiseHost, "IP or host name phones should connect to")
	name := fs.String("name", cfg.Name, "Mac name shown on the phone")
	noQR := fs.Bool("no-qr", false, "do not print the pairing QR code at startup")
	if err := parse(fs, args); err != nil {
		return err
	}
	logger, err := newLogger(*logLevel, e.stderr)
	if err != nil {
		return err
	}
	token, err := cfg.EnsureToken()
	if err != nil {
		return err
	}
	_, port, err := splitListen(*listen)
	if err != nil {
		return err
	}
	if *name == "" {
		*name = hostName()
	}

	ln, err := net.Listen("tcp", *listen)
	if err != nil {
		return fmt.Errorf("listen on %s: %w", *listen, err)
	}
	logger.Info("listening", "addr", ln.Addr().String(), "config", configPath())

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	resolver := &cmux.Resolver{Explicit: *socket, Log: logger}
	hub := relay.NewHub(logger, e.version, *listen)
	rpc := cmux.NewRPC(logger, resolver, *password, hub.OnRPCState)
	rpc.SetUnsolicitedHandler(hub.OnUnsolicited)
	hub.SetRPC(rpc)
	events := cmux.NewEvents(logger, resolver, *password)
	events.Sink = hub.Broadcast
	events.OnState = hub.OnEventsState

	httpSrv := &http.Server{
		Handler:           relay.NewServer(logger, hub, token, e.version).Handler(),
		ReadHeaderTimeout: 10 * time.Second,
	}
	serveErr := make(chan error, 1)
	go func() { serveErr <- httpSrv.Serve(ln) }()
	go rpc.Run(ctx)
	go events.Run(ctx)

	if !*noQR {
		host, others, err := pickHost(*advertise)
		if err != nil {
			logger.Warn("cannot show the pairing QR code", "err", err)
		} else {
			e.printPairing(pairing.Info{Version: pairing.Version, Host: host, Port: port, Token: token, Name: *name}, others)
		}
	}

	select {
	case err := <-serveErr:
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			err = fmt.Errorf("serve: %w", err)
		}
		logger.Error("server stopped", "err", err)
		shutdown(context.Background(), logger, httpSrv, rpc, events)
		return err
	case <-ctx.Done():
	}
	logger.Info("shutting down")
	shutdown(context.Background(), logger, httpSrv, rpc, events)
	return nil
}

func shutdown(ctx context.Context, logger *slog.Logger, httpSrv *http.Server, rpc *cmux.RPC, events *cmux.Events) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	_ = httpSrv.Shutdown(ctx)
	rpc.Shutdown()
	events.Shutdown()
	<-rpc.Done()
	<-events.Done()
}
