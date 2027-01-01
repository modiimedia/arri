package arriserver

import (
	"fmt"
	"iter"
	"reflect"
	"strings"

	"github.com/iancoleman/strcase"
	arri "github.com/modiimedia/arri/languages/go/go-core"
	"github.com/modiimedia/arri/languages/go/go-core/utils"
)

// Options for a procedure. Every field is optional, and so is passing it: a registration takes at
// most one.
type RpcOptions struct {
	// Becomes the doc comment of the generated method
	Description  string
	IsDeprecated bool
	// Why it's deprecated, or what to use instead
	DeprecatedNote string
	// The API version it was deprecated in
	DeprecatedSince string
}

// A unary procedure: one input, one output.
//
// Use arri.EmptyMessage as In for a procedure that takes no input, and as Out for one that returns
// nothing. Return an *arri.Error to fail the call with that error. Any other error fails it with
// INTERNAL, and is kept as the error's Cause.
func Rpc[In, Out, T any](app *App[T], name string, handler func(input In, call *T) (Out, error), options ...RpcOptions) {
	p := newProcedure[In, Out](app, name, arri.KindUnary, rpcOptions(name, options))
	p.run = func(e *execution[T]) error {
		input, err := decodeBody[In](p, e.body)
		if err != nil {
			return err
		}
		output, err := handler(input, e.call)
		if err != nil {
			return err
		}
		e.output, err = p.encodeOutput(output)
		return err
	}
	app.register(p)
}

// An output stream procedure: one input, a stream of outputs. Send each item with stream.Send,
// and return nil to end the stream. Returning an error fails the call with it.
func OutStreamRpc[In, Out, T any](app *App[T], name string, handler func(input In, stream *OutStream[Out], call *T) error, options ...RpcOptions) {
	p := newProcedure[In, Out](app, name, arri.KindOutStream, rpcOptions(name, options))
	p.run = func(e *execution[T]) error {
		input, err := decodeBody[In](p, e.body)
		if err != nil {
			return err
		}
		return handler(input, &OutStream[Out]{e: e, encode: p.encodeItem}, e.call)
	}
	app.register(p)
}

// An input stream procedure: a stream of inputs, one output.
//
// The input yields each item the client sends. It ends when the client ends its input, and yields
// an error (then stops) if the call is terminated while the handler is reading it, e.g. because the
// client cancelled. The procedure may respond before reading all of its input.
func InStreamRpc[In, Out, T any](app *App[T], name string, handler func(input iter.Seq2[In, error], call *T) (Out, error), options ...RpcOptions) {
	p := newProcedure[In, Out](app, name, arri.KindInStream, rpcOptions(name, options))
	p.run = func(e *execution[T]) error {
		output, err := handler(inputSeq[In](e), e.call)
		if err != nil {
			return err
		}
		e.output, err = p.encodeOutput(output)
		return err
	}
	app.register(p)
}

// A bidirectional stream procedure: a stream of inputs and a stream of outputs. See
// [InStreamRpc] for the input and [OutStreamRpc] for the output.
func DuplexStreamRpc[In, Out, T any](app *App[T], name string, handler func(input iter.Seq2[In, error], stream *OutStream[Out], call *T) error, options ...RpcOptions) {
	p := newProcedure[In, Out](app, name, arri.KindDuplexStream, rpcOptions(name, options))
	p.run = func(e *execution[T]) error {
		return handler(inputSeq[In](e), &OutStream[Out]{e: e, encode: p.encodeItem}, e.call)
	}
	app.register(p)
}

// OutStream sends a procedure's output stream.
type OutStream[T any] struct {
	e      streamSender
	encode func(any) ([]byte, error)
}

// What an OutStream sends through: the call's execution
type streamSender interface {
	sendItem(body []byte, msgId string) error
	sendStreamStart() error
}

// Send sends one item. It waits while the client is slow to read the stream.
//
// It fails once the call is over (e.g. the client cancelled), with the *arri.Error the call ended
// with. Return that error from the handler.
func (s *OutStream[T]) Send(item T) error {
	return s.send(item, "")
}

// SendWithMsgId sends one item with an id, so a client that reconnects can resume after it: it
// sends the id of the last item it received, which the handler reads as call.LastMsgId. msgId
// must be a valid header value (no line breaks).
func (s *OutStream[T]) SendWithMsgId(item T, msgId string) error {
	if msgId != "" && !arri.IsValidHeaderValue(msgId) {
		return arri.Errorf(arri.CodeOutputEncodingError, "invalid msgId %q. It must be a valid header value.", msgId)
	}
	return s.send(item, msgId)
}

func (s *OutStream[T]) send(item T, msgId string) error {
	body, err := s.encode(item)
	if err != nil {
		return err
	}
	return s.e.sendItem(body, msgId)
}

// Start sends STREAM_START now.
//
// By default STREAM_START is sent just before the first item (or just before STREAM_END if the
// stream is empty), so an error the handler returns before then is sent as a plain ERROR, which
// lets transports like HTTP respond with a proper error status. Call Start when a stream may be
// idle for a while before its first item, so the client knows the stream is open.
func (s *OutStream[T]) Start() error {
	return s.e.sendStreamStart()
}

// What the engine needs from a procedure, with its types erased.
type procedure[T any] struct {
	name            string
	kind            arri.RpcKind
	description     string
	isDeprecated    bool
	deprecatedNote  string
	deprecatedSince string
	// nil when the procedure takes no input / returns nothing
	inputType  reflect.Type
	outputType reflect.Type
	// names in the app definition's "definitions"
	inputName  string
	outputName string
	inputDef   *arri.TypeDef
	outputDef  *arri.TypeDef
	encoding   arri.EncodingOptions
	run        func(e *execution[T]) error
	// decodes one input stream item
	decodeItem func(body []byte) (any, *arri.Error)
	// encodes a value of the procedure's output type
	encodeItem func(value any) ([]byte, error)
}

// The options a registration was given. More than one is a mistake in the app, caught at startup.
func rpcOptions(name string, options []RpcOptions) RpcOptions {
	switch len(options) {
	case 0:
		return RpcOptions{}
	case 1:
		return options[0]
	}
	panic(fmt.Sprintf("arri: %s was registered with %d RpcOptions. Pass at most one.", name, len(options)))
}

func newProcedure[In, Out, T any](app *App[T], name string, kind arri.RpcKind, options RpcOptions) *procedure[T] {
	p := &procedure[T]{
		name:            name,
		kind:            kind,
		description:     options.Description,
		isDeprecated:    options.IsDeprecated,
		deprecatedNote:  options.DeprecatedNote,
		deprecatedSince: options.DeprecatedSince,
		encoding:        app.encoding,
	}
	if t := reflect.TypeFor[In](); !utils.IsEmptyMessage(t) {
		p.inputType = t
		p.inputName, p.inputDef = definitionFor(name, "Input", t, app.encoding)
	}
	if t := reflect.TypeFor[Out](); !utils.IsEmptyMessage(t) {
		p.outputType = t
		p.outputName, p.outputDef = definitionFor(name, "Output", t, app.encoding)
	}
	p.decodeItem = func(body []byte) (any, *arri.Error) {
		var item In
		if err := decodeInto(p, body, &item); err != nil {
			return nil, err
		}
		return item, nil
	}
	p.encodeItem = p.encodeOutput
	return p
}

// A type's name in the app definition: its id (Go types get one from their type name), or one
// derived from the procedure name (users.getUser → UsersGetUserInput) for anonymous types.
func definitionFor(rpcName string, suffix string, t reflect.Type, options arri.EncodingOptions) (string, *arri.TypeDef) {
	def, err := arri.TypeToTypeDef(t, options)
	if err != nil {
		panic(fmt.Sprintf("arri: cannot describe the %s of %q: %v", strings.ToLower(suffix), rpcName, err))
	}
	if def.Metadata.IsSome() && def.Metadata.Unwrap().Id.IsSome() {
		return def.Metadata.Unwrap().Id.Unwrap(), def
	}
	return strcase.ToCamel(strings.ReplaceAll(rpcName, ".", "_") + "_" + suffix), def
}

func decodeBody[In any, T any](p *procedure[T], body []byte) (In, error) {
	var input In
	if p.inputType == nil {
		return input, nil
	}
	if err := decodeInto(p, body, &input); err != nil {
		return input, err
	}
	return input, nil
}

func decodeInto[In any, T any](p *procedure[T], body []byte, target *In) *arri.Error {
	if p.inputType == nil {
		return nil
	}
	if decodeErr := arri.DecodeJSON(body, target, p.encoding); decodeErr != nil {
		return &arri.Error{Code: arri.CodeInvalidInput, Message: decodeErr.Error(), Data: decodeErr.Errors}
	}
	return nil
}

func (p *procedure[T]) encodeOutput(value any) ([]byte, error) {
	if p.outputType == nil {
		return nil, nil
	}
	body, err := arri.EncodeJSON(value, p.encoding)
	if err != nil {
		return nil, &arri.Error{Code: arri.CodeOutputEncodingError, Message: err.Error(), Cause: err}
	}
	return body, nil
}

func inputSeq[In any, T any](e *execution[T]) iter.Seq2[In, error] {
	return func(yield func(In, error) bool) {
		for {
			item, err := e.input.next(e.rpcCall.ctx)
			if err == errInputEnded {
				return
			}
			if err != nil {
				var zero In
				yield(zero, err)
				return
			}
			if !yield(item.(In), nil) {
				// the handler stopped reading. Later input is dropped
				e.input.end()
				return
			}
		}
	}
}
