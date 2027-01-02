package arriserver

import (
	"context"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// RpcCall is what core knows about a call. Apps embed it in their own call type:
//
//	type MyCall struct {
//		*arriserver.RpcCall
//		User *User // set by middleware
//	}
//
//	app := arriserver.NewApp(arriserver.AppOptions[MyCall]{
//		NewCall: func(call *arriserver.RpcCall) *MyCall { return &MyCall{RpcCall: call} },
//	})
type RpcCall struct {
	RpcName string
	ReqId   string
	// The connection the call came in on
	Connection *CallConnection
	// The client's version (the app definition's info.version it was generated from). Empty if the
	// client didn't send one.
	ClientVersion string
	// The content type of the input
	ContentType string
	// The content type the output is sent as
	ResponseContentType string
	Headers             arri.Headers
	// Output streams: the id of the last item the client received, sent when it reconnects to
	// resume the stream. Empty on a fresh call. Items get ids from [OutStream.SendWithMsgId].
	LastMsgId string
	ctx       context.Context
}

// Context is cancelled when the call is terminated before its handler is done: the client
// cancelled, the connection closed, the client sent invalid stream input, or the app shut down.
// context.Cause(ctx) is the *arri.Error the call was terminated with.
func (c *RpcCall) Context() context.Context {
	return c.ctx
}

// The connection a call came in on, as handlers and middleware see it.
type CallConnection struct {
	// A random, unguessable id, unique to the connection
	Id string
	// The name of the transport the connection is on, e.g. "http" or "ws"
	Transport string
	// Set by the transport when the connection opens (see each adapter's OnConnectionOpen) and
	// shared by every call on the connection. Use it to pass what middleware needs from the
	// transport (e.g. a cookie from a WebSocket's upgrade request), so middleware works the same
	// on every transport. Calls only read it.
	Data map[string]any
	conn Connection
}

// OnClose runs listener when the connection closes. Use it to clean up anything stored per
// connection. If the connection is already closed the listener runs right away, on its own
// goroutine. Returns a function that removes the listener.
func (c *CallConnection) OnClose(listener func(ConnectionCloseEvent)) (remove func()) {
	return c.conn.OnClose(listener)
}
