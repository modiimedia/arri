package arriserver

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"reflect"
	"slices"
	"sync"
	"sync/atomic"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// Included in the app definition. Version becomes the generated clients' version, which they send
// with every call in the client-version header.
type AppInfo struct {
	Title       string
	Description string
	Version     string
}

type AppOptions[T any] struct {
	// Required. Creates the app's call type for each call. Runs before any middleware.
	//
	//	NewCall: func(call *arriserver.RpcCall) *MyCall { return &MyCall{RpcCall: call} },
	NewCall func(call *RpcCall) *T
	Info    AppInfo
	// The key casing of every procedure's input and output. Defaults to camelCase.
	KeyCasing arri.KeyCasing
	// How deeply nested input and output may be. Defaults to 200.
	MaxDepth uint32
	// How many input stream items a call may have waiting for its handler to read them. A client
	// that sends more fails the call with RATE_LIMITED, so a slow handler can't be made to buffer
	// unbounded input. Applies to input and bidirectional streams. Defaults to 1000.
	// arri.Some(arri.Null[int]()) turns the limit off.
	MaxQueuedInputItems arri.Option[arri.Nullable[int]]
	// How many calls a connection may have in progress at once. A call over the limit fails with
	// RATE_LIMITED before any middleware runs, so one client can't make the server run unbounded
	// handlers. Defaults to 100. arri.Some(arri.Null[int]()) turns the limit off.
	//
	// This counts calls per connection: the calls on one WebSocket, or the input and bidirectional
	// streams on one HTTP logical connection. Every other HTTP call is its own connection, so this
	// never limits them. To limit calls per user, or across the server, use middleware.
	MaxConcurrentCalls arri.Option[arri.Nullable[int]]
	// Receives errors that mean the server has a bug, wherever they happen: calls that fail with
	// INTERNAL or OUTPUT_ENCODING_ERROR (which is what any error that isn't an *arri.Error
	// becomes), transport hooks that fail, close listeners that panic. Defaults to log.Printf.
	//
	// Expected failures (NOT_FOUND, INVALID_INPUT, ...) aren't sent here: they're call outcomes,
	// which middleware can log.
	OnError ErrorReporter
	// Send the message (and, for panics, the stack trace) of unexpected errors to clients, instead
	// of a generic "internal server error". For development only: they can contain anything, e.g.
	// database details.
	ExposeUnexpectedErrors bool
	// Turns off the built-in arri.describe procedure, which serves the app definition. It then
	// fails with UNIMPLEMENTED, and anything that discovers the API from the server (e.g.
	// `arri codegen <url>`) needs the definition as a file instead. To keep the definition from the
	// public but not from your own tools, restrict arri.describe with middleware instead.
	DisableDiscovery bool
}

// See AppOptions.MaxQueuedInputItems
const DefaultMaxQueuedInputItems = 1000

// See AppOptions.MaxConcurrentCalls
const DefaultMaxConcurrentCalls = 100

type appState int

const (
	appRunning appState = iota
	appStopping
	appStopped
)

// An Arri RPC app: its procedures, middleware and transports. T is the app's call type, which
// handlers and middleware receive (see AppOptions.NewCall).
type App[T any] struct {
	newCall                func(call *RpcCall) *T
	info                   AppInfo
	encoding               arri.EncodingOptions
	maxQueuedInputItems    *int
	maxConcurrentCalls     *int
	reportErrorFn          ErrorReporter
	exposeUnexpectedErrors bool

	// guards what's registered. Calls only read it, so they don't wait on each other.
	mu          sync.RWMutex
	procedures  []*procedure[T]
	byName      map[string]*procedure[T]
	builtIns    map[string]*procedure[T]
	definitions []namedDefinition
	middlewares []Middleware[T]
	transports  []TransportAdapter
	closeFns    map[int]func(ConnectionCloseEvent)
	nextCloseFn int

	// guards connections, and changes of state, so a connection that opens during a shutdown
	// either is in the shutdown's snapshot or sees the new state
	connMu      sync.Mutex
	connections map[*connection[T]]struct{}
	state       atomic.Int32 // an appState
}

type namedDefinition struct {
	name string
	def  *arri.TypeDef
}

// NewApp creates an app. Register procedures with [Rpc], [OutStreamRpc], [InStreamRpc] and
// [DuplexStreamRpc], middleware with [Use], and transports with [App.Transport].
func NewApp[T any](options AppOptions[T]) *App[T] {
	if options.NewCall == nil {
		panic("arri: AppOptions.NewCall is required. It creates the app's call type for each call, e.g. func(call *arriserver.RpcCall) *MyCall { return &MyCall{RpcCall: call} }")
	}
	onError := options.OnError
	if onError == nil {
		onError = defaultErrorReporter
	}
	app := &App[T]{
		newCall:                options.NewCall,
		info:                   options.Info,
		encoding:               arri.EncodingOptions{KeyCasing: options.KeyCasing, MaxDepth: options.MaxDepth},
		maxQueuedInputItems:    positiveLimitOption("MaxQueuedInputItems", options.MaxQueuedInputItems, DefaultMaxQueuedInputItems),
		maxConcurrentCalls:     positiveLimitOption("MaxConcurrentCalls", options.MaxConcurrentCalls, DefaultMaxConcurrentCalls),
		reportErrorFn:          onError,
		exposeUnexpectedErrors: options.ExposeUnexpectedErrors,
		byName:                 map[string]*procedure[T]{},
		builtIns:               map[string]*procedure[T]{},
		connections:            map[*connection[T]]struct{}{},
		closeFns:               map[int]func(ConnectionCloseEvent){},
	}
	app.registerBuiltIns(!options.DisableDiscovery)
	return app
}

// Resolves an option that null turns off: omitted means the default. Returns nil for off.
func positiveLimitOption(name string, option arri.Option[arri.Nullable[int]], defaultValue int) *int {
	if option.IsNone() {
		return &defaultValue
	}
	value := option.Unwrap()
	if value.IsNull() {
		return nil
	}
	if value.Value <= 0 {
		panic(fmt.Sprintf("arri: %s must be a positive number, or arri.Some(arri.Null[int]()) for no limit. Got %d.", name, value.Value))
	}
	return &value.Value
}

func (app *App[T]) register(p *procedure[T]) {
	if !arri.IsValidRpcName(p.name) {
		panic(fmt.Sprintf("arri: %q is not a valid rpc name", p.name))
	}
	if arri.IsReservedRpcName(p.name) {
		panic(fmt.Sprintf("arri: %q is a reserved rpc name. Names starting with %q are reserved for built-in procedures.", p.name, arri.ReservedRpcNamePrefix))
	}
	app.mu.Lock()
	defer app.mu.Unlock()
	if _, exists := app.byName[p.name]; exists {
		panic(fmt.Sprintf("arri: an rpc named %q is already registered", p.name))
	}
	app.procedures = append(app.procedures, p)
	app.byName[p.name] = p
}

// Metadata for a type registered with [App.RegisterDefinition]
type DefinitionOptions struct {
	Description    string
	IsDeprecated   bool
	DeprecatedNote string
}

// RegisterDefinition adds a type to the app definition, so generated clients include it. value's
// type must be named, since its name becomes the type's name.
//
// Use it for a type no procedure references, or to describe a procedure's input or output type:
// a registered type replaces the definition a procedure produced under the same name, so options
// such as IsDeprecated show up on it.
func (app *App[T]) RegisterDefinition(value any, options DefinitionOptions) {
	def, err := arri.TypeToTypeDef(reflect.TypeOf(value), app.encoding)
	if err != nil {
		panic(fmt.Sprintf("arri: cannot describe %T: %v", value, err))
	}
	if def.Metadata.IsNone() || def.Metadata.Unwrap().Id.IsNone() {
		panic(fmt.Sprintf("arri: RegisterDefinition needs a named type, got %T", value))
	}
	metadata := def.Metadata.Unwrap()
	if options.Description != "" {
		metadata.Description = arri.Some(options.Description)
	}
	if options.IsDeprecated {
		metadata.IsDeprecated = arri.Some(true)
	}
	if options.DeprecatedNote != "" {
		metadata.DeprecatedNote = arri.Some(options.DeprecatedNote)
	}
	def.Metadata = arri.Some(metadata)
	app.mu.Lock()
	defer app.mu.Unlock()
	app.definitions = append(app.definitions, namedDefinition{name: metadata.Id.Unwrap(), def: def})
}

// Transport registers a transport adapter. Register every transport before serving calls.
func (app *App[T]) Transport(adapter TransportAdapter) {
	kinds := adapter.SupportedKinds()
	if len(kinds) == 0 {
		panic(fmt.Sprintf("arri: transport %q must support at least one kind of procedure", adapter.Name()))
	}
	for _, kind := range kinds {
		if !arri.IsRpcKind(string(kind)) {
			panic(fmt.Sprintf("arri: transport %q lists an unknown procedure kind: %q", adapter.Name(), kind))
		}
	}
	app.mu.Lock()
	if slices.Contains(app.transports, adapter) {
		app.mu.Unlock()
		panic(fmt.Sprintf("arri: transport %q is already registered with this app", adapter.Name()))
	}
	app.transports = append(app.transports, adapter)
	app.mu.Unlock()
	supported := map[arri.RpcKind]bool{}
	for _, kind := range kinds {
		supported[kind] = true
	}
	adapter.Attach(&transportHost[T]{app: app, adapter: adapter, supported: supported})
}

// The registered transport adapters, in registration order
func (app *App[T]) Transports() []TransportAdapter {
	app.mu.RLock()
	defer app.mu.RUnlock()
	return slices.Clone(app.transports)
}

// OnConnectionClose runs listener whenever any connection closes, on any transport. It runs after
// the connection's own listeners. Returns a function that removes the listener.
func (app *App[T]) OnConnectionClose(listener func(ConnectionCloseEvent)) (remove func()) {
	app.mu.Lock()
	defer app.mu.Unlock()
	id := app.nextCloseFn
	app.nextCloseFn++
	app.closeFns[id] = listener
	return func() {
		app.mu.Lock()
		defer app.mu.Unlock()
		delete(app.closeFns, id)
	}
}

// The number of open connections across every transport
func (app *App[T]) ConnectionCount() int {
	app.connMu.Lock()
	defer app.connMu.Unlock()
	return len(app.connections)
}

// Shutdown stops the app gracefully, like http.Server.Shutdown: it stops accepting new calls, sends
// GOAWAY on every connection, and waits for the calls in flight to finish. Once ctx is done it
// stops waiting and terminates the calls that are left, and returns ctx's error. Every connection
// is closed when it returns. New calls fail with UNAVAILABLE from then on.
//
// Long-lived output streams never finish on their own, so give ctx a deadline.
func (app *App[T]) Shutdown(ctx context.Context) error {
	app.connMu.Lock()
	app.state.Store(int32(appStopping))
	connections := app.connectionList()
	app.connMu.Unlock()
	for _, c := range connections {
		c.goAway("server is shutting down")
	}
	var waitErr error
	for _, c := range connections {
		if err := c.waitIdle(ctx); err != nil {
			waitErr = err
			break
		}
	}
	app.Close()
	return waitErr
}

// Close stops the app immediately: every call in flight is terminated and every connection closed.
// New calls fail with UNAVAILABLE from then on.
func (app *App[T]) Close() {
	app.connMu.Lock()
	app.state.Store(int32(appStopped))
	// includes connections opened while draining
	connections := app.connectionList()
	app.connMu.Unlock()
	app.mu.RLock()
	transports := slices.Clone(app.transports)
	app.mu.RUnlock()
	for _, c := range connections {
		c.shutdown("server stopped")
	}
	for i := len(transports) - 1; i >= 0; i-- {
		if stopper, ok := transports[i].(interface{ Stop() }); ok {
			stopper.Stop()
		}
	}
}

func (app *App[T]) connectionList() []*connection[T] {
	result := make([]*connection[T], 0, len(app.connections))
	for c := range app.connections {
		result = append(result, c)
	}
	return result
}

func (app *App[T]) isAccepting() bool {
	return appState(app.state.Load()) == appRunning
}

func (app *App[T]) getProcedure(name string) *procedure[T] {
	app.mu.RLock()
	defer app.mu.RUnlock()
	if p, ok := app.byName[name]; ok {
		return p
	}
	return app.builtIns[name]
}

func (app *App[T]) getMiddlewares() []Middleware[T] {
	app.mu.RLock()
	defer app.mu.RUnlock()
	return app.middlewares
}

// The names of the app's transports that carry kind, in registration order
func (app *App[T]) transportsSupporting(kind arri.RpcKind) []string {
	app.mu.RLock()
	defer app.mu.RUnlock()
	names := []string{}
	for _, t := range app.transports {
		if slices.Contains(t.SupportedKinds(), kind) && !slices.Contains(names, t.Name()) {
			names = append(names, t.Name())
		}
	}
	return names
}

func (app *App[T]) reportError(err error, context ErrorContext) {
	safelyReport(app.reportErrorFn, err, context)
}

func (app *App[T]) notifyCloseListener(listener func(ConnectionCloseEvent), event ConnectionCloseEvent) {
	err := recoverCall(func() error {
		listener(event)
		return nil
	})
	if err != nil {
		app.reportError(err, ErrorContext{Source: SourceCloseListener, Transport: event.Transport})
	}
}

func (app *App[T]) onConnectionClosed(c *connection[T], event ConnectionCloseEvent) {
	app.connMu.Lock()
	delete(app.connections, c)
	app.connMu.Unlock()
	app.mu.RLock()
	if len(app.closeFns) == 0 {
		app.mu.RUnlock()
		return
	}
	listeners := make([]func(ConnectionCloseEvent), 0, len(app.closeFns))
	for id := 0; id < app.nextCloseFn; id++ {
		if listener, ok := app.closeFns[id]; ok {
			listeners = append(listeners, listener)
		}
	}
	app.mu.RUnlock()
	for _, listener := range listeners {
		app.notifyCloseListener(listener, event)
	}
}

func (app *App[T]) openConnection(adapter TransportAdapter, supported map[arri.RpcKind]bool, sink ConnectionSink) *connection[T] {
	c := newConnection(app, randomId(), adapter.Name(), supported, sink)
	app.connMu.Lock()
	app.connections[c] = struct{}{}
	accepting := appState(app.state.Load()) == appRunning
	app.connMu.Unlock()
	if !accepting {
		c.goAway("server is shutting down")
	}
	return c
}

// Random bytes for connection ids. crypto/rand costs a system call on some platforms, which showed
// up in every HTTP call, so the bytes are read 4 KiB at a time. They're still crypto/rand's bytes:
// only where they wait until they're used changes.
var idEntropy struct {
	mu  sync.Mutex
	buf [4096]byte
	pos int
}

// A random v4 UUID: 122 bits of randomness, as the HTTP binding requires of connection ids
func randomId() string {
	var b [16]byte
	idEntropy.mu.Lock()
	if idEntropy.pos == 0 || idEntropy.pos+len(b) > len(idEntropy.buf) {
		if _, err := rand.Read(idEntropy.buf[:]); err != nil {
			idEntropy.mu.Unlock()
			panic(err)
		}
		idEntropy.pos = 0
	}
	used := idEntropy.buf[idEntropy.pos : idEntropy.pos+len(b)]
	copy(b[:], used)
	clear(used)
	idEntropy.pos += len(b)
	idEntropy.mu.Unlock()
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var out [36]byte
	hex.Encode(out[0:8], b[0:4])
	out[8] = '-'
	hex.Encode(out[9:13], b[4:6])
	out[13] = '-'
	hex.Encode(out[14:18], b[6:8])
	out[18] = '-'
	hex.Encode(out[19:23], b[8:10])
	out[23] = '-'
	hex.Encode(out[24:36], b[10:16])
	return string(out[:])
}

// What an adapter gets when it's attached
type transportHost[T any] struct {
	app       *App[T]
	adapter   TransportAdapter
	supported map[arri.RpcKind]bool
}

func (h *transportHost[T]) OpenConnection(sink ConnectionSink) Connection {
	return h.app.openConnection(h.adapter, h.supported, sink)
}

func (h *transportHost[T]) Procedure(rpcName string) (ProcedureInfo, bool) {
	p := h.app.getProcedure(rpcName)
	if p == nil {
		return ProcedureInfo{}, false
	}
	return ProcedureInfo{Name: p.name, Kind: p.kind}, true
}

func (h *transportHost[T]) Procedures() []ProcedureInfo {
	h.app.mu.RLock()
	defer h.app.mu.RUnlock()
	result := make([]ProcedureInfo, 0, len(h.app.procedures)+len(h.app.builtIns))
	for _, p := range h.app.procedures {
		result = append(result, ProcedureInfo{Name: p.name, Kind: p.kind})
	}
	names := make([]string, 0, len(h.app.builtIns))
	for name := range h.app.builtIns {
		names = append(names, name)
	}
	slices.Sort(names)
	for _, name := range names {
		result = append(result, ProcedureInfo{Name: name, Kind: h.app.builtIns[name].kind})
	}
	return result
}

func (h *transportHost[T]) ReportError(err error, context ErrorContext) {
	context.Transport = h.adapter.Name()
	h.app.reportError(err, context)
}
