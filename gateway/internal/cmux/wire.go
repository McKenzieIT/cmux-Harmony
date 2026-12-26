// Package cmux speaks cmux's v2 local control socket: newline-delimited JSON
// requests and responses over a Unix domain socket.
package cmux

import (
	"bytes"
	"encoding/json"
	"fmt"
)

// Request is one control-socket request. An absent ID makes it fire-and-forget.
type Request struct {
	ID     int64           `json:"id"`
	Method string          `json:"method"`
	Params json.RawMessage `json:"params,omitempty"`
}

// Response is one control-socket response. Exactly one of Result or Error is set.
// ID stays raw because gateway-originated requests use a string ID.
type Response struct {
	ID     json.RawMessage `json:"id"`
	OK     bool            `json:"ok"`
	Result json.RawMessage `json:"result,omitempty"`
	Error  *Error          `json:"error,omitempty"`
}

// Error is the error object carried by a failed response.
type Error struct {
	Code    string          `json:"code"`
	Message string          `json:"message"`
	Data    json.RawMessage `json:"data,omitempty"`
}

func (e *Error) Error() string {
	return fmt.Sprintf("%s: %s", e.Code, e.Message)
}

// Error codes synthesised by the gateway itself. cmux's own codes are passed
// through untouched.
const (
	CodeBadRequest     = "gateway_bad_request"
	CodeUnknownMethod  = "gateway_unknown_method"
	CodeUpstreamDown   = "gateway_upstream_down"
	CodeUpstreamClosed = "gateway_upstream_closed"
	CodeTimeout        = "gateway_timeout"
	CodeShutdown       = "gateway_shutdown"
)

// GatewayFrame is the envelope the gateway uses for its own notifications.
type GatewayFrame struct {
	Type  string `json:"type"` // always "gateway"
	Event string `json:"event"`
	Data  any    `json:"data,omitempty"`
}

// encode marshals v as one line of JSON without HTML-escaping, so terminal
// text containing <, > or & travels byte-for-byte.
func encode(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimRight(buf.Bytes(), "\n"), nil
}

// MustParams marshals params for a gateway-originated request.
func MustParams(v any) json.RawMessage {
	b, err := encode(v)
	if err != nil {
		panic(fmt.Sprintf("cmux: cannot encode params: %v", err))
	}
	return b
}

// RewriteResponse rewrites a control-socket response so it answers the client
// request identified by origID. Everything except the ID is preserved.
func RewriteResponse(line []byte, origID json.RawMessage) ([]byte, error) {
	var r Response
	if err := json.Unmarshal(line, &r); err != nil {
		return nil, fmt.Errorf("parsing upstream response: %w", err)
	}
	return encode(struct {
		ID     json.RawMessage `json:"id"`
		OK     bool            `json:"ok"`
		Result json.RawMessage `json:"result,omitempty"`
		Error  *Error          `json:"error,omitempty"`
	}{ID: validID(origID), OK: r.OK, Result: r.Result, Error: r.Error})
}

// ErrorFrame builds a failed response for the client request identified by origID.
func ErrorFrame(origID json.RawMessage, code string, format string, args ...any) []byte {
	line, err := encode(struct {
		ID    json.RawMessage `json:"id"`
		OK    bool            `json:"ok"`
		Error *Error          `json:"error"`
	}{ID: validID(origID), OK: false, Error: &Error{Code: code, Message: fmt.Sprintf(format, args...)}})
	if err != nil {
		// Never take the gateway down over an error frame.
		return []byte(fmt.Sprintf(`{"id":null,"ok":false,"error":{"code":%q,"message":"gateway could not encode the error"}}`, code))
	}
	return line
}

// OKFrame builds a successful response for the client request identified by origID.
func OKFrame(origID json.RawMessage, result any) []byte {
	line, err := encode(struct {
		ID     json.RawMessage `json:"id"`
		OK     bool            `json:"ok"`
		Result any             `json:"result"`
	}{ID: validID(origID), OK: true, Result: result})
	if err != nil {
		panic(fmt.Sprintf("cmux: cannot encode ok frame: %v", err))
	}
	return line
}

// validID makes a client-supplied request ID safe to embed in a frame.
func validID(id json.RawMessage) json.RawMessage {
	if len(id) == 0 || !json.Valid(id) {
		return json.RawMessage(`null`)
	}
	return id
}

// GatewayEvent encodes a gateway notification (type "gateway").
func GatewayEvent(event string, data any) []byte {
	line, err := encode(GatewayFrame{Type: "gateway", Event: event, Data: data})
	if err != nil {
		panic(fmt.Sprintf("cmux: cannot encode gateway event: %v", err))
	}
	return line
}

// StreamHead is the part of an events.stream line the gateway inspects.
type StreamHead struct {
	Type   string `json:"type"` // ack | event | heartbeat | error
	Seq    int64  `json:"seq"`
	BootID string `json:"boot_id"`
	Name   string `json:"name"`
	Error  *Error `json:"error"`
}

// ParseStreamHead decodes the fields of an events.stream line the gateway cares about.
func ParseStreamHead(line []byte) (StreamHead, error) {
	var h StreamHead
	err := json.Unmarshal(line, &h)
	return h, err
}
