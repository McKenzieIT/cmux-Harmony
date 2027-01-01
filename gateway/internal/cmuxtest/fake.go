// Package cmuxtest provides an in-process stand-in for cmux's control socket
// so the gateway can be exercised without a Mac. It deliberately does not
// import the packages under test.
package cmuxtest

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"net"
	"strings"
	"sync"
)

// request is one newline-delimited control-socket request.
type request struct {
	ID     int64           `json:"id"`
	Method string          `json:"method"`
	Params json.RawMessage `json:"params,omitempty"`
}

type rpcError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

// encode marshals v as a single JSON line without HTML escaping, like cmux does.
func encode(v any) []byte {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(v)
	return bytes.TrimRight(buf.Bytes(), "\n")
}

func okFrame(id int64, result any) []byte {
	return encode(struct {
		ID     int64 `json:"id"`
		OK     bool  `json:"ok"`
		Result any   `json:"result"`
	}{id, true, result})
}

func errFrame(id int64, code, message string) []byte {
	return encode(struct {
		ID    int64     `json:"id"`
		OK    bool      `json:"ok"`
		Error *rpcError `json:"error"`
	}{id, false, &rpcError{Code: code, Message: message}})
}

// Request is one decoded control-socket request handed to a handler.
type Request struct {
	ID     int64
	Method string
	Params json.RawMessage
}

// ReplyFunc answers a request on the connection it came from.
type ReplyFunc func(ok bool, result any, code, message string)

// Handler serves one method on a fake connection. It may block; that only
// stalls this connection.
type Handler func(req Request, reply ReplyFunc)

type subscriber struct {
	conn net.Conn
}

// Fake is a TCP server speaking cmux's newline-delimited JSON protocol.
type Fake struct {
	ln net.Listener

	mu          sync.Mutex
	password    string
	handlers    map[string]Handler
	conns       map[net.Conn]struct{}
	subscribers []subscriber
	hostStatus  json.RawMessage
	retained    []string
	seq         int64
	bootID      string
	subscribes  []string // params of every events.stream request, for assertions
	closed      bool
}

// New starts a fake cmux on a loopback port.
func New() *Fake {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	f := &Fake{
		ln:         ln,
		handlers:   map[string]Handler{},
		conns:      map[net.Conn]struct{}{},
		bootID:     "boot-1",
		hostStatus: json.RawMessage(`{"mac_display_name":"Fake Mac","workspace_count":2,"terminal_fidelity":"render_grid","capabilities":["terminal.replay.v1","terminal.render_grid.v1","feed.v1"]}`),
	}
	go f.accept()
	return f
}

// Endpoint returns the tcp:// address to pass as an explicit cmux socket.
func (f *Fake) Endpoint() string { return "tcp://" + f.ln.Addr().String() }

// SetPassword switches the fake into Password mode.
func (f *Fake) SetPassword(pw string) {
	f.mu.Lock()
	f.password = pw
	f.mu.Unlock()
}

// On registers a handler for a method.
func (f *Fake) On(method string, h Handler) {
	f.mu.Lock()
	f.handlers[method] = h
	f.mu.Unlock()
}

// SetHostStatus overrides the mobile.host.status result.
func (f *Fake) SetHostStatus(raw string) {
	f.mu.Lock()
	f.hostStatus = json.RawMessage(raw)
	f.mu.Unlock()
}

// HostStatusJSON returns the configured mobile.host.status payload.
func (f *Fake) HostStatusJSON() json.RawMessage {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.hostStatus
}

// Subscribes returns the params of every events.stream request received.
func (f *Fake) Subscribes() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.subscribes...)
}

// EmitEvent publishes a lifecycle event to every events.stream subscriber.
func (f *Fake) EmitEvent(name string, payload any) {
	f.mu.Lock()
	f.seq++
	seq := f.seq
	line := fmt.Sprintf(`{"type":"event","protocol":"cmux-events","version":1,"boot_id":%q,"seq":%d,"id":"%s-%d","name":%q,"category":"test","source":"test","occurred_at":"2026-12-26T00:00:00Z","payload":%s}`,
		f.bootID, seq, f.bootID, seq, name, mustJSON(payload))
	f.retained = append(f.retained, line)
	subs := append([]subscriber(nil), f.subscribers...)
	f.mu.Unlock()
	for _, s := range subs {
		f.write(s.conn, []byte(line))
	}
}

// Restart simulates cmux quitting and starting again: every connection is
// dropped and the event log starts over with a new boot_id.
func (f *Fake) Restart() {
	f.mu.Lock()
	f.bootID = fmt.Sprintf("boot-%d", f.seq+1000)
	f.seq = 0
	f.retained = nil
	f.dropAllLocked()
	f.mu.Unlock()
}

// DropAll closes every client connection.
func (f *Fake) DropAll() {
	f.mu.Lock()
	f.dropAllLocked()
	f.mu.Unlock()
}

func (f *Fake) dropAllLocked() {
	for c := range f.conns {
		_ = c.Close()
	}
	f.conns = map[net.Conn]struct{}{}
	f.subscribers = nil
}

// Close shuts the fake down.
func (f *Fake) Close() {
	f.mu.Lock()
	f.closed = true
	f.dropAllLocked()
	f.mu.Unlock()
	_ = f.ln.Close()
}

func (f *Fake) accept() {
	for {
		conn, err := f.ln.Accept()
		if err != nil {
			return
		}
		f.mu.Lock()
		closed := f.closed
		if !closed {
			f.conns[conn] = struct{}{}
		}
		f.mu.Unlock()
		if closed {
			_ = conn.Close()
			continue
		}
		go f.handle(conn)
	}
}

func (f *Fake) handle(conn net.Conn) {
	defer func() {
		_ = conn.Close()
		f.mu.Lock()
		delete(f.conns, conn)
		f.mu.Unlock()
	}()
	br := bufio.NewReaderSize(conn, 64<<10)
	authed := false
	for {
		line, err := br.ReadString('\n')
		if err != nil {
			return
		}
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		var req request
		if err := json.Unmarshal([]byte(line), &req); err != nil {
			f.write(conn, errFrame(0, "bad_request", "not JSON: "+err.Error()))
			continue
		}
		reply := func(ok bool, result any, code, message string) {
			if ok {
				f.write(conn, okFrame(req.ID, result))
			} else {
				f.write(conn, errFrame(req.ID, code, message))
			}
		}

		f.mu.Lock()
		expected := f.password
		f.mu.Unlock()
		if expected == "" {
			authed = true
		}

		switch req.Method {
		case "auth.login":
			var p struct {
				Password string `json:"password"`
			}
			_ = json.Unmarshal(req.Params, &p)
			if expected != "" && p.Password == expected {
				authed = true
				reply(true, map[string]bool{"authenticated": true}, "", "")
			} else {
				reply(false, nil, "auth_failed", "Invalid password")
			}
		case "events.stream":
			if !authed {
				reply(false, nil, "unauthorized", "socket peer is not allowed to control cmux")
				continue
			}
			var p struct {
				AfterSeq int64 `json:"after_seq"`
			}
			_ = json.Unmarshal(req.Params, &p)
			f.mu.Lock()
			f.subscribes = append(f.subscribes, string(req.Params))
			f.subscribers = append(f.subscribers, subscriber{conn: conn})
			var replay []string
			for _, l := range f.retained {
				if seqOf(l) > p.AfterSeq {
					replay = append(replay, l)
				}
			}
			ack := fmt.Sprintf(`{"type":"ack","protocol":"cmux-events","version":1,"boot_id":%q,"subscription_id":"s1","heartbeat_interval_seconds":15,"replay_count":%d}`, f.bootID, len(replay))
			f.mu.Unlock()
			f.write(conn, []byte(ack))
			for _, l := range replay {
				f.write(conn, []byte(l))
			}
		default:
			if !authed {
				reply(false, nil, "unauthorized", "socket peer is not allowed to control cmux")
				continue
			}
			f.mu.Lock()
			h := f.handlers[req.Method]
			status := f.hostStatus
			f.mu.Unlock()
			switch {
			case h != nil:
				h(Request{ID: req.ID, Method: req.Method, Params: req.Params}, reply)
			case req.Method == "mobile.host.status":
				reply(true, status, "", "")
			default:
				// The Mac refuses methods it does not know (TerminalController's
				// mobile RPC dispatch), it does not echo them back.
				reply(false, nil, "method_not_found", "Unknown mobile method "+req.Method)
			}
		}
	}
}

func (f *Fake) write(conn net.Conn, line []byte) {
	_, _ = conn.Write(append(line, '\n'))
}

func seqOf(line string) int64 {
	var h struct {
		Seq int64 `json:"seq"`
	}
	_ = json.Unmarshal([]byte(line), &h)
	return h.Seq
}

func mustJSON(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return string(b)
}
