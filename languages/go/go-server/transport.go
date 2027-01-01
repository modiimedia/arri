package arriserver

import (
	"context"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// TransportAdapter carries Arri messages over a specific transport (HTTP, WebSockets, TCP, etc).
//
// An adapter's job is limited to:
//
//  1. Opening a [Connection] (via [TransportHost.OpenConnection]) whenever a client connects.
//  2. Translating the transport's native frames into [arri.ClientMessage]s and passing them to
//     [Connection.Receive].
//  3. Writing the [arri.ServerMessage]s core hands to its [ConnectionSink] back to that client.
//  4. Calling [Connection.Close] when the client goes away.
//
// Everything that depends on protocol state (request ids, call tracking, cancellation, encoding,
// GOAWAY) is handled by core.
type TransportAdapter interface {
	// A label for this transport, e.g. "http". Exposed to handlers as call.Connection.Transport, and
	// the key of this transport's entry in the app definition's "transports".
	Name() string
	// The procedure kinds this transport carries. Core publishes it in the app definition as the
	// entry's "supportedKinds", and rejects calls of other kinds with UNIMPLEMENTED. Core reads it
	// when the transport is registered, so it must not change afterwards.
	SupportedKinds() []arri.RpcKind
	// This transport's entry in the app definition's "transports", apart from "supportedKinds":
	// whatever its clients need to know, such as paths. Encoded with encoding/json, with keys in
	// sorted order. May return nil.
	Describe() map[string]any
	// Called once, when the adapter is registered with an app.
	Attach(host TransportHost)
}

// What core gives an adapter when it is attached.
type TransportHost interface {
	// Opens a connection. Call it once per client connection: a socket, a single HTTP request, or a
	// logical connection that spans several requests.
	OpenConnection(sink ConnectionSink) Connection
	// Looks up a procedure, including built-in arri.* procedures.
	Procedure(rpcName string) (ProcedureInfo, bool)
	// Every registered procedure in registration order, including built-in arri.* procedures.
	Procedures() []ProcedureInfo
	// Reports an error that means the server has a bug, e.g. a hook the app gave the adapter
	// returned an error that isn't an *arri.Error. Goes to the app's OnError.
	ReportError(err error, context ErrorContext)
}

// What an adapter can know about a procedure.
type ProcedureInfo struct {
	Name string
	Kind arri.RpcKind
}

// Where core writes the messages for one connection.
type ConnectionSink interface {
	// Writes a message to the client. It must be safe to call from several goroutines at once.
	// Messages for a single call are sent in order and never concurrently.
	//
	// ctx is the call's context for STREAM_DATA, and context.Background() for every other message.
	// Sinks that make a stream wait while the client is slow to read (backpressure) should stop
	// waiting when ctx is done. Only STREAM_DATA should ever wait, so that messages that end or
	// manage calls still reach a client that has stopped reading.
	//
	// If it returns an error core treats the connection as lost and closes it.
	Send(ctx context.Context, msg arri.ServerMessage) error
	// Core is closing the connection (e.g. the app is shutting down). Release the native connection.
	// Not called when the adapter itself closed the connection with [Connection.Close].
	Close(reason string)
}

// A connection as an adapter sees it. Request ids are scoped to a connection.
type Connection interface {
	// A random, unguessable id issued by core. Bindings that need a logical connection id on the
	// wire (e.g. HTTP's arri-connection-id) use this one.
	Id() string
	Transport() string
	IsClosed() bool
	// Shared by every call on the connection, as call.Connection.Data. Fill it when the connection
	// opens, before any call on it is dispatched.
	Data() map[string]any
	// Hands a message from the client to core. Returns once the message has been dispatched, not
	// when the call it belongs to finishes. Messages are handled in the order Receive is called.
	Receive(msg arri.ClientMessage)
	// Like Receive, but the call the INVOCATION starts runs on the calling goroutine: it returns
	// once the call is over, or right away if the call was rejected. For connections that carry a
	// single call and wait for it anyway (e.g. one HTTP request per call), where starting a
	// goroutine per call only adds a handoff. Messages for the call can still be passed to Receive
	// from other goroutines while it runs.
	RunInvocation(msg *arri.InvocationMessage)
	// A message from the client could not be used: it failed to parse, or exceeded a size limit.
	// Pass the request id if it could be recovered so core fails that call rather than leaving it
	// hanging. Without one, core sends a connection-level ERROR. The connection stays open.
	ReportInvalidMessage(details InvalidMessageDetails)
	// The client is gone. Terminates every call on the connection.
	Close(reason string)
	// Runs listener when the connection closes, whoever closed it. If it's already closed the
	// listener runs right away, on its own goroutine. Returns a function that removes the listener.
	OnClose(listener func(ConnectionCloseEvent)) (remove func())
}

type InvalidMessageDetails struct {
	// Why the message was rejected. Sent to the client as the error message.
	Description string
	ReqId       string
	// CodeProtocolError or CodeMessageTooLarge. Defaults to CodeProtocolError.
	Code arri.ErrorCode
}

type ConnectionCloseEvent struct {
	ConnectionId string
	Transport    string
	Reason       string
}
