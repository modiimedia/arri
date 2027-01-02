package arriserver

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strings"
	"sync"
	"sync/atomic"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

type inputState int

const (
	// the procedure's input is not a stream
	inputNone inputState = iota
	// waiting for the client's STREAM_START
	inputAwaitingStart
	inputOpen
	// the client sent STREAM_END
	inputEnded
)

// One call, from its INVOCATION until it's terminated.
type execution[T any] struct {
	conn    *connection[T]
	proc    *procedure[T]
	rpcCall *RpcCall
	call    *T
	cancel  context.CancelCauseFunc
	// the INVOCATION body, for procedures whose input isn't a stream
	body []byte
	// nil when the input isn't a stream
	input      *inputQueue
	inputState inputState
	// the encoded output of unary and input stream procedures
	output     []byte
	terminated atomic.Bool
	// held while sending a message for this call, so its messages go out in order
	sendMu        sync.Mutex
	streamStarted bool
	done          chan struct{}
}

func (e *execution[T]) hasOutputStream() bool {
	return e.proc.kind.HasOutputStream()
}

// The error a call was terminated with
func (e *execution[T]) terminationError() *arri.Error {
	var arriErr *arri.Error
	if errors.As(context.Cause(e.rpcCall.ctx), &arriErr) {
		return arriErr
	}
	return arri.NewError(arri.CodeCancelled, "call was terminated")
}

func (e *execution[T]) sendItem(body []byte, msgId string) error {
	e.sendMu.Lock()
	defer e.sendMu.Unlock()
	if e.terminated.Load() {
		return e.terminationError()
	}
	e.startStreamLocked()
	e.conn.send(e.rpcCall.ctx, &arri.StreamDataMessage{ReqId: e.rpcCall.ReqId, MsgId: msgId, Body: body})
	if e.terminated.Load() {
		return e.terminationError()
	}
	return nil
}

func (e *execution[T]) sendStreamStart() error {
	if !e.hasOutputStream() {
		return nil
	}
	e.sendMu.Lock()
	defer e.sendMu.Unlock()
	if e.terminated.Load() {
		return e.terminationError()
	}
	e.startStreamLocked()
	return nil
}

func (e *execution[T]) startStreamLocked() {
	if e.streamStarted {
		return
	}
	e.streamStarted = true
	e.conn.send(context.Background(), &arri.StreamStartMessage{
		ReqId:       e.rpcCall.ReqId,
		ContentType: e.rpcCall.ResponseContentType,
	})
}

// Ends the call. Only the first termination does anything.
//
// finalMsg is the call's terminating message, if the client should be sent one. abortReason is set
// when the handler may still be running and should stop.
func (e *execution[T]) terminate(finalMsg arri.ServerMessage, abortReason *arri.Error) {
	if !e.terminated.CompareAndSwap(false, true) {
		return
	}
	c := e.conn
	c.mu.Lock()
	// the client may reuse the id once it sees the final message
	if c.calls[e.rpcCall.ReqId] == e {
		delete(c.calls, e.rpcCall.ReqId)
	}
	c.mu.Unlock()
	if abortReason != nil {
		e.cancel(abortReason)
		if e.input != nil {
			e.input.fail(abortReason)
		}
	} else if e.input != nil {
		e.input.end()
	}
	if finalMsg != nil {
		e.sendMu.Lock()
		if _, isStreamEnd := finalMsg.(*arri.StreamEndMessage); isStreamEnd {
			// an empty stream still opens before it ends
			e.startStreamLocked()
		}
		c.send(context.Background(), finalMsg)
		e.sendMu.Unlock()
	}
	// like an http.Request's context once ServeHTTP returns, the call's context is done once the
	// call is over
	e.cancel(errCallEnded)
	close(e.done)
}

// The cause of a call's context once the call is over. Shared, since every call that ends normally
// has the same one.
var errCallEnded = arri.NewError(arri.CodeCancelled, "the call has ended")

type closeListener struct {
	id int
	fn func(ConnectionCloseEvent)
}

// Core's side of a connection. Owns every call on it, keyed by request id.
type connection[T any] struct {
	app       *App[T]
	id        string
	transport string
	sink      ConnectionSink
	supported map[arri.RpcKind]bool
	data      map[string]any
	callConn  *CallConnection
	// serializes Receive, so messages are handled in the order Receive is called
	receiveMu sync.Mutex
	mu        sync.Mutex
	calls     map[string]*execution[T]
	closed    atomic.Bool
	goingAway atomic.Bool
	// guarded by mu
	closeEvent     *ConnectionCloseEvent
	closeListeners []closeListener
	nextListenerId int
}

// supported is shared by every connection of the transport, and never written to
func newConnection[T any](app *App[T], id string, transport string, supported map[arri.RpcKind]bool, sink ConnectionSink) *connection[T] {
	c := &connection[T]{
		app:       app,
		id:        id,
		transport: transport,
		sink:      sink,
		supported: supported,
		data:      map[string]any{},
		calls:     map[string]*execution[T]{},
	}
	c.callConn = &CallConnection{Id: id, Transport: transport, Data: c.data, conn: c}
	return c
}

func (c *connection[T]) Id() string           { return c.id }
func (c *connection[T]) Transport() string    { return c.transport }
func (c *connection[T]) IsClosed() bool       { return c.closed.Load() }
func (c *connection[T]) Data() map[string]any { return c.data }

// The number of calls in progress
func (c *connection[T]) activeCallCount() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return len(c.calls)
}

func (c *connection[T]) Receive(msg arri.ClientMessage) {
	if started := c.receive(msg); started != nil {
		go c.run(started)
	}
}

func (c *connection[T]) RunInvocation(msg *arri.InvocationMessage) {
	if started := c.receive(msg); started != nil {
		c.run(started)
	}
}

// Dispatches msg in Receive order. Returns the call msg started, for the caller to run once the
// lock is released, so messages for that call can be received while it runs.
func (c *connection[T]) receive(msg arri.ClientMessage) *execution[T] {
	if c.closed.Load() {
		return nil
	}
	c.receiveMu.Lock()
	defer c.receiveMu.Unlock()
	var started *execution[T]
	err := recoverCall(func() error {
		started = c.dispatch(msg)
		return nil
	})
	if err != nil {
		// only reachable through a bug in core. Report it without taking the connection down.
		c.app.reportError(err, ErrorContext{Source: SourceInternal, Connection: c.callConn, Transport: c.transport})
		c.send(context.Background(), arri.ErrorFrom(err).ToMessage(""))
		return nil
	}
	return started
}

func (c *connection[T]) ReportInvalidMessage(details InvalidMessageDetails) {
	if c.closed.Load() {
		return
	}
	code := details.Code
	if code == "" {
		code = arri.CodeProtocolError
	}
	err := arri.NewError(code, details.Description)
	reqId := ""
	if arri.IsValidReqId(details.ReqId) {
		reqId = details.ReqId
	}
	if reqId != "" {
		if e := c.getCall(reqId); e != nil {
			c.fail(e, err)
			return
		}
	}
	// no active call: either a malformed INVOCATION (the client is waiting on this id) or a
	// connection-level error
	c.send(context.Background(), err.ToMessage(reqId))
}

func (c *connection[T]) Close(reason string) {
	if !c.closed.CompareAndSwap(false, true) {
		return
	}
	c.mu.Lock()
	calls := make([]*execution[T], 0, len(c.calls))
	for _, e := range c.calls {
		calls = append(calls, e)
	}
	event := ConnectionCloseEvent{ConnectionId: c.id, Transport: c.transport, Reason: reason}
	c.closeEvent = &event
	listeners := c.closeListeners
	c.closeListeners = nil
	c.mu.Unlock()
	if len(calls) > 0 {
		message := reason
		if message == "" {
			message = "connection closed"
		}
		err := arri.NewError(arri.CodeCancelled, message)
		for _, e := range calls {
			e.terminate(nil, err)
		}
	}
	for _, listener := range listeners {
		c.app.notifyCloseListener(listener.fn, event)
	}
	c.app.onConnectionClosed(c, event)
}

func (c *connection[T]) OnClose(listener func(ConnectionCloseEvent)) func() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closeEvent != nil {
		event := *c.closeEvent
		go c.app.notifyCloseListener(listener, event)
		return func() {}
	}
	id := c.nextListenerId
	c.nextListenerId++
	c.closeListeners = append(c.closeListeners, closeListener{id: id, fn: listener})
	return func() {
		c.mu.Lock()
		defer c.mu.Unlock()
		c.closeListeners = slices.DeleteFunc(c.closeListeners, func(l closeListener) bool { return l.id == id })
	}
}

// Tells the client to stop starting calls on this connection. In-flight calls continue.
func (c *connection[T]) goAway(reason string) {
	if c.closed.Load() || !c.goingAway.CompareAndSwap(false, true) {
		return
	}
	c.send(context.Background(), &arri.GoAwayMessage{Reason: reason})
}

// Waits until every call in flight has terminated, or ctx is done
func (c *connection[T]) waitIdle(ctx context.Context) error {
	c.mu.Lock()
	calls := make([]*execution[T], 0, len(c.calls))
	for _, e := range c.calls {
		calls = append(calls, e)
	}
	c.mu.Unlock()
	for _, e := range calls {
		select {
		case <-e.done:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return nil
}

// Core-initiated close: terminates every call and asks the adapter to release the native connection
func (c *connection[T]) shutdown(reason string) {
	if c.closed.Load() {
		return
	}
	c.Close(reason)
	recoverCall(func() error {
		c.sink.Close(reason)
		return nil
	})
}

func (c *connection[T]) getCall(reqId string) *execution[T] {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.calls[reqId]
}

// Returns the call an INVOCATION started, which the caller runs
func (c *connection[T]) dispatch(msg arri.ClientMessage) *execution[T] {
	reqId := arri.ReqIdOf(msg)
	if !arri.IsValidReqId(reqId) {
		c.send(context.Background(), arri.Errorf(arri.CodeProtocolError, "%q message has a missing or invalid req-id", msg.Type()).ToMessage(""))
		return nil
	}
	switch m := msg.(type) {
	case *arri.InvocationMessage:
		return c.handleInvocation(m)
	case *arri.StreamStartMessage:
		c.handleStreamStart(m)
	case *arri.StreamDataMessage:
		c.handleStreamData(m)
	case *arri.StreamEndMessage:
		c.handleStreamEnd(m)
	case *arri.CancelMessage:
		if e := c.getCall(m.ReqId); e != nil {
			reason := m.Reason
			if reason == "" {
				reason = "cancelled by client"
			}
			e.terminate(nil, arri.NewError(arri.CodeCancelled, reason))
		}
	default:
		c.send(context.Background(), arri.Errorf(arri.CodeProtocolError, "%q is not a message clients can send", msg.Type()).ToMessage(reqId))
	}
	return nil
}

// Returns the started call, or nil once the client has been told why it was rejected
func (c *connection[T]) handleInvocation(msg *arri.InvocationMessage) *execution[T] {
	e, err := c.startCall(msg)
	if err != nil {
		c.send(context.Background(), err.ToMessage(msg.ReqId))
		return nil
	}
	return e
}

// Registers the call, or returns why it was rejected. The caller runs it.
func (c *connection[T]) startCall(msg *arri.InvocationMessage) (*execution[T], *arri.Error) {
	app := c.app
	c.mu.Lock()
	defer c.mu.Unlock()
	if _, exists := c.calls[msg.ReqId]; exists {
		// the call already using this id keeps going
		return nil, arri.Errorf(arri.CodeProtocolError, "req-id %q is already in use on this connection", msg.ReqId)
	}
	if c.goingAway.Load() || !app.isAccepting() {
		return nil, arri.NewError(arri.CodeUnavailable, "server is not accepting new calls")
	}
	if limit := app.maxConcurrentCalls; limit != nil && len(c.calls) >= *limit {
		return nil, &arri.Error{
			Code:    arri.CodeRateLimited,
			Message: fmt.Sprintf("%q would be call %d in progress on this connection, more than the MaxConcurrentCalls limit of %d", msg.RpcName, len(c.calls)+1, *limit),
			Data:    map[string]int{"limit": *limit},
		}
	}
	proc := app.getProcedure(msg.RpcName)
	if proc == nil {
		return nil, arri.Errorf(arri.CodeProcedureNotFound, "procedure %q not found", msg.RpcName)
	}
	if !c.supported[proc.kind] {
		data := arri.UnsupportedKindData{
			Transport:           c.transport,
			Kind:                proc.kind,
			AvailableTransports: app.transportsSupporting(proc.kind),
		}
		return nil, &arri.Error{Code: arri.CodeUnimplemented, Message: arri.UnsupportedKindMessage(msg.RpcName, data), Data: data}
	}
	if !isJsonContentType(msg.ContentType) {
		return nil, unsupportedContentType(msg.ContentType)
	}
	if !acceptsJson(msg.Accept) {
		return nil, arri.Errorf(arri.CodeNotAcceptable, "cannot produce any of the accepted content types %q", msg.Accept)
	}
	ctx, cancel := context.WithCancelCause(context.Background())
	rpcCall := &RpcCall{
		RpcName:             msg.RpcName,
		ReqId:               msg.ReqId,
		Connection:          c.callConn,
		ClientVersion:       msg.ClientVersion,
		ContentType:         arri.DefaultContentType,
		ResponseContentType: arri.DefaultContentType,
		Headers:             msg.Headers,
		LastMsgId:           msg.LastMsgId,
		ctx:                 ctx,
	}
	e := &execution[T]{
		conn:    c,
		proc:    proc,
		rpcCall: rpcCall,
		cancel:  cancel,
		done:    make(chan struct{}),
	}
	if proc.kind.HasInputStream() {
		e.input = newInputQueue()
		e.inputState = inputAwaitingStart
	} else {
		e.body = msg.Body
	}
	e.call = app.newCall(rpcCall)
	c.calls[msg.ReqId] = e
	return e, nil
}

func (c *connection[T]) handleStreamStart(msg *arri.StreamStartMessage) {
	e := c.getCall(msg.ReqId)
	// unknown ids belong to calls that already terminated. The spec says to discard these.
	if e == nil {
		return
	}
	if e.inputState != inputAwaitingStart {
		c.fail(e, arri.Errorf(arri.CodeProtocolError, "unexpected STREAM_START for %q", e.rpcCall.RpcName))
		return
	}
	if !isJsonContentType(msg.ContentType) {
		c.fail(e, unsupportedContentType(msg.ContentType))
		return
	}
	e.inputState = inputOpen
}

func (c *connection[T]) handleStreamData(msg *arri.StreamDataMessage) {
	e := c.getCall(msg.ReqId)
	if e == nil {
		return
	}
	if e.inputState != inputOpen {
		message := "STREAM_DATA must come after STREAM_START and before STREAM_END"
		if e.inputState == inputNone {
			message = fmt.Sprintf("%q does not accept a stream", e.rpcCall.RpcName)
		}
		c.fail(e, arri.NewError(arri.CodeProtocolError, message))
		return
	}
	item, err := e.proc.decodeItem(msg.Body)
	if err != nil {
		c.fail(e, err)
		return
	}
	if limit := c.app.maxQueuedInputItems; limit != nil && e.input.queuedCount() >= *limit {
		c.fail(e, arri.Errorf(arri.CodeRateLimited, "more than %d input items are waiting for %q to read them", *limit, e.rpcCall.RpcName))
		return
	}
	e.input.push(item)
}

func (c *connection[T]) handleStreamEnd(msg *arri.StreamEndMessage) {
	e := c.getCall(msg.ReqId)
	if e == nil {
		return
	}
	if e.inputState != inputOpen {
		c.fail(e, arri.Errorf(arri.CodeProtocolError, "unexpected STREAM_END for %q", e.rpcCall.RpcName))
		return
	}
	e.inputState = inputEnded
	e.input.end()
}

// Runs the call inside its middleware chain and sends its final message.
//
// Everything that can fail once the call is accepted (decoding the input, the handler, encoding the
// output, sending stream items) happens inside the chain, so middleware sees the error. The
// terminating message is sent after the chain finishes, so middleware can replace it.
func (c *connection[T]) run(e *execution[T]) {
	var isInnerSettled atomic.Bool
	inner := func() error {
		defer isInnerSettled.Store(true)
		return e.proc.run(e)
	}
	result := runMiddlewareChain(c.app.getMiddlewares(), e.call, inner)
	if result != nil && isServerFault(result) {
		source := SourceCall
		if e.terminated.Load() {
			source = SourceCallAfterEnd
		}
		reported := error(result)
		if result.Cause != nil {
			reported = result.Cause
		}
		c.app.reportError(reported, ErrorContext{
			Source:     source,
			Call:       e.rpcCall,
			CallError:  result,
			Connection: c.callConn,
			Transport:  c.transport,
		})
	}
	if e.terminated.Load() {
		return
	}
	if result != nil {
		sent := result
		if c.app.exposeUnexpectedErrors {
			sent = exposeCause(result)
		}
		// a middleware can fail while the handler is still running (it didn't wait for next())
		var abortReason *arri.Error
		if !isInnerSettled.Load() {
			abortReason = result
		}
		e.terminate(sent.ToMessage(e.rpcCall.ReqId), abortReason)
		return
	}
	if e.hasOutputStream() {
		e.terminate(&arri.StreamEndMessage{ReqId: e.rpcCall.ReqId}, nil)
		return
	}
	e.terminate(&arri.OkMessage{
		ReqId:       e.rpcCall.ReqId,
		ContentType: e.rpcCall.ResponseContentType,
		Body:        e.output,
	}, nil)
}

// Terminates a call that is still running: tells the client why and stops the handler
func (c *connection[T]) fail(e *execution[T], err *arri.Error) {
	e.terminate(err.ToMessage(e.rpcCall.ReqId), err)
}

func (c *connection[T]) send(ctx context.Context, msg arri.ServerMessage) {
	if c.closed.Load() {
		return
	}
	if err := c.sink.Send(ctx, msg); err != nil {
		if ctx.Err() != nil {
			// a stream item that stopped waiting because its call was terminated
			return
		}
		c.Close("failed to send message: " + err.Error())
	}
}

func mediaType(contentType string) string {
	mediaType, _, _ := strings.Cut(contentType, ";")
	return strings.ToLower(strings.TrimSpace(mediaType))
}

// JSON is the only codec so far. An empty content type means the default (JSON).
func isJsonContentType(contentType string) bool {
	return contentType == "" || mediaType(contentType) == arri.DefaultContentType
}

// Whether JSON satisfies accept. An empty accept means the input's content type, which is JSON.
func acceptsJson(accept string) bool {
	if strings.TrimSpace(accept) == "" {
		return true
	}
	for _, part := range strings.Split(accept, ",") {
		switch mediaType(part) {
		case "*/*", "application/*", arri.DefaultContentType:
			return true
		}
	}
	return false
}

func unsupportedContentType(contentType string) *arri.Error {
	return arri.Errorf(arri.CodeUnsupportedContentType, "%q is not a supported content type. Supported content types: %s", contentType, arri.DefaultContentType)
}
