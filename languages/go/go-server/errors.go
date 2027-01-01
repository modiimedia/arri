package arriserver

import (
	"fmt"
	"log"
	"runtime/debug"
	"strings"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// Where an error reported to OnError happened.
type ErrorSource string

const (
	// A call failed with an error that means the server is at fault (INTERNAL or
	// OUTPUT_ENCODING_ERROR). The client was sent the error.
	SourceCall ErrorSource = "call"
	// The same, but the call had already ended (e.g. it was cancelled), so the client wasn't sent
	// anything.
	SourceCallAfterEnd ErrorSource = "call_after_end"
	// A transport's OnConnectionOpen returned an error that isn't an *arri.Error.
	SourceConnectionOpen ErrorSource = "connection_open"
	// The HTTP adapter's GetConnectionIdentity returned an error that isn't an *arri.Error.
	SourceConnectionIdentity ErrorSource = "connection_identity"
	// A connection close listener panicked.
	SourceCloseListener ErrorSource = "close_listener"
	// A bug in Arri itself.
	SourceInternal ErrorSource = "internal"
)

type ErrorContext struct {
	Source ErrorSource
	// The call, for SourceCall and SourceCallAfterEnd
	Call *RpcCall
	// The error the call failed with, for SourceCall and SourceCallAfterEnd. This is what its
	// client was sent (before ExposeUnexpectedErrors), or would have been.
	CallError *arri.Error
	// The connection, when the error belongs to one
	Connection *CallConnection
	// The name of the transport, when the error came from one
	Transport string
}

// Receives errors that mean the server has a bug. err is what went wrong, e.g. the error a handler
// returned rather than the INTERNAL error its client was sent.
type ErrorReporter func(err error, context ErrorContext)

func defaultErrorReporter(err error, context ErrorContext) {
	where := string(context.Source)
	if context.Call != nil {
		where = fmt.Sprintf("%s %q", context.Source, context.Call.RpcName)
	}
	log.Printf("[arri] unexpected error (%s): %v", where, err)
}

// Calls reporter without letting it panic into whoever reported the error
func safelyReport(reporter ErrorReporter, err error, context ErrorContext) {
	defer func() {
		if r := recover(); r != nil {
			log.Printf("[arri] OnError panicked: %v (reporting: %v)", r, err)
		}
	}()
	reporter(err, context)
}

// The codes that mean the server, not the caller, is at fault. Calls that fail with them are
// reported to OnError.
func isServerFault(err *arri.Error) bool {
	return err.Code == arri.CodeInternal || err.Code == arri.CodeOutputEncodingError
}

// A panic, recovered from a handler, middleware or hook
type PanicError struct {
	Value any
	Stack string
}

func (e *PanicError) Error() string {
	return fmt.Sprintf("panic: %v", e.Value)
}

// Runs fn, turning a panic into a *PanicError
func recoverCall(fn func() error) (err error) {
	defer func() {
		if r := recover(); r != nil {
			err = &PanicError{Value: r, Stack: string(debug.Stack())}
		}
	}()
	return fn()
}

// For ExposeUnexpectedErrors: if err has a cause, a copy that sends the cause's message (and the
// stack trace, for panics) to the client
func exposeCause(err *arri.Error) *arri.Error {
	if err.Cause == nil {
		return err
	}
	exposed := *err
	exposed.Message = err.Cause.Error()
	if panicErr, ok := err.Cause.(*PanicError); ok {
		exposed.Trace = strings.Split(strings.TrimSpace(panicErr.Stack), "\n")
	}
	return &exposed
}
