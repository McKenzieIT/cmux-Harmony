package cmux

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"strings"
	"sync"
	"time"
)

const (
	initialBackoff = 500 * time.Millisecond
	maxBackoff     = 5 * time.Second
	dialTimeout    = 3 * time.Second
	handshakeWait  = 5 * time.Second
	maxLineBytes   = 64 << 20
	probeID        = -2
	authID         = -1
)

// refusalHint explains the default "cmux processes only" socket mode, under
// which cmux drops connections from processes outside its own terminals.
const refusalHint = "cmux refused this connection. In cmux open Settings → Automation → Socket control mode and choose Automation mode (or Password mode and pass --cmux-password). Alternatively start the gateway from inside a cmux terminal."

// Call is one request routed through the RPC connection. Reply receives exactly
// one client-ready frame: the upstream response rewritten to carry OrigID, or a
// gateway error frame.
type Call struct {
	Method string
	Params json.RawMessage
	OrigID json.RawMessage
	Reply  chan []byte
}

// State describes the RPC connection to cmux.
type State struct {
	Connected bool
	Endpoint  Endpoint
	// Refused is set when cmux rejected the gateway's peer identity, which
	// happens under the default "cmux processes only" socket mode.
	Refused bool
	Hint    string
	Err     error
}

// RPC keeps one control-socket connection open, multiplexes requests onto it by
// ID and reconnects with backoff whenever cmux goes away.
type RPC struct {
	log      *slog.Logger
	resolver *Resolver
	password string
	onState  func(State)
	// onUnsolicited receives upstream lines that answer no pending request.
	onUnsolicited func(line []byte)

	calls   chan *Call
	stop    chan struct{}
	stopOne sync.Once
	stopped chan struct{}

	mu         sync.Mutex
	state      State
	changed    chan struct{}
	hostStatus json.RawMessage
}

// NewRPC creates an RPC connection manager. onState is invoked from the Run
// goroutine whenever the connection state changes.
func NewRPC(log *slog.Logger, resolver *Resolver, password string, onState func(State)) *RPC {
	return &RPC{
		log:      log,
		resolver: resolver,
		password: password,
		onState:  onState,
		calls:    make(chan *Call, 256),
		stop:     make(chan struct{}),
		stopped:  make(chan struct{}),
		changed:  make(chan struct{}),
	}
}

// SetUnsolicitedHandler registers a sink for upstream lines with no pending request.
func (r *RPC) SetUnsolicitedHandler(fn func(line []byte)) { r.onUnsolicited = fn }

// Enqueue routes a call to cmux. It fails only when the gateway is shutting down;
// while disconnected the call is answered with an upstream-down error.
func (r *RPC) Enqueue(c *Call) error {
	select {
	case <-r.stop:
		return errors.New("gateway is shutting down")
	default:
	}
	select {
	case r.calls <- c:
		return nil
	case <-r.stop:
		return errors.New("gateway is shutting down")
	}
}

// Do performs a gateway-originated call and returns its result.
func (r *RPC) Do(ctx context.Context, method string, params json.RawMessage) (json.RawMessage, error) {
	c := &Call{Method: method, Params: params, OrigID: json.RawMessage(`"gateway"`), Reply: make(chan []byte, 1)}
	if err := r.Enqueue(c); err != nil {
		return nil, err
	}
	select {
	case line := <-c.Reply:
		var resp Response
		if err := json.Unmarshal(line, &resp); err != nil {
			return nil, fmt.Errorf("malformed gateway response: %w", err)
		}
		if !resp.OK {
			return nil, resp.Error
		}
		return resp.Result, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

// Snapshot returns the current connection state.
func (r *RPC) Snapshot() State {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.state
}

// HostStatus returns the raw mobile.host.status result from the last handshake,
// or nil when none was obtained.
func (r *RPC) HostStatus() json.RawMessage {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.hostStatus
}

// WaitConnected blocks until the connection is up or ctx is done.
func (r *RPC) WaitConnected(ctx context.Context) error {
	for {
		r.mu.Lock()
		connected, ch := r.state.Connected, r.changed
		r.mu.Unlock()
		if connected {
			return nil
		}
		select {
		case <-ch:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
}

// Shutdown stops Run and fails every pending call. Safe to call more than once.
func (r *RPC) Shutdown() {
	r.stopOne.Do(func() { close(r.stop) })
}

// Done is closed once Run has returned.
func (r *RPC) Done() <-chan struct{} { return r.stopped }

// Run maintains the connection until ctx is cancelled or Shutdown is called.
// Calls that arrive while cmux is unreachable are answered straight away with
// an upstream-down error instead of waiting for the next connection.
func (r *RPC) Run(ctx context.Context) {
	defer close(r.stopped)
	backoff := initialBackoff
	for {
		if r.stopping() || ctx.Err() != nil {
			return
		}
		err := r.connectOnce(ctx)
		if r.stopping() || ctx.Err() != nil {
			return
		}
		if err == nil {
			backoff = initialBackoff
			continue
		}
		r.log.Warn("cmux control socket unavailable, retrying", "err", err, "in", backoff)
		timer := time.NewTimer(backoff)
	wait:
		select {
		case <-ctx.Done():
			timer.Stop()
			return
		case <-r.stop:
			timer.Stop()
			return
		case <-timer.C:
		case c := <-r.calls:
			c.Reply <- ErrorFrame(c.OrigID, CodeUpstreamDown, "cmux is not connected: %v", err)
			goto wait
		}
		backoff = min(maxBackoff, backoff*2)
	}
}

func (r *RPC) stopping() bool {
	select {
	case <-r.stop:
		return true
	default:
		return false
	}
}

func (r *RPC) connectOnce(ctx context.Context) error {
	ep, err := r.resolver.Resolve()
	if err != nil {
		return err
	}
	conn, err := Dial(ep, dialTimeout)
	if err != nil {
		return fmt.Errorf("dial %s: %w", ep, err)
	}
	defer conn.Close()

	br := bufio.NewReaderSize(conn, 64<<10)
	hostStatus, refused, err := r.handshake(conn, br)
	if err != nil {
		r.setState(State{Endpoint: ep, Refused: refused, Hint: hintIf(refused), Err: err})
		if refused {
			return fmt.Errorf("%s (%v)", refusalHint, err)
		}
		return fmt.Errorf("handshake on %s: %w", ep, err)
	}
	r.log.Info("connected to cmux", "socket", ep.Address, "via", ep.Source)

	r.mu.Lock()
	r.hostStatus = hostStatus
	r.mu.Unlock()
	r.setState(State{Connected: true, Endpoint: ep})

	werr := r.serve(ctx, conn, br)
	r.setState(State{Endpoint: ep, Err: werr})
	r.log.Info("disconnected from cmux", "socket", ep.Address, "err", werr)
	return werr
}

func hintIf(refused bool) string {
	if refused {
		return refusalHint
	}
	return ""
}

// handshake authenticates when a password is configured, then probes
// mobile.host.status so cmux's socket mode is known up front.
func (r *RPC) handshake(conn net.Conn, br *bufio.Reader) (hostStatus json.RawMessage, refused bool, err error) {
	if r.password != "" {
		if err := loginWithPassword(conn, br, r.password); err != nil {
			return nil, true, err
		}
	}

	if err := writeLine(conn, Request{ID: probeID, Method: "mobile.host.status", Params: json.RawMessage(`{}`)}); err != nil {
		return nil, false, err
	}
	line, err := readReply(br, probeID)
	if err != nil {
		if errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, io.EOF) {
			return nil, true, errors.New(refusalHint)
		}
		return nil, false, err
	}
	var resp Response
	if err := json.Unmarshal(line, &resp); err != nil {
		return nil, false, fmt.Errorf("malformed mobile.host.status response: %w", err)
	}
	if !resp.OK {
		if resp.Error != nil && looksLikeAuthError(resp.Error.Code, resp.Error.Message) {
			return nil, true, fmt.Errorf("%s (%v)", refusalHint, resp.Error)
		}
		// Other failures (e.g. method_not_found on an old cmux) do not prevent
		// relaying; the client will see the same error for the methods it calls.
		r.log.Warn("mobile.host.status probe failed; continuing", "err", resp.Error)
		return nil, false, nil
	}
	return resp.Result, false, nil
}

// loginWithPassword performs the Password-mode handshake on a fresh connection.
func loginWithPassword(conn net.Conn, br *bufio.Reader, password string) error {
	req := Request{ID: authID, Method: "auth.login", Params: MustParams(struct {
		Password string `json:"password"`
	}{password})}
	if err := writeLine(conn, req); err != nil {
		return fmt.Errorf("%s (%w)", refusalHint, err)
	}
	line, err := readReply(br, authID)
	if err != nil {
		return fmt.Errorf("%s (%w)", refusalHint, err)
	}
	var resp Response
	if err := json.Unmarshal(line, &resp); err != nil {
		return fmt.Errorf("malformed auth.login response: %w", err)
	}
	if !resp.OK {
		return fmt.Errorf("cmux rejected the socket password; pass the one set in cmux Settings → Automation (%v)", resp.Error)
	}
	return nil
}

func looksLikeAuthError(code, message string) bool {
	s := strings.ToLower(code + " " + message)
	for _, needle := range []string{"auth", "unauthor", "permission", "denied", "forbidden", "not allowed", "descendant", "trust"} {
		if strings.Contains(s, needle) {
			return true
		}
	}
	return false
}

func (r *RPC) setState(st State) {
	r.mu.Lock()
	r.state = st
	close(r.changed)
	r.changed = make(chan struct{})
	r.mu.Unlock()
	if r.onState != nil {
		r.onState(st)
	}
}

// serve owns conn: it writes enqueued requests until the read loop reports that
// the connection broke (or the gateway stops), then fails every pending call.
func (r *RPC) serve(ctx context.Context, conn net.Conn, br *bufio.Reader) error {
	// The handshake worked under fixed deadlines; a live connection must not
	// inherit them, or every read would time out handshakeWait after connecting.
	_ = conn.SetDeadline(time.Time{})
	var (
		pmu     sync.Mutex
		pending       = map[int64]*Call{}
		nextID  int64 = 1
	)
	readErr := make(chan error, 1)
	go func() {
		readErr <- r.readLoop(br, &pmu, pending)
	}()
	served := make(chan struct{})
	defer close(served)
	go func() {
		select {
		case <-served:
		case <-ctx.Done():
		case <-r.stop:
		}
		conn.Close()
	}()

	for {
		select {
		case err := <-readErr:
			code, msg := CodeUpstreamClosed, "cmux closed the connection"
			if ctx.Err() != nil || r.stopping() {
				code, msg = CodeShutdown, "gateway is shutting down"
			}
			r.failPending(&pmu, pending, code, msg)
			return err
		case c := <-r.calls:
			id := nextID
			nextID++
			line, err := encode(Request{ID: id, Method: c.Method, Params: c.Params})
			if err != nil {
				c.Reply <- ErrorFrame(c.OrigID, CodeBadRequest, "cannot encode request: %v", err)
				continue
			}
			pmu.Lock()
			pending[id] = c
			pmu.Unlock()
			if _, werr := conn.Write(append(line, '\n')); werr != nil {
				pmu.Lock()
				delete(pending, id)
				pmu.Unlock()
				c.Reply <- ErrorFrame(c.OrigID, CodeUpstreamClosed, "writing to cmux: %v", werr)
				conn.Close() // unblocks the read loop, which fails the rest
			}
		}
	}
}

// readLoop dispatches response lines until the connection breaks. The read
// deadline is cleared because responses may legitimately be far apart.
func (r *RPC) readLoop(br *bufio.Reader, pmu *sync.Mutex, pending map[int64]*Call) error {
	for {
		line, err := readLine(br)
		if len(line) > 0 {
			var head struct {
				ID int64 `json:"id"`
			}
			if jerr := json.Unmarshal(line, &head); jerr != nil {
				r.log.Warn("ignoring malformed upstream line", "err", jerr)
			} else {
				pmu.Lock()
				c := pending[head.ID]
				delete(pending, head.ID)
				pmu.Unlock()
				if c == nil {
					if r.onUnsolicited != nil {
						r.onUnsolicited(line)
					}
				} else {
					c.Reply <- rewriteOrError(line, c.OrigID)
				}
			}
		}
		if err != nil {
			return err
		}
	}
}

func rewriteOrError(line []byte, origID json.RawMessage) []byte {
	out, err := RewriteResponse(line, origID)
	if err != nil {
		return ErrorFrame(origID, CodeBadRequest, "unreadable upstream response: %v", err)
	}
	return out
}

func (r *RPC) failPending(pmu *sync.Mutex, pending map[int64]*Call, code, msg string) {
	pmu.Lock()
	calls := make([]*Call, 0, len(pending))
	for id, c := range pending {
		calls = append(calls, c)
		delete(pending, id)
	}
	pmu.Unlock()
	for _, c := range calls {
		c.Reply <- ErrorFrame(c.OrigID, code, msg)
	}
}

func writeLine(conn net.Conn, req Request) error {
	line, err := encode(req)
	if err != nil {
		return err
	}
	_ = conn.SetWriteDeadline(time.Now().Add(handshakeWait))
	_, err = conn.Write(append(line, '\n'))
	return err
}

// readReply reads the response to request id, skipping unrelated lines.
func readReply(br *bufio.Reader, id int64) ([]byte, error) {
	for {
		line, err := readLine(br)
		if len(line) > 0 {
			var head struct {
				ID int64 `json:"id"`
			}
			if json.Unmarshal(line, &head) == nil && head.ID == id {
				return line, nil
			}
		}
		if err != nil {
			return nil, err
		}
	}
}

// readLine returns the next newline-terminated line without the terminator,
// accepting lines longer than the reader's buffer.
func readLine(br *bufio.Reader) ([]byte, error) {
	var buf []byte
	for {
		chunk, err := br.ReadSlice('\n')
		switch {
		case errors.Is(err, bufio.ErrBufferFull):
			buf = append(buf, chunk...)
			if len(buf) > maxLineBytes {
				return nil, fmt.Errorf("upstream line exceeds %d bytes", maxLineBytes)
			}
		case err != nil:
			return append(buf, chunk...), err
		default:
			line := append(buf, chunk[:len(chunk)-1]...)
			return []byte(strings.TrimSuffix(string(line), "\r")), nil
		}
	}
}
