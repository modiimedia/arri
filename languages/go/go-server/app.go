package arriserver

import (
	"context"
	"crypto/rand"
	"fmt"
	"reflect"
	"slices"
	"sync"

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

	mu          sync.Mutex
	procedures  []*procedure[T]
	byName      map[string]*procedure[T]
	builtIns    map[string]*procedure[T]
	definitions []namedDefinition
	middlewares []Middleware[T]
	transports  []TransportAdapter
	connections map[*connection[T]]struct{}
	closeFns    map[int]func(ConnectionCloseEvent)
	nextCloseFn int
	state       appState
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
	adapter.Attach(&transportHost[T]{app: app, adapter: adapter})
}

// The registered transport adapters, in registration order
func (app *App[T]) Transports() []TransportAdapter {
	app.mu.Lock()
	defer app.mu.Unlock()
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
	app.mu.Lock()
	defer app.mu.Unlock()
	return len(app.connections)
}

// Shutdown stops the app gracefully, like http.Server.Shutdown: it stops accepting new calls, sends
// GOAWAY on every connection, and waits for the calls in flight to finish. Once ctx is done it
// stops waiting and terminates the calls that are left, and returns ctx's error. Every connection
// is closed when it returns. New calls fail with UNAVAILABLE from then on.
//
// Long-lived output streams never finish on their own, so give ctx a deadline.
func (app *App[T]) Shutdown(ctx context.Context) error {
	app.mu.Lock()
	app.state = appStopping
	connections := app.connectionList()
	app.mu.Unlock()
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
	app.mu.Lock()
	app.state = appStopped
	// includes connections opened while draining
	connections := app.connectionList()
	transports := slices.Clone(app.transports)
	app.mu.Unlock()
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
	app.mu.Lock()
	defer app.mu.Unlock()
	return app.state == appRunning
}

func (app *App[T]) getProcedure(name string) *procedure[T] {
	app.mu.Lock()
	defer app.mu.Unlock()
	if p, ok := app.byName[name]; ok {
		return p
	}
	return app.builtIns[name]
}

func (app *App[T]) getMiddlewares() []Middleware[T] {
	app.mu.Lock()
	defer app.mu.Unlock()
	return app.middlewares
}

// The names of the app's transports that carry kind, in registration order
func (app *App[T]) transportsSupporting(kind arri.RpcKind) []string {
	app.mu.Lock()
	defer app.mu.Unlock()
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
	app.mu.Lock()
	delete(app.connections, c)
	listeners := make([]func(ConnectionCloseEvent), 0, len(app.closeFns))
	for id := 0; id < app.nextCloseFn; id++ {
		if listener, ok := app.closeFns[id]; ok {
			listeners = append(listeners, listener)
		}
	}
	app.mu.Unlock()
	for _, listener := range listeners {
		app.notifyCloseListener(listener, event)
	}
}

func (app *App[T]) openConnection(adapter TransportAdapter, sink ConnectionSink) *connection[T] {
	c := newConnection(app, randomId(), adapter.Name(), adapter.SupportedKinds(), sink)
	app.mu.Lock()
	app.connections[c] = struct{}{}
	accepting := app.state == appRunning
	app.mu.Unlock()
	if !accepting {
		c.goAway("server is shutting down")
	}
	return c
}

// A random v4 UUID: 122 bits of randomness, as the HTTP binding requires of connection ids
func randomId() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}

// What an adapter gets when it's attached
type transportHost[T any] struct {
	app     *App[T]
	adapter TransportAdapter
}

func (h *transportHost[T]) OpenConnection(sink ConnectionSink) Connection {
	return h.app.openConnection(h.adapter, sink)
}

func (h *transportHost[T]) Procedure(rpcName string) (ProcedureInfo, bool) {
	p := h.app.getProcedure(rpcName)
	if p == nil {
		return ProcedureInfo{}, false
	}
	return ProcedureInfo{Name: p.name, Kind: p.kind}, true
}

func (h *transportHost[T]) Procedures() []ProcedureInfo {
	h.app.mu.Lock()
	defer h.app.mu.Unlock()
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
