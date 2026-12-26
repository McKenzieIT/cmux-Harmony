package cmux

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"sync"
	"time"
)

// longLived marks a stream that lasted long enough to reset the backoff.
const longLived = 10 * time.Second

// Events keeps one events.stream subscription open and forwards every line cmux
// emits to Sink, reconnecting (and resuming after the last seen seq) as needed.
//
// events.stream monopolises its connection, so the gateway always uses a
// dedicated socket for it, separate from the RPC connection.
type Events struct {
	log      *slog.Logger
	resolver *Resolver
	password string
	// Sink receives upstream lines verbatim.
	Sink func(line []byte)
	// OnState is invoked from the Run goroutine on every state change.
	OnState func(connected bool, err error)

	stop    chan struct{}
	stopOne sync.Once
	stopped chan struct{}

	mu        sync.Mutex
	connected bool
	lastSeq   int64
	bootID    string
}

// NewEvents creates an events stream manager.
func NewEvents(log *slog.Logger, resolver *Resolver, password string) *Events {
	return &Events{
		log:      log,
		resolver: resolver,
		password: password,
		stop:     make(chan struct{}),
		stopped:  make(chan struct{}),
	}
}

// Connected reports whether the stream is currently subscribed.
func (e *Events) Connected() bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.connected
}

// Shutdown stops Run. Safe to call more than once.
func (e *Events) Shutdown() {
	e.stopOne.Do(func() { close(e.stop) })
}

// Done is closed once Run has returned.
func (e *Events) Done() <-chan struct{} { return e.stopped }

// Run maintains the subscription until ctx is cancelled or Shutdown is called.
func (e *Events) Run(ctx context.Context) {
	defer close(e.stopped)
	backoff := initialBackoff
	for {
		if e.stopping() || ctx.Err() != nil {
			return
		}
		started := time.Now()
		err := e.streamOnce(ctx)
		if e.stopping() || ctx.Err() != nil {
			return
		}
		if time.Since(started) > longLived {
			backoff = initialBackoff
		}
		e.log.Warn("cmux events stream interrupted, reconnecting", "err", err, "in", backoff)
		select {
		case <-ctx.Done():
			return
		case <-e.stop:
			return
		case <-time.After(backoff):
		}
		backoff = min(maxBackoff, backoff*2)
	}
}

func (e *Events) stopping() bool {
	select {
	case <-e.stop:
		return true
	default:
		return false
	}
}

func (e *Events) streamOnce(ctx context.Context) error {
	ep, err := e.resolver.Resolve()
	if err != nil {
		return err
	}
	conn, err := Dial(ep, dialTimeout)
	if err != nil {
		return err
	}
	defer conn.Close()
	br := bufio.NewReaderSize(conn, 64<<10)

	if e.password != "" {
		if err := loginWithPassword(conn, br, e.password); err != nil {
			return err
		}
	}

	e.mu.Lock()
	after := e.lastSeq
	e.mu.Unlock()
	sub := Request{ID: 1, Method: "events.stream", Params: MustParams(struct {
		AfterSeq          int64    `json:"after_seq"`
		Names             []string `json:"names"`
		Categories        []string `json:"categories"`
		IncludeHeartbeats bool     `json:"include_heartbeats"`
	}{after, []string{}, []string{}, true})}
	if err := writeLine(conn, sub); err != nil {
		return err
	}

	closed := make(chan struct{})
	defer close(closed)
	go func() {
		select {
		case <-closed:
		case <-ctx.Done():
		case <-e.stop:
		}
		conn.Close()
	}()

	e.setConnected(true, nil)
	defer e.setConnected(false, nil)
	e.log.Info("subscribed to cmux events", "socket", ep.Address, "after_seq", after)

	_ = conn.SetReadDeadline(time.Time{})
	for {
		line, err := readLine(br)
		if len(line) > 0 {
			if head, herr := ParseStreamHead(line); herr == nil {
				e.observe(head)
				if head.Type == "error" {
					if head.Error != nil {
						return head.Error
					}
					return errors.New("events stream reported an error")
				}
			}
			if e.Sink != nil {
				e.Sink(line)
			}
		}
		if err != nil {
			return err
		}
	}
}

// observe tracks the resume cursor. A new boot_id means cmux restarted and
// its seq numbering restarted with it.
func (e *Events) observe(h StreamHead) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if h.BootID != "" && h.BootID != e.bootID {
		if e.bootID != "" {
			e.lastSeq = 0
		}
		e.bootID = h.BootID
	}
	if h.Seq > e.lastSeq {
		e.lastSeq = h.Seq
	}
}

func (e *Events) setConnected(connected bool, err error) {
	e.mu.Lock()
	e.connected = connected
	e.mu.Unlock()
	if e.OnState != nil {
		e.OnState(connected, err)
	}
}

// Probe opens a one-shot connection, runs the same handshake the gateway uses
// and returns mobile.host.status. It backs `status` and `pair --check`.
func Probe(ep Endpoint, password string, timeout time.Duration) (json.RawMessage, error) {
	conn, err := Dial(ep, timeout)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	br := bufio.NewReaderSize(conn, 64<<10)
	if password != "" {
		if err := loginWithPassword(conn, br, password); err != nil {
			return nil, err
		}
	}
	if err := writeLine(conn, Request{ID: probeID, Method: "mobile.host.status", Params: json.RawMessage(`{}`)}); err != nil {
		return nil, err
	}
	line, err := readReply(br, probeID)
	if err != nil {
		return nil, errors.New(refusalHint)
	}
	var resp Response
	if err := json.Unmarshal(line, &resp); err != nil {
		return nil, err
	}
	if !resp.OK {
		if resp.Error != nil && looksLikeAuthError(resp.Error.Code, resp.Error.Message) {
			return nil, fmt.Errorf("%s (%v)", refusalHint, resp.Error)
		}
		return nil, resp.Error
	}
	return resp.Result, nil
}
