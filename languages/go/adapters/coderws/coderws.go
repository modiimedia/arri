// Package coderws serves an arriserver.WebSocketAdapter with github.com/coder/websocket.
//
//	ws := arriserver.NewWebSocketAdapter(arriserver.WebSocketAdapterOptions{Path: "/rpcs/arri/ws"})
//	app.Transport(ws)
//	mux.Handle(ws.Path(), coderws.Handler(ws))
package coderws

import (
	"context"
	"errors"
	"net/http"
	"strconv"

	"github.com/coder/websocket"
	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

// Handler accepts WebSocket upgrades for adapter. Mount it at adapter.Path().
func Handler(adapter *arriserver.WebSocketAdapter) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		subprotocol, ok := adapter.CheckUpgrade(w, r)
		if !ok {
			return
		}
		options := &websocket.AcceptOptions{
			// the adapter already checked the origin, following the binding's rules
			InsecureSkipVerify: true,
		}
		if subprotocol != "" {
			options.Subprotocols = []string{subprotocol}
		}
		conn, err := websocket.Accept(w, r, options)
		if err != nil {
			// Accept has written the response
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

func (s *socket) Read(ctx context.Context) ([]byte, error) {
	_, data, err := s.conn.Read(ctx)
	if err != nil {
		var closeErr websocket.CloseError
		if errors.As(err, &closeErr) {
			return nil, closeError{closeErr}
		}
		return nil, err
	}
	return data, nil
}

func (s *socket) Write(ctx context.Context, data []byte) error {
	return s.conn.Write(ctx, websocket.MessageBinary, data)
}

func (s *socket) Close(code int, reason string) error {
	return s.conn.Close(websocket.StatusCode(code), reason)
}

type closeError struct {
	err websocket.CloseError
}

func (e closeError) Error() string {
	if e.err.Reason == "" {
		return "code " + strconv.Itoa(int(e.err.Code))
	}
	return "code " + strconv.Itoa(int(e.err.Code)) + ": " + e.err.Reason
}
