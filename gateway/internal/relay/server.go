package relay

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/gorilla/websocket"

	"github.com/McKenzieIT/cmux-Harmony/gateway/internal/web"
)

// Server exposes the relay over HTTP + WebSocket on the LAN.
type Server struct {
	Log     *slog.Logger
	Hub     *Hub
	Token   string
	Version string

	upgrader websocket.Upgrader
}

// NewServer creates the WebSocket server. token is the bearer token phones must present.
func NewServer(log *slog.Logger, hub *Hub, token, version string) *Server {
	return &Server{
		Log:     log,
		Hub:     hub,
		Token:   token,
		Version: version,
		upgrader: websocket.Upgrader{
			ReadBufferSize:  32 << 10,
			WriteBufferSize: 32 << 10,
			// Phones are native apps, not browsers; the token is the gate.
			CheckOrigin: func(*http.Request) bool { return true },
		},
	}
}

// Handler returns the HTTP routes: GET / (browser client), GET /healthz
// (unauthenticated) and GET /ws.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.health)
	mux.HandleFunc("GET /ws", s.websocket)
	mux.Handle("GET /", web.Handler())
	mux.HandleFunc("/", http.NotFound)
	return mux
}

func (s *Server) health(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"gateway":  "cmux-harmony",
		"version":  s.Version,
		"protocol": Protocol,
		"auth":     "bearer",
	})
}

// bearerToken extracts the token from "Authorization: Bearer …", the
// X-Cmux-Harmony-Token header, or the "token" query parameter. Browsers
// cannot set headers on a WebSocket handshake, so the web client uses the
// query form; on the LAN the token is visible to sniffers either way.
func bearerToken(r *http.Request) string {
	if h := r.Header.Get("Authorization"); h != "" {
		if scheme, rest, ok := strings.Cut(h, " "); ok && strings.EqualFold(scheme, "Bearer") {
			return strings.TrimSpace(rest)
		}
	}
	if tok := r.Header.Get("X-Cmux-Harmony-Token"); tok != "" {
		return strings.TrimSpace(tok)
	}
	return r.URL.Query().Get("token")
}

// tokenEqual compares tokens in constant time regardless of length.
func tokenEqual(a, b string) bool {
	ha, hb := sha256.Sum256([]byte(a)), sha256.Sum256([]byte(b))
	return subtle.ConstantTimeCompare(ha[:], hb[:]) == 1
}

func (s *Server) authorized(r *http.Request) bool {
	tok := bearerToken(r)
	return tok != "" && s.Token != "" && tokenEqual(tok, s.Token)
}

func (s *Server) websocket(w http.ResponseWriter, r *http.Request) {
	if !s.authorized(r) {
		w.Header().Set("WWW-Authenticate", "Bearer")
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"})
		return
	}
	ws, err := s.upgrader.Upgrade(w, r, nil)
	if err != nil {
		// Upgrade already wrote the HTTP error response.
		s.Log.Debug("websocket upgrade failed", "err", err)
		return
	}
	c := s.Hub.Attach(ws, r.RemoteAddr)
	defer s.Hub.Detach(c)
	defer c.Close()

	writeDone := make(chan struct{})
	go func() {
		defer close(writeDone)
		_ = c.WritePump()
		c.Close()
	}()

	ws.SetReadLimit(maxClientMessage)
	_ = ws.SetReadDeadline(time.Now().Add(pongWait))
	ws.SetPongHandler(func(string) error { return ws.SetReadDeadline(time.Now().Add(pongWait)) })
	for {
		_, data, err := ws.ReadMessage()
		if err != nil {
			break
		}
		if len(data) == 0 {
			continue
		}
		s.Hub.HandleLine(c, data)
	}
	c.Close()
	select {
	case <-writeDone:
	case <-time.After(writeWait):
	}
}

func writeJSON(w http.ResponseWriter, code int, body any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(body)
}
