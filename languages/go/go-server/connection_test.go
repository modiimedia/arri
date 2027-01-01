package arriserver

import (
	"context"
	"errors"
	"iter"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// A transport that keeps everything in memory, for driving the engine from tests
type memoryTransport struct {
	host  TransportHost
	kinds []arri.RpcKind
}

func (t *memoryTransport) Name() string { return "memory" }
func (t *memoryTransport) SupportedKinds() []arri.RpcKind {
	if t.kinds != nil {
		return t.kinds
	}
	return []arri.RpcKind{arri.KindUnary, arri.KindOutStream, arri.KindInStream, arri.KindDuplexStream}
}
func (t *memoryTransport) Describe() map[string]any  { return nil }
func (t *memoryTransport) Attach(host TransportHost) { t.host = host }

type memorySink struct {
	mu       sync.Mutex
	messages []arri.ServerMessage
	changed  chan struct{}
	closed   string
}

func newMemorySink() *memorySink { return &memorySink{changed: make(chan struct{}, 1000)} }

func (s *memorySink) Send(_ context.Context, msg arri.ServerMessage) error {
	s.mu.Lock()
	s.messages = append(s.messages, msg)
	s.mu.Unlock()
	s.changed <- struct{}{}
	return nil
}

func (s *memorySink) Close(reason string) {
	s.mu.Lock()
	s.closed = reason
	s.mu.Unlock()
}

// Waits until a message for reqId satisfies match
func (s *memorySink) waitFor(t *testing.T, match func(arri.ServerMessage) bool) arri.ServerMessage {
	t.Helper()
	deadline := time.After(2 * time.Second)
	for {
		s.mu.Lock()
		for _, msg := range s.messages {
			if match(msg) {
				s.mu.Unlock()
				return msg
			}
		}
		s.mu.Unlock()
		select {
		case <-s.changed:
		case <-deadline:
			t.Fatalf("timed out waiting for a message. received: %s", s.describe())
			return nil
		}
	}
}

func (s *memorySink) describe() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	parts := []string{}
	for _, msg := range s.messages {
		parts = append(parts, string(msg.Type()))
	}
	return strings.Join(parts, ",")
}

func (s *memorySink) result(t *testing.T, reqId string) arri.ServerMessage {
	t.Helper()
	return s.waitFor(t, func(msg arri.ServerMessage) bool {
		switch m := msg.(type) {
		case *arri.OkMessage:
			return m.ReqId == reqId
		case *arri.ErrorMessage:
			return m.ReqId == reqId
		case *arri.StreamEndMessage:
			return m.ReqId == reqId
		}
		return false
	})
}

func (s *memorySink) items(reqId string) []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	items := []string{}
	for _, msg := range s.messages {
		if m, ok := msg.(*arri.StreamDataMessage); ok && m.ReqId == reqId {
			items = append(items, string(m.Body))
		}
	}
	return items
}

func expectError(t *testing.T, msg arri.ServerMessage, code arri.ErrorCode) *arri.Error {
	t.Helper()
	errMsg, ok := msg.(*arri.ErrorMessage)
	if !ok {
		t.Fatalf("expected an ERROR with %s, got %s", code, msg.Type())
	}
	err, ok := arri.DecodeErrorBody(errMsg.Body)
	if !ok {
		t.Fatalf("invalid error body %s", errMsg.Body)
	}
	if err.Code != code {
		t.Fatalf("expected %s, got %s (%s)", code, err.Code, err.Message)
	}
	return err
}

type testCall struct {
	*RpcCall
}

type testApp struct {
	app       *App[testCall]
	transport *memoryTransport
}

func newTestApp(options AppOptions[testCall]) testApp {
	return newTestAppWithKinds(options, nil)
}

// kinds nil means every kind. Core reads them when the transport is registered.
func newTestAppWithKinds(options AppOptions[testCall], kinds []arri.RpcKind) testApp {
	options.NewCall = func(call *RpcCall) *testCall { return &testCall{call} }
	if options.OnError == nil {
		options.OnError = func(error, ErrorContext) {}
	}
	app := NewApp(options)
	transport := &memoryTransport{kinds: kinds}
	app.Transport(transport)
	return testApp{app: app, transport: transport}
}

func (a testApp) connect() (Connection, *memorySink) {
	sink := newMemorySink()
	return a.transport.host.OpenConnection(sink), sink
}

type greeting struct {
	Name string
}

type greetingResponse struct {
	Message string
}

func greet(input greeting, _ *testCall) (greetingResponse, error) {
	return greetingResponse{Message: "hello " + input.Name}, nil
}

func invoke(rpcName string, reqId string, body string) *arri.InvocationMessage {
	return &arri.InvocationMessage{RpcName: rpcName, ReqId: reqId, Body: []byte(body)}
}

func TestUnaryCall(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	Rpc(a.app, "greet", greet)
	conn, sink := a.connect()
	conn.Receive(invoke("greet", "1", `{"name":"arri"}`))
	ok, isOk := sink.result(t, "1").(*arri.OkMessage)
	if !isOk {
		t.Fatalf("expected OK, got %s", sink.describe())
	}
	if string(ok.Body) != `{"message":"hello arri"}` {
		t.Fatalf("unexpected body %s", ok.Body)
	}
}

func TestInvalidInput(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	Rpc(a.app, "greet", greet)
	conn, sink := a.connect()
	conn.Receive(invoke("greet", "1", `{"name":1}`))
	expectError(t, sink.result(t, "1"), arri.CodeInvalidInput)
}

func TestUnknownProcedure(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	conn, sink := a.connect()
	conn.Receive(invoke("nope", "1", `{}`))
	expectError(t, sink.result(t, "1"), arri.CodeProcedureNotFound)
}

func TestDuplicateRequestId(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	release := make(chan struct{})
	Rpc(a.app, "wait", func(_ arri.EmptyMessage, _ *testCall) (arri.EmptyMessage, error) {
		<-release
		return arri.EmptyMessage{}, nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("wait", "1", ``))
	conn.Receive(invoke("wait", "1", ``))
	expectError(t, sink.result(t, "1"), arri.CodeProtocolError)
	close(release)
}

func TestRegistrationOptions(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	echo := func(in greeting, _ *testCall) (greeting, error) { return in, nil }
	Rpc(a.app, "tests.noOptions", echo)
	Rpc(a.app, "tests.withOptions", echo, RpcOptions{Description: "says hello"})
	if p := a.app.getProcedure("tests.withOptions"); p == nil || p.description != "says hello" {
		t.Fatalf("expected the options to be used")
	}
	defer func() {
		if recover() == nil {
			t.Fatal("expected registering with two RpcOptions to panic")
		}
	}()
	Rpc(a.app, "tests.twoOptions", echo, RpcOptions{}, RpcOptions{})
}

func TestUnsupportedKind(t *testing.T) {
	a := newTestAppWithKinds(AppOptions[testCall]{}, []arri.RpcKind{arri.KindUnary})
	OutStreamRpc(a.app, "count", func(_ arri.EmptyMessage, stream *OutStream[greeting], _ *testCall) error {
		return nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("count", "1", ``))
	expectError(t, sink.result(t, "1"), arri.CodeUnimplemented)
}

func TestOutStream(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	OutStreamRpc(a.app, "count", func(_ arri.EmptyMessage, stream *OutStream[greeting], _ *testCall) error {
		for _, name := range []string{"a", "b", "c"} {
			if err := stream.Send(greeting{Name: name}); err != nil {
				return err
			}
		}
		return nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("count", "1", ``))
	if _, ok := sink.result(t, "1").(*arri.StreamEndMessage); !ok {
		t.Fatalf("expected STREAM_END, got %s", sink.describe())
	}
	if got := sink.describe(); got != "STREAM_START,STREAM_DATA,STREAM_DATA,STREAM_DATA,STREAM_END" {
		t.Fatalf("unexpected messages %s", got)
	}
	if items := sink.items("1"); items[2] != `{"name":"c"}` {
		t.Fatalf("unexpected items %v", items)
	}
}

func TestOutStreamErrorAfterItems(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	OutStreamRpc(a.app, "fail", func(_ arri.EmptyMessage, stream *OutStream[greeting], _ *testCall) error {
		stream.Send(greeting{Name: "a"})
		return arri.NewError(arri.CodeUnavailable, "restarting")
	})
	conn, sink := a.connect()
	conn.Receive(invoke("fail", "1", ``))
	err := expectError(t, sink.result(t, "1"), arri.CodeUnavailable)
	if err.Message != "restarting" {
		t.Fatalf("unexpected message %s", err.Message)
	}
	if len(sink.items("1")) != 1 {
		t.Fatalf("expected one item, got %s", sink.describe())
	}
}

func TestCancelStopsHandler(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	stopped := make(chan error, 1)
	Rpc(a.app, "wait", func(_ arri.EmptyMessage, call *testCall) (arri.EmptyMessage, error) {
		<-call.Context().Done()
		stopped <- context.Cause(call.Context())
		return arri.EmptyMessage{}, nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("wait", "1", ``))
	conn.Receive(&arri.CancelMessage{ReqId: "1", Reason: "bye"})
	select {
	case <-stopped:
	case <-time.After(2 * time.Second):
		t.Fatal("the handler was not cancelled")
	}
	time.Sleep(20 * time.Millisecond)
	if got := sink.describe(); got != "" {
		t.Fatalf("a cancelled call should get no response, got %s", got)
	}
}

func TestInStream(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	InStreamRpc(a.app, "collect", func(input iter.Seq2[greeting, error], _ *testCall) (greetingResponse, error) {
		names := []string{}
		for item, err := range input {
			if err != nil {
				return greetingResponse{}, err
			}
			names = append(names, item.Name)
		}
		return greetingResponse{Message: strings.Join(names, ",")}, nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("collect", "1", ``))
	conn.Receive(&arri.StreamStartMessage{ReqId: "1"})
	conn.Receive(&arri.StreamDataMessage{ReqId: "1", Body: []byte(`{"name":"a"}`)})
	conn.Receive(&arri.StreamDataMessage{ReqId: "1", Body: []byte(`{"name":"b"}`)})
	conn.Receive(&arri.StreamEndMessage{ReqId: "1"})
	ok, isOk := sink.result(t, "1").(*arri.OkMessage)
	if !isOk || string(ok.Body) != `{"message":"a,b"}` {
		t.Fatalf("unexpected result %s", sink.describe())
	}
}

func TestInStreamInvalidItem(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	InStreamRpc(a.app, "collect", func(input iter.Seq2[greeting, error], _ *testCall) (greetingResponse, error) {
		for _, err := range input {
			if err != nil {
				return greetingResponse{}, err
			}
		}
		return greetingResponse{}, nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("collect", "1", ``))
	conn.Receive(&arri.StreamStartMessage{ReqId: "1"})
	conn.Receive(&arri.StreamDataMessage{ReqId: "1", Body: []byte(`{"name":5}`)})
	expectError(t, sink.result(t, "1"), arri.CodeInvalidInput)
}

func TestDuplexStream(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	DuplexStreamRpc(a.app, "echo", func(input iter.Seq2[greeting, error], stream *OutStream[greeting], _ *testCall) error {
		for item, err := range input {
			if err != nil {
				return err
			}
			if err := stream.Send(item); err != nil {
				return err
			}
		}
		return nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("echo", "1", ``))
	conn.Receive(&arri.StreamStartMessage{ReqId: "1"})
	conn.Receive(&arri.StreamDataMessage{ReqId: "1", Body: []byte(`{"name":"a"}`)})
	sink.waitFor(t, func(msg arri.ServerMessage) bool { _, ok := msg.(*arri.StreamDataMessage); return ok })
	conn.Receive(&arri.StreamEndMessage{ReqId: "1"})
	if _, ok := sink.result(t, "1").(*arri.StreamEndMessage); !ok {
		t.Fatalf("expected STREAM_END, got %s", sink.describe())
	}
}

func TestMiddleware(t *testing.T) {
	t.Run("can reject a call", func(t *testing.T) {
		a := newTestApp(AppOptions[testCall]{})
		Use(a.app, func(call *testCall, next func() *arri.Error) error {
			return arri.NewError(arri.CodeUnauthenticated, "no")
		})
		called := false
		Rpc(a.app, "greet", func(in greeting, call *testCall) (greetingResponse, error) {
			called = true
			return greet(in, call)
		})
		conn, sink := a.connect()
		conn.Receive(invoke("greet", "1", `{"name":"a"}`))
		expectError(t, sink.result(t, "1"), arri.CodeUnauthenticated)
		if called {
			t.Fatal("the handler should not run")
		}
	})
	t.Run("sees the handler's error and can replace it", func(t *testing.T) {
		a := newTestApp(AppOptions[testCall]{})
		var seen *arri.Error
		Use(a.app, func(call *testCall, next func() *arri.Error) error {
			seen = next()
			return arri.NewError(arri.CodeUnavailable, "replaced")
		})
		Rpc(a.app, "fail", func(_ arri.EmptyMessage, _ *testCall) (arri.EmptyMessage, error) {
			return arri.EmptyMessage{}, arri.NewError(arri.CodeConflict, "original")
		})
		conn, sink := a.connect()
		conn.Receive(invoke("fail", "1", ``))
		expectError(t, sink.result(t, "1"), arri.CodeUnavailable)
		if seen == nil || seen.Code != arri.CodeConflict {
			t.Fatalf("middleware should see the handler's error, got %v", seen)
		}
	})
	t.Run("returning nil keeps the handler's result", func(t *testing.T) {
		a := newTestApp(AppOptions[testCall]{})
		order := []string{}
		Use(a.app, func(call *testCall, next func() *arri.Error) error {
			order = append(order, "first:before")
			next()
			order = append(order, "first:after")
			return nil
		})
		Use(a.app, func(call *testCall, next func() *arri.Error) error {
			order = append(order, "second")
			next()
			return nil
		})
		Rpc(a.app, "greet", greet)
		conn, sink := a.connect()
		conn.Receive(invoke("greet", "1", `{"name":"a"}`))
		if _, ok := sink.result(t, "1").(*arri.OkMessage); !ok {
			t.Fatalf("expected OK, got %s", sink.describe())
		}
		if strings.Join(order, ",") != "first:before,second,first:after" {
			t.Fatalf("unexpected order %v", order)
		}
	})
	t.Run("forgetting next() is an internal error", func(t *testing.T) {
		a := newTestApp(AppOptions[testCall]{})
		Use(a.app, func(call *testCall, next func() *arri.Error) error { return nil })
		Rpc(a.app, "greet", greet)
		conn, sink := a.connect()
		conn.Receive(invoke("greet", "1", `{"name":"a"}`))
		expectError(t, sink.result(t, "1"), arri.CodeInternal)
	})
}

func TestUnexpectedErrorsAreHidden(t *testing.T) {
	var reported error
	a := newTestApp(AppOptions[testCall]{OnError: func(err error, _ ErrorContext) { reported = err }})
	Rpc(a.app, "fail", func(_ arri.EmptyMessage, _ *testCall) (arri.EmptyMessage, error) {
		return arri.EmptyMessage{}, errors.New("database password is hunter2")
	})
	conn, sink := a.connect()
	conn.Receive(invoke("fail", "1", ``))
	err := expectError(t, sink.result(t, "1"), arri.CodeInternal)
	if strings.Contains(err.Message, "hunter2") {
		t.Fatal("unexpected errors must not reach the client")
	}
	time.Sleep(10 * time.Millisecond)
	if reported == nil || !strings.Contains(reported.Error(), "hunter2") {
		t.Fatalf("the original error should reach OnError, got %v", reported)
	}
}

func TestPanicsBecomeInternalErrors(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	Rpc(a.app, "panic", func(_ arri.EmptyMessage, _ *testCall) (arri.EmptyMessage, error) {
		panic("oops")
	})
	conn, sink := a.connect()
	conn.Receive(invoke("panic", "1", ``))
	expectError(t, sink.result(t, "1"), arri.CodeInternal)
}

func TestMaxConcurrentCalls(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{MaxConcurrentCalls: arri.Enabled(1)})
	release := make(chan struct{})
	Rpc(a.app, "wait", func(_ arri.EmptyMessage, _ *testCall) (arri.EmptyMessage, error) {
		<-release
		return arri.EmptyMessage{}, nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("wait", "1", ``))
	conn.Receive(invoke("wait", "2", ``))
	expectError(t, sink.result(t, "2"), arri.CodeRateLimited)
	close(release)
	if _, ok := sink.result(t, "1").(*arri.OkMessage); !ok {
		t.Fatalf("expected OK, got %s", sink.describe())
	}
}

func TestShutdownWaitsForCalls(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	release := make(chan struct{})
	Rpc(a.app, "wait", func(_ arri.EmptyMessage, _ *testCall) (arri.EmptyMessage, error) {
		<-release
		return arri.EmptyMessage{}, nil
	})
	conn, sink := a.connect()
	conn.Receive(invoke("wait", "1", ``))
	done := make(chan error)
	go func() { done <- a.app.Shutdown(context.Background()) }()
	sink.waitFor(t, func(msg arri.ServerMessage) bool { _, ok := msg.(*arri.GoAwayMessage); return ok })
	conn.Receive(invoke("wait", "2", ``))
	expectError(t, sink.result(t, "2"), arri.CodeUnavailable)
	close(release)
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("shutdown did not finish")
	}
	if _, ok := sink.result(t, "1").(*arri.OkMessage); !ok {
		t.Fatalf("the in-flight call should finish, got %s", sink.describe())
	}
}

func TestRegistrationRejectsBadNames(t *testing.T) {
	for _, name := range []string{"", "arri.describe", "has space", "greet"} {
		a := newTestApp(AppOptions[testCall]{})
		Rpc(a.app, "greet", greet)
		func() {
			defer func() {
				if recover() == nil {
					t.Errorf("registering %q should panic", name)
				}
			}()
			Rpc(a.app, name, greet)
		}()
	}
}

func TestRunInvocationReturnsOnceTheCallIsOver(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	var handlerDone atomic.Bool
	Rpc(a.app, "greet", func(input greeting, call *testCall) (greetingResponse, error) {
		time.Sleep(20 * time.Millisecond)
		handlerDone.Store(true)
		return greet(input, call)
	})
	conn, sink := a.connect()
	conn.RunInvocation(invoke("greet", "1", `{"name":"arri"}`))
	if !handlerDone.Load() {
		t.Fatal("RunInvocation returned before the handler finished")
	}
	ok, isOk := sink.result(t, "1").(*arri.OkMessage)
	if !isOk || string(ok.Body) != `{"message":"hello arri"}` {
		t.Fatalf("unexpected result %s", sink.describe())
	}
}

func TestRunInvocationReturnsWhenTheCallIsRejected(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	conn, sink := a.connect()
	conn.RunInvocation(invoke("missing", "1", ``))
	expectError(t, sink.result(t, "1"), arri.CodeProcedureNotFound)
}

func TestRunInvocationStillReceivesInput(t *testing.T) {
	a := newTestApp(AppOptions[testCall]{})
	started := make(chan struct{})
	InStreamRpc(a.app, "collect", func(input iter.Seq2[greeting, error], _ *testCall) (greetingResponse, error) {
		close(started)
		names := []string{}
		for item, err := range input {
			if err != nil {
				return greetingResponse{}, err
			}
			names = append(names, item.Name)
		}
		return greetingResponse{Message: strings.Join(names, ",")}, nil
	})
	conn, sink := a.connect()
	go func() {
		<-started
		conn.Receive(&arri.StreamStartMessage{ReqId: "1"})
		conn.Receive(&arri.StreamDataMessage{ReqId: "1", Body: []byte(`{"name":"a"}`)})
		conn.Receive(&arri.StreamEndMessage{ReqId: "1"})
	}()
	conn.RunInvocation(invoke("collect", "1", ``))
	ok, isOk := sink.result(t, "1").(*arri.OkMessage)
	if !isOk || string(ok.Body) != `{"message":"a"}` {
		t.Fatalf("unexpected result %s", sink.describe())
	}
}
