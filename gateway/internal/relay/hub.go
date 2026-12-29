// Package relay bridges phones on the LAN to cmux's local control socket.
package relay

import (
	"encoding/json"
	"log/slog"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/cmux"
)

// Protocol is the version of the gateway ↔ phone wire format.
const Protocol = 1

// Upstream describes the gateway's connections to cmux.
type Upstream struct {
	SocketPath      string          `json:"socket_path"`
	RPCConnected    bool            `json:"rpc_connected"`
	EventsConnected bool            `json:"events_connected"`
	Refused         bool            `json:"refused,omitempty"`
	Hint            string          `json:"hint,omitempty"`
	HostStatus      json.RawMessage `json:"host_status,omitempty"`
}

type statusResult struct {
	GatewayVersion string   `json:"gateway_version"`
	Protocol       int      `json:"protocol"`
	Listen         string   `json:"listen"`
	Phones         int      `json:"phones"`
	Upstream       Upstream `json:"upstream"`
}

type pingResult struct {
	Pong       bool  `json:"pong"`
	ServerTime int64 `json:"server_time_ms"`
}

// Hub owns the connected phones and routes frames between them and cmux.
type Hub struct {
	log     *slog.Logger
	rpc     *cmux.RPC
	version string
	listen  string

	mu       sync.Mutex
	clients  map[*Client]struct{}
	rpcState cmux.State
	eventsOn bool
}

// NewHub creates a hub. SetRPC must be called before clients attach.
func NewHub(log *slog.Logger, version, listen string) *Hub {
	return &Hub{
		log:     log,
		version: version,
		listen:  listen,
		clients: map[*Client]struct{}{},
	}
}

// SetRPC wires the RPC connection whose calls the hub relays.
func (h *Hub) SetRPC(rpc *cmux.RPC) { h.rpc = rpc }

// OnRPCState is the RPC connection's state callback.
func (h *Hub) OnRPCState(st cmux.State) {
	h.mu.Lock()
	h.rpcState = st
	h.mu.Unlock()
	h.BroadcastGateway("upstream_state", h.Upstream(false))
}

// OnEventsState is the events stream's state callback.
func (h *Hub) OnEventsState(connected bool, _ error) {
	h.mu.Lock()
	h.eventsOn = connected
	h.mu.Unlock()
	h.BroadcastGateway("upstream_state", h.Upstream(false))
}

// OnUnsolicited receives upstream lines that answer no pending request.
func (h *Hub) OnUnsolicited(line []byte) {
	h.BroadcastGateway("upstream_message", json.RawMessage(line))
}

// Upstream returns a snapshot of the cmux-side connections, including the raw
// mobile.host.status result when full is set.
func (h *Hub) Upstream(full bool) Upstream {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.upstreamLocked(full)
}

// upstreamLocked requires h.mu. full adds the raw host status, which can be
// large, so state-change notifications leave it out.
func (h *Hub) upstreamLocked(full bool) Upstream {
	up := Upstream{
		SocketPath:      h.rpcState.Endpoint.Address,
		RPCConnected:    h.rpcState.Connected,
		EventsConnected: h.eventsOn,
		Refused:         h.rpcState.Refused,
		Hint:            h.rpcState.Hint,
	}
	if full && h.rpc != nil {
		up.HostStatus = h.rpc.HostStatus()
	}
	return up
}

// ClientCount reports how many phones are attached.
func (h *Hub) ClientCount() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.clients)
}

// Attach registers an authenticated phone and greets it. The greeting is
// queued before the phone becomes visible to broadcasts (both under the same
// lock), so it is always the first frame the phone receives.
func (h *Hub) Attach(ws *websocket.Conn, remote string) *Client {
	c := &Client{ws: ws, hub: h, send: make(chan []byte, sendQueue), done: make(chan struct{}), remote: remote}
	h.mu.Lock()
	hello := statusResult{
		GatewayVersion: h.version,
		Protocol:       Protocol,
		Listen:         h.listen,
		Phones:         len(h.clients) + 1,
		Upstream:       h.upstreamLocked(true),
	}
	c.Send(cmux.GatewayEvent("hello", hello))
	h.clients[c] = struct{}{}
	h.mu.Unlock()
	h.log.Info("phone connected", "remote", remote, "phones", hello.Phones)
	return c
}

// Detach unregisters a phone.
func (h *Hub) Detach(c *Client) {
	h.mu.Lock()
	_, known := h.clients[c]
	delete(h.clients, c)
	count := len(h.clients)
	h.mu.Unlock()
	if known {
		h.log.Info("phone disconnected", "remote", c.remote, "phones", count)
	}
}

// Broadcast sends an upstream line to every attached phone.
func (h *Hub) Broadcast(line []byte) {
	for _, c := range h.snapshot() {
		c.Send(line)
	}
}

// BroadcastGateway sends a gateway notification to every attached phone.
func (h *Hub) BroadcastGateway(event string, data any) {
	line := cmux.GatewayEvent(event, data)
	for _, c := range h.snapshot() {
		c.Send(line)
	}
}

func (h *Hub) snapshot() []*Client {
	h.mu.Lock()
	defer h.mu.Unlock()
	out := make([]*Client, 0, len(h.clients))
	for c := range h.clients {
		out = append(out, c)
	}
	return out
}

type clientRequest struct {
	ID     json.RawMessage `json:"id"`
	Method string          `json:"method"`
	Params json.RawMessage `json:"params"`
}

// HandleLine processes one JSON line from a phone. Requests are relayed to cmux
// verbatim; methods in the "gateway." namespace are answered locally.
func (h *Hub) HandleLine(c *Client, line []byte) {
	var req clientRequest
	if err := json.Unmarshal(line, &req); err != nil {
		c.Send(cmux.ErrorFrame(nil, cmux.CodeBadRequest, "request must be a JSON object: %v", err))
		return
	}
	if req.Method == "" {
		c.Send(cmux.ErrorFrame(req.ID, cmux.CodeBadRequest, "method is required"))
		return
	}
	if strings.HasPrefix(req.Method, "gateway.") {
		h.handleGateway(c, &req)
		return
	}
	// Method only: parameters carry whatever the user types.
	h.log.Debug("request", "method", req.Method, "remote", c.remote)
	if h.rpc == nil {
		c.Send(cmux.ErrorFrame(req.ID, cmux.CodeUpstreamDown, "gateway is not linked to cmux"))
		return
	}
	// A JSON null is how clients say "no parameters"; send nothing upstream instead.
	params := req.Params
	if string(params) == "null" {
		params = nil
	}
	call := &cmux.Call{Method: req.Method, Params: params, OrigID: req.ID, Reply: make(chan []byte, 1)}
	if err := h.rpc.Enqueue(call); err != nil {
		c.Send(cmux.ErrorFrame(req.ID, cmux.CodeShutdown, "%v", err))
		return
	}
	go func() { c.Send(<-call.Reply) }()
}

func (h *Hub) handleGateway(c *Client, req *clientRequest) {
	switch req.Method {
	case "gateway.status":
		h.mu.Lock()
		st := statusResult{GatewayVersion: h.version, Protocol: Protocol, Listen: h.listen, Phones: len(h.clients), Upstream: h.upstreamLocked(true)}
		h.mu.Unlock()
		c.Send(cmux.OKFrame(req.ID, st))
	case "gateway.ping":
		c.Send(cmux.OKFrame(req.ID, pingResult{Pong: true, ServerTime: time.Now().UnixMilli()}))
	default:
		c.Send(cmux.ErrorFrame(req.ID, cmux.CodeUnknownMethod, "unknown gateway method %q", req.Method))
	}
}
