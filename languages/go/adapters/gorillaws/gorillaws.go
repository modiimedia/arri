// Package gorillaws serves an arriserver.WebSocketAdapter with github.com/gorilla/websocket.
//
//	ws := arriserver.NewWebSocketAdapter(arriserver.WebSocketAdapterOptions{Path: "/rpcs/arri/ws"})
//	app.Transport(ws)
//	mux.Handle(ws.Path(), gorillaws.Handler(ws))
package gorillaws

import (
	"context"
	"net/http"
	"time"

	"github.com/gorilla/websocket"
	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

// how long a close frame may take to send
const closeTimeout = 5 * time.Second

// Handler accepts WebSocket upgrades for adapter. Mount it at adapter.Path().
func Handler(adapter *arriserver.WebSocketAdapter) http.Handler {
	upgrader := websocket.Upgrader{
		// the adapter already checked the origin, following the binding's rules
		CheckOrigin: func(*http.Request) bool { return true },
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		subprotocol, ok := adapter.CheckUpgrade(w, r)
		if !ok {
			return
		}
		var header http.Header
		if subprotocol != "" {
			header = http.Header{"Sec-Websocket-Protocol": {subprotocol}}
		}
		conn, err := upgrader.Upgrade(w, r, header)
		if err != nil {
			// Upgrade has written the response
			return
		}
		// The adapter rejects messages over its limit itself and keeps the connection open, as the
		// binding requires, so the library's limit is set well above it. It still caps how much a
		// single message can make the server read.
		conn.SetReadLimit(adapter.MaxMessageBytes() * 4)
		adapter.ServeSocket(&socket{conn: conn}, r)
	})
}

type socket struct {
	conn *websocket.Conn
}

// gorilla/websocket has no contexts: a cancelled context ends a read or write through a deadline
func (s *socket) Read(ctx context.Context) ([]byte, error) {
	stop := context.AfterFunc(ctx, func() { s.conn.SetReadDeadline(time.Now()) })
	defer stop()
	_, data, err := s.conn.ReadMessage()
	if err != nil && ctx.Err() != nil {
		return nil, ctx.Err()
	}
	return data, err
}

func (s *socket) Write(ctx context.Context, data []byte) error {
	deadline, _ := ctx.Deadline()
	s.conn.SetWriteDeadline(deadline)
	stop := context.AfterFunc(ctx, func() { s.conn.SetWriteDeadline(time.Now()) })
	defer stop()
	err := s.conn.WriteMessage(websocket.BinaryMessage, data)
	if err != nil && ctx.Err() != nil {
		return ctx.Err()
	}
	return err
}

func (s *socket) Close(code int, reason string) error {
	// WriteControl may run alongside WriteMessage
	s.conn.WriteControl(websocket.CloseMessage, websocket.FormatCloseMessage(code, reason), time.Now().Add(closeTimeout))
	return s.conn.Close()
}
