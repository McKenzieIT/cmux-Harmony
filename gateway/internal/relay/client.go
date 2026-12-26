package relay

import (
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

const (
	writeWait        = 10 * time.Second
	pongWait         = 60 * time.Second
	pingPeriod       = 20 * time.Second
	sendQueue        = 128
	maxClientMessage = 8 << 20
)

// Client is one attached phone.
type Client struct {
	ws     *websocket.Conn
	hub    *Hub
	send   chan []byte
	done   chan struct{}
	once   sync.Once
	remote string
}

// Send queues a frame without blocking. It returns false when the client is
// gone or has fallen too far behind, in which case the client is closed.
func (c *Client) Send(line []byte) bool {
	select {
	case <-c.done:
		return false
	default:
	}
	select {
	case c.send <- line:
		return true
	case <-c.done:
		return false
	default:
		c.hub.log.Warn("dropping slow phone", "remote", c.remote)
		c.Close()
		return false
	}
}

// Close marks the client finished; the write pump closes the socket.
func (c *Client) Close() { c.once.Do(func() { close(c.done) }) }

// WritePump flushes queued frames and keeps the connection alive. It closes the
// socket when it returns, which also unblocks the read loop.
func (c *Client) WritePump() error {
	ticker := time.NewTicker(pingPeriod)
	defer func() {
		ticker.Stop()
		c.ws.Close()
		c.Close()
	}()
	for {
		msgType, payload := websocket.TextMessage, []byte(nil)
		select {
		case line := <-c.send:
			payload = line
		case <-ticker.C:
			msgType = websocket.PingMessage
		case <-c.done:
			return nil
		}
		_ = c.ws.SetWriteDeadline(time.Now().Add(writeWait))
		if err := c.ws.WriteMessage(msgType, payload); err != nil {
			return err
		}
	}
}
