package arriserver

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// The WebSocket subprotocol for this protocol version. See the WebSocket binding spec.
const WebSocketSubprotocol = "arrirpc." + arri.ProtocolVersion

const (
	DefaultWebSocketPath          = "/arri/ws"
	DefaultMaxMessageBytes        = 16 * 1024 * 1024
	DefaultMaxBufferedOutputBytes = 1024 * 1024
)

// RFC 6455 close codes
const (
	CloseNormal          = 1000
	CloseGoingAway       = 1001
	ClosePolicyViolation = 1008
	CloseInternalError   = 1011
)

// RFC 6455: close reasons are limited to 123 bytes of UTF-8
const maxCloseReasonBytes = 123

// A WebSocket, as the adapter needs it. Library shims (e.g. the coder/websocket one) implement it.
type WebSocket interface {
	// Reads the next message. Text and binary messages both count: a text message's UTF-8 bytes are
	// the message. Returns an error once the socket is closed.
	Read(ctx context.Context) ([]byte, error)
	// Writes a binary message. It's never called concurrently.
	Write(ctx context.Context, data []byte) error
	// Closes the socket with a close code and reason.
	Close(code int, reason string) error
}

type WebSocketAdapterOptions struct {
	// Defaults to "ws"
	Name string
	// The path that accepts upgrades, e.g. "/rpcs/arri/ws". Upgrades to any other path are rejected
	// with a 404. Published in the app definition so clients find it. Defaults to "/arri/ws".
	Path string
	// Browser origins that may open a socket, in addition to the server's own. "*" allows any.
	// Defaults to none.
	//
	// Browsers don't apply CORS to WebSockets: any page can open one to any server, and the browser
	// sends the user's cookies with it. So the adapter checks the origin itself, and rejects upgrade
	// requests from other origins with a 403. Requests without an Origin header don't come from
	// browsers, so they're always accepted.
	AllowedOrigins []string
	// Allows the origins it returns true for, in addition to AllowedOrigins
	AllowOrigin func(origin string) bool
	// Runs for every upgrade request before the socket opens. Return an error to reject the upgrade
	// with the HTTP status for its code (an *arri.Error's code, or INTERNAL).
	//
	// Browsers don't let pages see why an upgrade failed, so clients there only get a
	// CONNECTION_ERROR. To reject a client in a way it can report (e.g. missing credentials),
	// return an *arri.Error from OnConnectionOpen instead.
	OnUpgradeRequest func(request *http.Request) error
	// Runs once the socket is open, with the upgrade request that started it, before any message
	// from the client is handled. Whatever it puts in event.Connection.Data() is available to every
	// call on the socket as call.Connection.Data. Browsers only send cookies and auth headers with
	// the upgrade request, so this is where to keep them for middleware.
	//
	// Return an *arri.Error to reject the connection (e.g. UNAUTHENTICATED): the client receives it
	// as a connection-level ERROR, the socket is closed with 1008, and the client fails its calls
	// with that error. Any other error is sent as INTERNAL, and the socket is closed with 1011.
	OnConnectionOpen func(event WebSocketConnectionOpenEvent) error
	// Messages larger than this are rejected with MESSAGE_TOO_LARGE. Defaults to 16 MiB.
	MaxMessageBytes int64
	// How often each socket gets a HEARTBEAT message. The interval is announced in the
	// CONNECTION_START message sent when the socket opens, and clients treat a socket that has been
	// silent for two intervals as dead. Defaults to 20 seconds.
	// arri.Some(arri.Null[time.Duration]()) turns heartbeats off.
	HeartbeatInterval arri.Option[arri.Nullable[time.Duration]]
	// How many bytes may wait to be sent on a socket. Once a socket has more than this waiting, its
	// calls stop getting their handlers' next items until half of it has been sent, so a slow client
	// slows the handlers down instead of making the server hold their output in memory. A single
	// message larger than this is still sent. The calls on a socket share it. Defaults to 1 MiB.
	// arri.Some(arri.Null[int]()) turns the limit off.
	MaxBufferedOutputBytes arri.Option[arri.Nullable[int]]
}

type WebSocketConnectionOpenEvent struct {
	Connection Connection
	Request    *http.Request
}

// WebSocketAdapter carries Arri messages over WebSockets. Each socket is one connection, and each
// WebSocket message is one Arri message in the standard message format.
//
// It holds the protocol logic and no WebSocket library. Serve it with a library shim, such as
// github.com/modiimedia/arri/languages/go/adapters/coderws, which calls [WebSocketAdapter.CheckUpgrade]
// and [WebSocketAdapter.ServeSocket].
type WebSocketAdapter struct {
	name                   string
	path                   string
	allowedOrigins         *cors
	onUpgradeRequest       func(*http.Request) error
	onConnectionOpen       func(WebSocketConnectionOpenEvent) error
	maxMessageBytes        int64
	heartbeatInterval      time.Duration
	maxBufferedOutputBytes *int

	mu      sync.Mutex
	host    TransportHost
	sockets map[*socketSink]struct{}
}

func NewWebSocketAdapter(options WebSocketAdapterOptions) *WebSocketAdapter {
	a := &WebSocketAdapter{
		name:                   options.Name,
		path:                   normalizeSocketPath(options.Path),
		allowedOrigins:         newCors(options.AllowedOrigins, options.AllowOrigin, CorsOptions{}),
		onUpgradeRequest:       options.OnUpgradeRequest,
		onConnectionOpen:       options.OnConnectionOpen,
		maxMessageBytes:        options.MaxMessageBytes,
		heartbeatInterval:      durationOption("HeartbeatInterval", options.HeartbeatInterval, DefaultHeartbeatInterval),
		maxBufferedOutputBytes: positiveLimitOption("MaxBufferedOutputBytes", options.MaxBufferedOutputBytes, DefaultMaxBufferedOutputBytes),
		sockets:                map[*socketSink]struct{}{},
	}
	if a.name == "" {
		a.name = "ws"
	}
	if a.maxMessageBytes <= 0 {
		a.maxMessageBytes = DefaultMaxMessageBytes
	}
	return a
}

func normalizeSocketPath(path string) string {
	if path == "" {
		path = DefaultWebSocketPath
	}
	if !strings.HasPrefix(path, "/") {
		path = "/" + path
	}
	return normalizePathname(path)
}

func (a *WebSocketAdapter) Name() string { return a.name }

// WebSockets carry every kind of procedure
func (a *WebSocketAdapter) SupportedKinds() []arri.RpcKind { return slices.Clone(arri.RpcKinds) }

func (a *WebSocketAdapter) Describe() map[string]any {
	return map[string]any{"path": a.path}
}

func (a *WebSocketAdapter) Attach(host TransportHost) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.host != nil {
		panic(fmt.Sprintf("arri: WebSocketAdapter %q is already attached to an app", a.name))
	}
	a.host = host
}

// The path that accepts upgrades
func (a *WebSocketAdapter) Path() string { return a.path }

// Messages larger than this are rejected. Shims can set their library's read limit above it.
func (a *WebSocketAdapter) MaxMessageBytes() int64 { return a.maxMessageBytes }

// The number of open sockets
func (a *WebSocketAdapter) SocketCount() int {
	a.mu.Lock()
	defer a.mu.Unlock()
	return len(a.sockets)
}

// CheckUpgrade decides whether to accept an upgrade request: the path, the origin, the
// subprotocol, then OnUpgradeRequest. If it rejects the request it writes the response and returns
// ok false. Otherwise subprotocol is the one to select ("" when the client offered none), and the
// shim accepts the upgrade.
func (a *WebSocketAdapter) CheckUpgrade(w http.ResponseWriter, r *http.Request) (subprotocol string, ok bool) {
	a.mu.Lock()
	attached := a.host != nil
	a.mu.Unlock()
	if !attached {
		http.Error(w, "WebSocket adapter is not attached to an app", http.StatusServiceUnavailable)
		return "", false
	}
	if normalizePathname(r.URL.Path) != a.path {
		http.Error(w, "WebSocket upgrades are accepted at "+a.path, http.StatusNotFound)
		return "", false
	}
	if !a.allowedOrigins.isRequestOriginAllowed(r) {
		http.Error(w, fmt.Sprintf("WebSocket connections from %s are not allowed", r.Header.Get("Origin")), http.StatusForbidden)
		return "", false
	}
	offered := []string{}
	for _, header := range r.Header.Values("Sec-WebSocket-Protocol") {
		for _, part := range strings.Split(header, ",") {
			if part = strings.TrimSpace(part); part != "" {
				offered = append(offered, part)
			}
		}
	}
	// clients that offer subprotocols must offer ours. Clients that offer none are accepted.
	if len(offered) > 0 && !slices.Contains(offered, WebSocketSubprotocol) {
		http.Error(w, fmt.Sprintf("Unsupported WebSocket subprotocol. Expected %q.", WebSocketSubprotocol), http.StatusBadRequest)
		return "", false
	}
	if a.onUpgradeRequest != nil {
		if err := recoverCall(func() error { return a.onUpgradeRequest(r) }); err != nil {
			rejection := arri.ErrorFrom(err)
			http.Error(w, rejection.Message, HttpStatusForErrorCode(rejection.Code))
			return "", false
		}
	}
	if len(offered) > 0 {
		return WebSocketSubprotocol, true
	}
	return "", true
}

// ServeSocket runs an open socket as one connection until it closes. request is the upgrade
// request. Shims call it once the upgrade is accepted; it returns when the socket is closed.
func (a *WebSocketAdapter) ServeSocket(socket WebSocket, request *http.Request) {
	a.mu.Lock()
	host := a.host
	a.mu.Unlock()
	if host == nil {
		socket.Close(CloseInternalError, "not attached to an app")
		return
	}
	sink := newSocketSink(socket, a.maxBufferedOutputBytes)
	go sink.writeLoop()
	connection := host.OpenConnection(sink)
	a.mu.Lock()
	a.sockets[sink] = struct{}{}
	a.mu.Unlock()
	defer func() {
		a.mu.Lock()
		delete(a.sockets, sink)
		a.mu.Unlock()
	}()

	connectionStart := &arri.ConnectionStartMessage{}
	if a.heartbeatInterval > 0 {
		ms := uint64(a.heartbeatInterval.Milliseconds())
		connectionStart.HeartbeatIntervalMs = &ms
	}
	sink.enqueue(connectionStart)

	if a.onConnectionOpen != nil {
		err := recoverCall(func() error {
			return a.onConnectionOpen(WebSocketConnectionOpenEvent{Connection: connection, Request: request})
		})
		if err != nil {
			var rejection *arri.Error
			code := ClosePolicyViolation
			if !errors.As(err, &rejection) {
				host.ReportError(err, ErrorContext{Source: SourceConnectionOpen})
				rejection = &arri.Error{Code: arri.CodeInternal, Message: "connection setup failed", Cause: err}
				code = CloseInternalError
			}
			connection.Close(rejection.Message)
			// the client fails its calls with this error, rather than a CONNECTION_ERROR
			sink.enqueue(rejection.ToMessage(""))
			sink.closeAfterFlush(code, truncateCloseReason(rejection.Message))
			// drain the socket until the client acknowledges the close
			for {
				if _, err := socket.Read(context.Background()); err != nil {
					return
				}
			}
		}
	}

	stopHeartbeat := make(chan struct{})
	if a.heartbeatInterval > 0 {
		go func() {
			ticker := time.NewTicker(a.heartbeatInterval)
			defer ticker.Stop()
			for {
				select {
				case <-stopHeartbeat:
					return
				case <-ticker.C:
					// skipped while backed up: data is still on its way, which keeps the client's
					// timer alive
					if !sink.isBackedUp() {
						sink.enqueue(&arri.HeartbeatMessage{})
					}
				}
			}
		}()
	}

	closeReason := ""
	for {
		data, err := socket.Read(context.Background())
		if err != nil {
			closeReason = "websocket closed: " + err.Error()
			break
		}
		if int64(len(data)) > a.maxMessageBytes {
			_, parseErr := arri.ParseClientMessage(data)
			reqId := ""
			if parseErr != nil {
				reqId = parseErr.ReqId
			} else if msg, _ := arri.ParseClientMessage(data); msg != nil {
				reqId = arri.ReqIdOf(msg)
			}
			connection.ReportInvalidMessage(InvalidMessageDetails{
				Description: fmt.Sprintf("Message is %d bytes. The limit is %d.", len(data), a.maxMessageBytes),
				ReqId:       reqId,
				Code:        arri.CodeMessageTooLarge,
			})
			continue
		}
		msg, parseErr := arri.ParseClientMessage(data)
		if parseErr != nil {
			// WebSocket framing is intact, so a bad message doesn't end the connection
			connection.ReportInvalidMessage(InvalidMessageDetails{Description: parseErr.Message, ReqId: parseErr.ReqId})
			continue
		}
		connection.Receive(msg)
	}
	close(stopHeartbeat)
	connection.Close(closeReason)
	sink.stop()
}

// Writes a socket's messages from one goroutine, in order. Only STREAM_DATA waits while too much
// is queued, so messages that end or manage calls still reach a client that has stopped reading.
type socketSink struct {
	socket      WebSocket
	maxBuffered *int
	mu          sync.Mutex
	changed     *sync.Cond
	queue       [][]byte
	queuedBytes int
	// set once nothing more is written: the socket failed, or closeAfterFlush/stop ran
	isClosed    bool
	closeCode   int
	closeReason string
	closing     bool
}

func newSocketSink(socket WebSocket, maxBuffered *int) *socketSink {
	s := &socketSink{socket: socket, maxBuffered: maxBuffered}
	s.changed = sync.NewCond(&s.mu)
	return s
}

func (s *socketSink) Send(ctx context.Context, msg arri.ServerMessage) error {
	if err := s.enqueue(msg); err != nil {
		return err
	}
	if _, isData := msg.(*arri.StreamDataMessage); !isData || s.maxBuffered == nil {
		return nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.queuedBytes <= *s.maxBuffered {
		return nil
	}
	// wait until half of it has been sent, the socket closes, or the call is terminated
	threshold := *s.maxBuffered / 2
	stop := context.AfterFunc(ctx, func() {
		s.mu.Lock()
		s.changed.Broadcast()
		s.mu.Unlock()
	})
	defer stop()
	for s.queuedBytes > threshold && !s.isClosed && ctx.Err() == nil {
		s.changed.Wait()
	}
	return nil
}

// Core is closing the connection (e.g. the app is shutting down)
func (s *socketSink) Close(reason string) {
	if reason == "" {
		reason = "server closed the connection"
	}
	s.closeAfterFlush(CloseGoingAway, truncateCloseReason(reason))
}

func (s *socketSink) enqueue(msg arri.ServerMessage) error {
	encoded, err := arri.EncodeMessage(msg)
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.isClosed || s.closing {
		return nil
	}
	s.queue = append(s.queue, encoded)
	s.queuedBytes += len(encoded)
	s.changed.Broadcast()
	return nil
}

func (s *socketSink) isBackedUp() bool {
	if s.maxBuffered == nil {
		return false
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.queuedBytes > *s.maxBuffered
}

// Writes what's queued, then closes the socket
func (s *socketSink) closeAfterFlush(code int, reason string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.isClosed || s.closing {
		return
	}
	s.closing = true
	s.closeCode = code
	s.closeReason = reason
	s.changed.Broadcast()
}

// The socket is gone: stop writing
func (s *socketSink) stop() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.isClosed = true
	s.queue = nil
	s.queuedBytes = 0
	s.changed.Broadcast()
}

func (s *socketSink) writeLoop() {
	for {
		s.mu.Lock()
		for len(s.queue) == 0 && !s.isClosed && !s.closing {
			s.changed.Wait()
		}
		if s.isClosed {
			s.mu.Unlock()
			return
		}
		if len(s.queue) == 0 && s.closing {
			s.isClosed = true
			code, reason := s.closeCode, s.closeReason
			s.changed.Broadcast()
			s.mu.Unlock()
			s.socket.Close(code, reason)
			return
		}
		next := s.queue[0]
		s.queue[0] = nil
		s.queue = s.queue[1:]
		s.mu.Unlock()
		err := s.socket.Write(context.Background(), next)
		s.mu.Lock()
		s.queuedBytes -= len(next)
		s.changed.Broadcast()
		if err != nil {
			s.isClosed = true
			s.queue = nil
			s.queuedBytes = 0
			s.mu.Unlock()
			s.socket.Close(CloseInternalError, "write failed")
			return
		}
		s.mu.Unlock()
	}
}

func truncateCloseReason(reason string) string {
	if len(reason) <= maxCloseReasonBytes {
		return reason
	}
	result := reason[:maxCloseReasonBytes-3]
	for !utf8.ValidString(result) {
		result = result[:len(result)-1]
	}
	return result + "..."
}
