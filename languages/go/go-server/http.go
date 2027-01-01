package arriserver

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/iancoleman/strcase"
	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// Issued by the server for split calls. See the HTTP binding spec.
const ConnectionIdHeader = "arri-connection-id"

// Orders the input requests of a split call. See the HTTP binding spec.
const SequenceHeader = "arri-seq"

const (
	DefaultHeartbeatInterval        = 20 * time.Second
	DefaultMaxBodyBytes             = 16 * 1024 * 1024
	DefaultConnectionIdleTimeout    = 60 * time.Second
	DefaultPendingInputTimeout      = 10 * time.Second
	DefaultMaxBufferedInputMessages = 128
	// how many ended req-ids a logical connection remembers, so late input for them is rejected at
	// once rather than held as input for a call that hasn't started yet
	maxEndedReqIds = 1024
	// assigned to calls that don't send a req-id. Each one is alone on its connection.
	defaultReqId = "0"
)

type HttpAdapterOptions struct {
	// Defaults to "http"
	Name string
	// Prepended to every path the adapter serves, e.g. "/rpcs". Defaults to none.
	Prefix string
	// Maps an rpc name to its path (before Prefix). Defaults to [DefaultRpcPath]:
	// users.getUser → /users/get-user.
	RpcPath func(rpcName string) string
	// Turns off split calls (a logical connection spread over several requests), which input and
	// bidirectional streams need.
	//
	// Split calls only work when every request of a logical connection reaches the same server
	// instance. Behind a load balancer without sticky sessions, turn them off: the app definition
	// then lists only unary and out_stream in this transport's supportedKinds, so clients use
	// another transport for the rest, and calls of the other kinds over HTTP fail with
	// UNIMPLEMENTED.
	DisableSplitCalls bool
	// How often an open output stream gets a HEARTBEAT event. The interval is sent in the stream's
	// heartbeat-interval response header, and clients treat a stream that has been silent for two
	// intervals as dead. Keeps proxies from closing idle streams. Defaults to 20 seconds.
	// arri.Some(arri.Null[time.Duration]()) turns heartbeats off.
	HeartbeatInterval arri.Option[arri.Nullable[time.Duration]]
	// Runs whenever a connection opens, with the request that opened it: once per request for
	// ordinary calls, and once per logical connection for split calls (on the connect request).
	// Whatever it puts in event.Connection.Data() is available to the connection's calls as
	// call.Connection.Data (e.g. a cookie that middleware authenticates).
	//
	// Return an *arri.Error to reject the request with that error (e.g. UNAUTHENTICATED). Any
	// other error rejects it with INTERNAL.
	OnConnectionOpen func(event HttpConnectionOpenEvent) error
	// Binds each logical connection (split calls) to whoever opened it. Return what identifies the
	// requester, e.g. their user or session id, or "" for anonymous requests.
	//
	// It runs on the request that opens a logical connection, and on every later request that uses
	// it: starting calls, sending input, cancelling and disconnecting. A request whose identity
	// differs from the opener's is treated as if the connection didn't exist (404 with error type
	// UNKNOWN_CONNECTION), so a leaked connection id can't be used by someone else.
	//
	// "" doesn't skip the check: it's compared like any other identity. Without this option there's
	// no binding: anyone with a connection id can use it. Return an *arri.Error to reject the
	// request with that error.
	GetConnectionIdentity func(request *http.Request) (string, error)
	// Browser origins that may call the server, in addition to its own, e.g.
	// "https://example.com". "*" allows any origin. Defaults to none.
	//
	// Calls from other origins are rejected with PERMISSION_DENIED. Browsers send some calls
	// without a CORS preflight, so leaving out CORS headers alone would not stop them. Requests
	// without an Origin header don't come from browsers, so they're always accepted.
	AllowedOrigins []string
	// Allows the origins it returns true for, in addition to AllowedOrigins
	AllowOrigin func(origin string) bool
	// The CORS headers sent to browsers on allowed origins
	Cors CorsOptions
	// Request bodies larger than this are rejected with MESSAGE_TOO_LARGE. Defaults to 16 MiB.
	MaxBodyBytes int64
	// A logical connection with no call in progress is closed after this long without a request.
	// Defaults to 60 seconds.
	ConnectionIdleTimeout time.Duration
	// Input for a split call can arrive before the request that starts the call. It's held this
	// long for the call to start before it's rejected. Defaults to 10 seconds.
	PendingInputTimeout time.Duration
	// The most input messages a logical connection holds while it waits for earlier ones (or for
	// the call to start). Further input is rejected with RATE_LIMITED until the gap is filled.
	// Defaults to 128.
	MaxBufferedInputMessages int
}

type HttpConnectionType string

const (
	// The connection carries a single call and closes when it ends
	HttpConnectionRequest HttpConnectionType = "request"
	// A logical connection for split calls, opened by the connect endpoint
	HttpConnectionLogical HttpConnectionType = "logical"
)

type HttpConnectionOpenEvent struct {
	Connection Connection
	Request    *http.Request
	Type       HttpConnectionType
}

var invalidPathChars = regexp.MustCompile(`[^A-Za-z0-9\-_~]`)

// DefaultRpcPath maps users.getUser to /users/get-user: each dot separated part is kebab-cased, and
// characters outside [A-Za-z0-9-_~] are removed.
func DefaultRpcPath(rpcName string) string {
	parts := strings.Split(rpcName, ".")
	for i, part := range parts {
		parts[i] = invalidPathChars.ReplaceAllString(strcase.ToKebab(part), "")
		if parts[i] == "" {
			panic(fmt.Sprintf("arri: cannot derive an HTTP path for rpc %q. Pass RpcPath to the HTTP adapter.", rpcName))
		}
	}
	return "/" + strings.Join(parts, "/")
}

// HttpAdapter carries Arri calls over HTTP, as described in the HTTP binding spec. It's an
// http.Handler:
//
//   - Unary calls are plain POST requests.
//   - Output streams are Server-Sent Events.
//   - Input and bidirectional streams are split calls on a logical connection: the client opens
//     one at <prefix>/arri/connect, starts the call at the procedure's path, and sends its input
//     to <prefix>/arri/messages.
//
// Mount it on any router, e.g. http.Handle("/", adapter). A POST that isn't for an Arri route gets
// a PROCEDURE_NOT_FOUND error, other unknown requests a bare 404, and the wrong method on an Arri
// route a 405.
type HttpAdapter struct {
	name                     string
	prefix                   string
	rpcPath                  func(string) string
	splitCalls               bool
	heartbeatInterval        time.Duration
	onConnectionOpen         func(HttpConnectionOpenEvent) error
	getConnectionIdentity    func(*http.Request) (string, error)
	cors                     *cors
	maxBodyBytes             int64
	connectionIdleTimeout    time.Duration
	pendingInputTimeout      time.Duration
	maxBufferedInputMessages int
	connectPath              string
	messagesPath             string
	disconnectPath           string

	mu      sync.Mutex
	host    TransportHost
	routes  map[string]string
	logical map[string]*logicalConnection
}

func NewHttpAdapter(options HttpAdapterOptions) *HttpAdapter {
	a := &HttpAdapter{
		name:                     options.Name,
		prefix:                   normalizePrefix(options.Prefix),
		rpcPath:                  options.RpcPath,
		splitCalls:               !options.DisableSplitCalls,
		heartbeatInterval:        durationOption("HeartbeatInterval", options.HeartbeatInterval, DefaultHeartbeatInterval),
		onConnectionOpen:         options.OnConnectionOpen,
		getConnectionIdentity:    options.GetConnectionIdentity,
		cors:                     newCors(options.AllowedOrigins, options.AllowOrigin, options.Cors),
		maxBodyBytes:             options.MaxBodyBytes,
		connectionIdleTimeout:    options.ConnectionIdleTimeout,
		pendingInputTimeout:      options.PendingInputTimeout,
		maxBufferedInputMessages: options.MaxBufferedInputMessages,
		logical:                  map[string]*logicalConnection{},
	}
	if a.name == "" {
		a.name = "http"
	}
	if a.rpcPath == nil {
		a.rpcPath = DefaultRpcPath
	}
	if a.maxBodyBytes <= 0 {
		a.maxBodyBytes = DefaultMaxBodyBytes
	}
	if a.connectionIdleTimeout <= 0 {
		a.connectionIdleTimeout = DefaultConnectionIdleTimeout
	}
	if a.pendingInputTimeout <= 0 {
		a.pendingInputTimeout = DefaultPendingInputTimeout
	}
	if a.maxBufferedInputMessages <= 0 {
		a.maxBufferedInputMessages = DefaultMaxBufferedInputMessages
	}
	a.connectPath = a.prefix + "/arri/connect"
	a.messagesPath = a.prefix + "/arri/messages"
	a.disconnectPath = a.prefix + "/arri/disconnect"
	return a
}

// Resolves a duration option that null turns off: omitted means the default. Returns 0 for off.
func durationOption(name string, option arri.Option[arri.Nullable[time.Duration]], defaultValue time.Duration) time.Duration {
	if option.IsNone() {
		return defaultValue
	}
	value := option.Unwrap()
	if value.IsNull() {
		return 0
	}
	if value.Value <= 0 {
		panic(fmt.Sprintf("arri: %s must be positive, or arri.Some(arri.Null[time.Duration]()) to turn it off. Got %v.", name, value.Value))
	}
	return value.Value
}

func (a *HttpAdapter) Name() string { return a.name }

// Input and bidirectional streams take split calls, so they're left out when those are off
func (a *HttpAdapter) SupportedKinds() []arri.RpcKind {
	if a.splitCalls {
		return slices.Clone(arri.RpcKinds)
	}
	return []arri.RpcKind{arri.KindUnary, arri.KindOutStream}
}

func (a *HttpAdapter) Describe() map[string]any {
	if a.prefix == "" {
		return nil
	}
	return map[string]any{"prefix": a.prefix}
}

func (a *HttpAdapter) Attach(host TransportHost) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.host != nil {
		panic(fmt.Sprintf("arri: HttpAdapter %q is already attached to an app", a.name))
	}
	a.host = host
}

// Closes every logical connection. Called by App.Close.
func (a *HttpAdapter) Stop() {
	a.mu.Lock()
	connections := make([]*logicalConnection, 0, len(a.logical))
	for _, l := range a.logical {
		connections = append(connections, l)
	}
	a.mu.Unlock()
	for _, l := range connections {
		l.conn.Close("transport stopped")
	}
}

// The number of open logical connections (split calls)
func (a *HttpAdapter) LogicalConnectionCount() int {
	a.mu.Lock()
	defer a.mu.Unlock()
	return len(a.logical)
}

// HttpPath is a procedure's path, including the prefix, as it appears in the app definition's
// httpPath. "" if no such procedure is registered.
func (a *HttpAdapter) HttpPath(rpcName string) string {
	a.mu.Lock()
	host := a.host
	a.mu.Unlock()
	if host == nil {
		return ""
	}
	if _, ok := host.Procedure(rpcName); !ok {
		return ""
	}
	return normalizePathname(a.prefix + a.rpcPath(rpcName))
}

func (a *HttpAdapter) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	pathname := normalizePathname(r.URL.Path)
	isKnown := a.isKnownPath(pathname)
	if r.Method == http.MethodOptions && isKnown && r.Header.Get("Origin") != "" {
		a.cors.preflight(w, r)
		return
	}
	if isKnown {
		a.cors.apply(w, r)
	}
	if r.Method != http.MethodPost {
		if isKnown {
			w.Header().Set("Allow", "POST")
			w.WriteHeader(http.StatusMethodNotAllowed)
			return
		}
		w.WriteHeader(http.StatusNotFound)
		return
	}
	if isKnown && !a.cors.isRequestOriginAllowed(r) {
		writeErrorResponse(w, arri.Errorf(arri.CodePermissionDenied, "Calls from %s are not allowed", r.Header.Get("Origin")))
		return
	}
	a.mu.Lock()
	host := a.host
	a.mu.Unlock()
	if host == nil {
		writeErrorResponse(w, arri.NewError(arri.CodeUnavailable, "HTTP adapter is not attached to an app"))
		return
	}
	if a.splitCalls {
		switch pathname {
		case a.connectPath:
			a.handleConnect(w, r, host)
			return
		case a.messagesPath:
			a.handleMessages(w, r)
			return
		case a.disconnectPath:
			a.handleDisconnect(w, r)
			return
		}
	}
	rpcName, ok := a.resolveRoute(pathname)
	if !ok {
		// as far as a client can tell, every POST is a call
		writeErrorResponse(w, arri.Errorf(arri.CodeProcedureNotFound, "no procedure at %q", pathname))
		return
	}
	info, ok := host.Procedure(rpcName)
	if !ok {
		writeErrorResponse(w, arri.Errorf(arri.CodeProcedureNotFound, "no procedure at %q", pathname))
		return
	}
	a.handleInvocation(w, r, host, info)
}

func (a *HttpAdapter) handleInvocation(w http.ResponseWriter, r *http.Request, host TransportHost, info ProcedureInfo) {
	body, err := readBody(r, a.maxBodyBytes)
	if err != nil {
		writeErrorResponse(w, err)
		return
	}
	invocation, hasReqId, err := toInvocation(r, info.Name, body)
	if err != nil {
		writeErrorResponse(w, err)
		return
	}
	if connectionIds := r.Header.Values(ConnectionIdHeader); len(connectionIds) > 0 {
		if !hasReqId {
			writeErrorResponse(w, arri.NewError(arri.CodeProtocolError, `Calls on a logical connection must send a "req-id" header`))
			return
		}
		logical := a.getLogical(connectionIds[0])
		if logical == nil {
			writeErrorResponse(w, unknownConnectionError())
			return
		}
		if rejection := a.checkIdentity(logical, r); rejection != nil {
			writeErrorResponse(w, rejection)
			return
		}
		logical.invoke(w, r, invocation)
		return
	}
	// without split calls, core rejects these kinds (see SupportedKinds)
	if a.splitCalls && info.Kind.HasInputStream() {
		writeErrorResponse(w, arri.Errorf(arri.CodeProtocolError, "%q takes a stream of inputs, which must be sent as a split call. Open a logical connection at %s and send its id in the %q header.", info.Name, a.connectPath, ConnectionIdHeader))
		return
	}
	a.handleSingleCall(w, r, host, invocation)
}

// A call that is alone on its connection. The connection closes when the call ends.
func (a *HttpAdapter) handleSingleCall(w http.ResponseWriter, r *http.Request, host TransportHost, invocation *arri.InvocationMessage) {
	output := newCallResponse(w, a.heartbeatInterval)
	connection := host.OpenConnection(&singleCallSink{output: output})
	connection.OnClose(func(event ConnectionCloseEvent) {
		// usually the call is over and its response sent, so there's nothing to fail
		if output.isDone() {
			return
		}
		reason := event.Reason
		if reason == "" {
			reason = "connection closed"
		}
		output.abort(arri.NewError(arri.CodeUnavailable, reason))
	})
	if rejection := a.runConnectionOpen(connection, r, HttpConnectionRequest); rejection != nil {
		writeErrorResponse(w, rejection)
		return
	}
	// the call runs on this goroutine, so stop it from here if the client goes away meanwhile
	stopWatching := context.AfterFunc(r.Context(), func() {
		output.abandon("client disconnected")
		connection.Close("client disconnected")
	})
	connection.RunInvocation(invocation)
	stopWatching()
	// the call is over, so the response is normally complete and this returns right away
	abandonReason := output.wait(r)
	if abandonReason == "" {
		abandonReason = "request complete"
	}
	connection.Close(abandonReason)
}

type singleCallSink struct {
	output *callResponse
}

func (s *singleCallSink) Send(_ context.Context, msg arri.ServerMessage) error {
	return s.output.write(msg)
}

// the connection's close listener ends the response
func (s *singleCallSink) Close(string) {}

func (a *HttpAdapter) handleConnect(w http.ResponseWriter, r *http.Request, host TransportHost) {
	identity, err := a.identify(r)
	if err != nil {
		writeErrorResponse(w, err)
		return
	}
	logical := newLogicalConnection(a, identity, host)
	connection := logical.conn
	// core sends GOAWAY on a new connection when the app isn't accepting calls
	if logical.isGoingAway() {
		connection.Close("server is not accepting new connections")
		writeErrorResponse(w, arri.NewError(arri.CodeUnavailable, "server is not accepting new connections"))
		return
	}
	a.mu.Lock()
	a.logical[connection.Id()] = logical
	a.mu.Unlock()
	connection.OnClose(func(ConnectionCloseEvent) {
		a.mu.Lock()
		delete(a.logical, connection.Id())
		a.mu.Unlock()
	})
	if rejection := a.runConnectionOpen(connection, r, HttpConnectionLogical); rejection != nil {
		writeErrorResponse(w, rejection)
		return
	}
	body, _ := json.Marshal(map[string]string{"connectionId": connection.Id()})
	w.Header().Set("Content-Type", arri.DefaultContentType)
	w.Header().Set(ConnectionIdHeader, connection.Id())
	w.WriteHeader(200)
	w.Write(body)
}

func (a *HttpAdapter) handleMessages(w http.ResponseWriter, r *http.Request) {
	connectionIds := r.Header.Values(ConnectionIdHeader)
	if len(connectionIds) == 0 {
		writeErrorResponse(w, arri.Errorf(arri.CodeProtocolError, "Missing %q header", ConnectionIdHeader))
		return
	}
	logical := a.getLogical(connectionIds[0])
	if logical == nil {
		writeErrorResponse(w, unknownConnectionError())
		return
	}
	// before reading the message, so someone else's invalid message can't fail a call
	if rejection := a.checkIdentity(logical, r); rejection != nil {
		writeErrorResponse(w, rejection)
		return
	}
	body, err := readBody(r, a.maxBodyBytes)
	if err != nil {
		writeErrorResponse(w, err)
		return
	}
	msg, parseErr := arri.ParseClientMessage(body)
	if parseErr != nil {
		// fail the call (if there is one) so it doesn't wait forever on input that will never arrive
		logical.conn.ReportInvalidMessage(InvalidMessageDetails{Description: parseErr.Message, ReqId: parseErr.ReqId})
		writeErrorResponse(w, arri.NewError(arri.CodeProtocolError, parseErr.Message))
		return
	}
	switch m := msg.(type) {
	case *arri.InvocationMessage:
		writeErrorResponse(w, arri.Errorf(arri.CodeProtocolError, "Calls are started by sending a request to the procedure's path, not to %s", a.messagesPath))
		return
	case *arri.CancelMessage:
		logical.cancel(m)
		w.WriteHeader(http.StatusNoContent)
		return
	}
	seq, ok := parseSequence(r.Header.Get(SequenceHeader))
	if !ok {
		writeErrorResponse(w, arri.Errorf(arri.CodeProtocolError, "%q messages must send a %q header: 0 for the call's first input message, then 1, 2, ...", msg.Type(), SequenceHeader))
		return
	}
	if err := logical.input(msg, seq); err != nil {
		writeErrorResponse(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *HttpAdapter) handleDisconnect(w http.ResponseWriter, r *http.Request) {
	// 204 either way, like an unknown connection
	if connectionIds := r.Header.Values(ConnectionIdHeader); len(connectionIds) > 0 {
		if logical := a.getLogical(connectionIds[0]); logical != nil && a.checkIdentity(logical, r) == nil {
			logical.conn.Close("client disconnected")
		}
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *HttpAdapter) getLogical(id string) *logicalConnection {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.logical[id]
}

func (a *HttpAdapter) reportError(err error, context ErrorContext) {
	a.mu.Lock()
	host := a.host
	a.mu.Unlock()
	if host != nil {
		host.ReportError(err, context)
	}
}

func (a *HttpAdapter) identify(r *http.Request) (string, *arri.Error) {
	if a.getConnectionIdentity == nil {
		return "", nil
	}
	var identity string
	err := recoverCall(func() error {
		var err error
		identity, err = a.getConnectionIdentity(r)
		return err
	})
	if err == nil {
		return identity, nil
	}
	var arriErr *arri.Error
	if errors.As(err, &arriErr) {
		return "", arriErr
	}
	a.reportError(err, ErrorContext{Source: SourceConnectionIdentity})
	return "", &arri.Error{Code: arri.CodeInternal, Message: "failed to identify the request", Cause: err}
}

// Returns the error to respond with if r doesn't come from whoever opened logical
func (a *HttpAdapter) checkIdentity(logical *logicalConnection, r *http.Request) *arri.Error {
	if a.getConnectionIdentity == nil {
		return nil
	}
	identity, err := a.identify(r)
	if err != nil {
		return err
	}
	if identity != logical.identity {
		return unknownConnectionError()
	}
	return nil
}

// Runs OnConnectionOpen. Returns the error to respond with if it rejected the connection.
func (a *HttpAdapter) runConnectionOpen(connection Connection, r *http.Request, connectionType HttpConnectionType) *arri.Error {
	if a.onConnectionOpen == nil {
		return nil
	}
	err := recoverCall(func() error {
		return a.onConnectionOpen(HttpConnectionOpenEvent{Connection: connection, Request: r, Type: connectionType})
	})
	if err == nil {
		return nil
	}
	connection.Close("connection setup failed")
	var arriErr *arri.Error
	if errors.As(err, &arriErr) {
		return arriErr
	}
	a.reportError(err, ErrorContext{Source: SourceConnectionOpen})
	return &arri.Error{Code: arri.CodeInternal, Message: "connection setup failed", Cause: err}
}

func (a *HttpAdapter) resolveRoute(pathname string) (string, bool) {
	a.mu.Lock()
	routes := a.routes
	a.mu.Unlock()
	if name, ok := routes[pathname]; ok {
		return name, true
	}
	// procedures may have been registered since the table was built
	routes = a.buildRoutes()
	name, ok := routes[pathname]
	return name, ok
}

func (a *HttpAdapter) buildRoutes() map[string]string {
	a.mu.Lock()
	host := a.host
	a.mu.Unlock()
	routes := map[string]string{}
	if host == nil {
		return routes
	}
	// the path space of the reserved arri. rpc names. Built-in procedures and this binding's own
	// endpoints live here
	reserved := a.prefix + "/arri/"
	for _, p := range host.Procedures() {
		path := normalizePathname(a.prefix + a.rpcPath(p.Name))
		if strings.HasPrefix(path, reserved) && !arri.IsReservedRpcName(p.Name) {
			a.reportError(fmt.Errorf("rpc %q maps to %q, which is reserved by the HTTP adapter", p.Name, path), ErrorContext{Source: SourceInternal})
			continue
		}
		if existing, ok := routes[path]; ok {
			a.reportError(fmt.Errorf("rpcs %q and %q both map to the HTTP path %q", existing, p.Name, path), ErrorContext{Source: SourceInternal})
			continue
		}
		routes[path] = p.Name
	}
	a.mu.Lock()
	a.routes = routes
	a.mu.Unlock()
	return routes
}

func (a *HttpAdapter) isKnownPath(pathname string) bool {
	if a.splitCalls && (pathname == a.connectPath || pathname == a.messagesPath || pathname == a.disconnectPath) {
		return true
	}
	_, ok := a.resolveRoute(pathname)
	return ok
}

// Converts the request for a call into an INVOCATION
func toInvocation(r *http.Request, rpcName string, body []byte) (*arri.InvocationMessage, bool, *arri.Error) {
	reqIds := r.Header.Values("req-id")
	hasReqId := len(reqIds) > 0
	reqId := defaultReqId
	if hasReqId {
		reqId = reqIds[0]
		if !arri.IsValidReqId(reqId) {
			if len(reqId) > arri.MaxReqIdLength {
				reqId = reqId[:arri.MaxReqIdLength]
			}
			return nil, false, arri.Errorf(arri.CodeProtocolError, "Invalid req-id %q", reqId)
		}
	}
	keys := make([]string, 0, len(r.Header))
	for key := range r.Header {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	headers := arri.Headers{}
	for _, key := range keys {
		lower := strings.ToLower(key)
		// reserved and binding headers are mapped below, not passed through
		if protectedHttpHeaders[lower] || arri.IsReservedHeader(lower) || arri.IsBindingHeader(lower) {
			continue
		}
		if err := headers.Append(lower, strings.Join(r.Header.Values(key), ", ")); err != nil {
			return nil, false, arri.NewError(arri.CodeProtocolError, err.Error())
		}
	}
	return &arri.InvocationMessage{
		RpcName:       rpcName,
		ReqId:         reqId,
		ContentType:   requestContentType(r.Header.Get("Content-Type")),
		Accept:        codecAccept(r.Header.Values("Accept")),
		ClientVersion: r.Header.Get("client-version"),
		LastMsgId:     r.Header.Get("Last-Event-ID"),
		Headers:       headers,
		Body:          body,
	}, hasReqId, nil
}

// fetch() labels a string body text/plain unless told otherwise, and browsers send text/plain to
// avoid CORS preflight requests. Both mean JSON here.
func requestContentType(contentType string) string {
	if mediaType(contentType) == "text/plain" {
		return ""
	}
	return contentType
}

// text/event-stream asks for SSE framing. It says nothing about how each item is encoded, so it's
// removed before codec negotiation.
func codecAccept(values []string) string {
	parts := []string{}
	for _, value := range values {
		for _, part := range strings.Split(value, ",") {
			if mediaType(part) != "text/event-stream" && strings.TrimSpace(part) != "" {
				parts = append(parts, part)
			}
		}
	}
	return strings.Join(parts, ",")
}

func readBody(r *http.Request, maxBytes int64) ([]byte, *arri.Error) {
	tooLarge := func() *arri.Error {
		return arri.Errorf(arri.CodeMessageTooLarge, "Request body exceeds the limit of %d bytes", maxBytes)
	}
	if encoding := r.Header.Get("Content-Encoding"); encoding != "" && strings.ToLower(strings.TrimSpace(encoding)) != "identity" {
		return nil, arri.Errorf(arri.CodeUnsupportedContentType, "Content-Encoding %q is not supported", encoding)
	}
	if r.ContentLength > maxBytes {
		return nil, tooLarge()
	}
	if r.Body == nil || r.ContentLength == 0 {
		return nil, nil
	}
	if r.ContentLength > 0 {
		// the length is known, so read it in one go. net/http stops the body at Content-Length.
		body := make([]byte, r.ContentLength)
		if _, err := io.ReadFull(r.Body, body); err != nil {
			return nil, arri.Errorf(arri.CodeBadRequest, "failed to read the request body: %v", err)
		}
		return body, nil
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, maxBytes+1))
	if err != nil {
		return nil, arri.Errorf(arri.CodeBadRequest, "failed to read the request body: %v", err)
	}
	if int64(len(body)) > maxBytes {
		return nil, tooLarge()
	}
	if len(body) == 0 {
		return nil, nil
	}
	return body, nil
}

var sequencePattern = regexp.MustCompile(`^\d{1,15}$`)

func parseSequence(value string) (int64, bool) {
	if !sequencePattern.MatchString(value) {
		return 0, false
	}
	seq, err := strconv.ParseInt(value, 10, 64)
	return seq, err == nil
}

func unknownConnectionError() *arri.Error {
	return &arri.Error{
		Code:    arri.CodeNotFound,
		Type:    "UNKNOWN_CONNECTION",
		Message: fmt.Sprintf("Unknown or expired %s. Open a new connection.", ConnectionIdHeader),
	}
}

func normalizePrefix(prefix string) string {
	trimmed := strings.TrimRight(prefix, "/")
	if trimmed == "" {
		return ""
	}
	if !strings.HasPrefix(trimmed, "/") {
		return "/" + trimmed
	}
	return trimmed
}

func normalizePathname(pathname string) string {
	if len(pathname) > 1 {
		trimmed := strings.TrimRight(pathname, "/")
		if trimmed == "" {
			return "/"
		}
		return trimmed
	}
	return pathname
}

// How the HTTP adapter responds to browsers on allowed origins
type CorsOptions struct {
	// Let browsers send credentials (cookies and HTTP authentication) with cross-origin calls. The
	// request's origin is then sent back instead of "*", since browsers reject "*" with
	// credentials.
	AllowCredentials bool
	// Request headers browsers may send. Arri's own headers are always allowed. Defaults to
	// whatever headers the browser asks for, since custom headers are defined by the application.
	AllowedHeaders []string
	// Response headers the page may read, in addition to Arri's own. Custom headers a procedure
	// responds with are only visible to browsers on other origins if they're listed here.
	ExposedHeaders []string
	// How long browsers may cache a preflight response. Defaults to 10 minutes.
	MaxAge time.Duration
}

// request headers Arri clients send over HTTP
var arriRequestHeaders = []string{"content-type", "accept", "client-version", "last-event-id", ConnectionIdHeader, SequenceHeader}

// response headers Arri clients read over HTTP
var arriResponseHeaders = []string{ConnectionIdHeader, "heartbeat-interval"}

type cors struct {
	allowedOrigins []string
	allowAny       bool
	allowOrigin    func(string) bool
	options        CorsOptions
	exposedHeaders string
	maxAge         string
}

func newCors(allowedOrigins []string, allowOrigin func(string) bool, options CorsOptions) *cors {
	exposed := slices.Clone(arriResponseHeaders)
	for _, h := range options.ExposedHeaders {
		if !slices.Contains(exposed, strings.ToLower(h)) {
			exposed = append(exposed, strings.ToLower(h))
		}
	}
	maxAge := options.MaxAge
	if maxAge <= 0 {
		maxAge = 10 * time.Minute
	}
	return &cors{
		allowedOrigins: allowedOrigins,
		allowAny:       slices.Contains(allowedOrigins, "*"),
		allowOrigin:    allowOrigin,
		options:        options,
		exposedHeaders: strings.Join(exposed, ", "),
		maxAge:         strconv.Itoa(int(maxAge.Seconds())),
	}
}

func (c *cors) isOriginAllowed(origin string) bool {
	if c.allowAny || slices.Contains(c.allowedOrigins, origin) {
		return true
	}
	return c.allowOrigin != nil && c.allowOrigin(origin)
}

// Whether a request came from the server's own origin. Compares the host and port only, not the
// scheme, because proxies that terminate TLS pass https requests on as http.
func isSameOrigin(r *http.Request, origin string) bool {
	parsed, err := url.Parse(origin)
	// e.g. "Origin: null", sent by sandboxed pages and file:// URLs
	if err != nil || parsed.Host == "" {
		return false
	}
	return strings.EqualFold(parsed.Host, r.Host)
}

// Whether a request may reach the server. Requests without an Origin header don't come from
// browsers, and requests from the server's own origin are always accepted.
func (c *cors) isRequestOriginAllowed(r *http.Request) bool {
	origin := r.Header.Get("Origin")
	if origin == "" || isSameOrigin(r, origin) {
		return true
	}
	return c.isOriginAllowed(origin)
}

func (c *cors) allowOriginHeader(r *http.Request) string {
	origin := r.Header.Get("Origin")
	if origin == "" || !c.isRequestOriginAllowed(r) {
		return ""
	}
	if c.allowAny && !c.options.AllowCredentials {
		return "*"
	}
	return origin
}

// The response to a preflight request. When the origin isn't allowed it carries no CORS headers,
// so the browser doesn't send the call.
func (c *cors) preflight(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Add("Vary", "Origin")
	if allowOrigin := c.allowOriginHeader(r); allowOrigin != "" {
		h.Set("Access-Control-Allow-Origin", allowOrigin)
		if c.options.AllowCredentials {
			h.Set("Access-Control-Allow-Credentials", "true")
		}
		h.Set("Access-Control-Allow-Methods", "POST")
		if c.options.AllowedHeaders != nil {
			allowed := slices.Clone(arriRequestHeaders)
			for _, header := range c.options.AllowedHeaders {
				if !slices.Contains(allowed, strings.ToLower(header)) {
					allowed = append(allowed, strings.ToLower(header))
				}
			}
			h.Set("Access-Control-Allow-Headers", strings.Join(allowed, ", "))
		} else if requested := r.Header.Get("Access-Control-Request-Headers"); requested != "" {
			h.Set("Access-Control-Allow-Headers", requested)
		}
		h.Set("Access-Control-Max-Age", c.maxAge)
		h.Add("Vary", "Access-Control-Request-Headers")
	}
	w.WriteHeader(http.StatusNoContent)
}

// Adds CORS headers to the response to an actual (non-preflight) request
func (c *cors) apply(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Add("Vary", "Origin")
	allowOrigin := c.allowOriginHeader(r)
	if allowOrigin == "" {
		return
	}
	h.Set("Access-Control-Allow-Origin", allowOrigin)
	if c.options.AllowCredentials {
		h.Set("Access-Control-Allow-Credentials", "true")
	}
	h.Set("Access-Control-Expose-Headers", c.exposedHeaders)
}
