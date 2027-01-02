package arri

import (
	"bytes"
	"errors"
	"slices"
	"strings"
	"testing"
)

func collect(h Headers) [][2]string {
	result := [][2]string{}
	for key, value := range h.All() {
		result = append(result, [2]string{key, value})
	}
	return result
}

func TestHeaders(t *testing.T) {
	t.Run("keys are case-insensitive and stored lowercase", func(t *testing.T) {
		h, err := NewHeaders([2]string{"X-Foo", "1"})
		if err != nil {
			t.Fatal(err)
		}
		if value, ok := h.Get("x-FOO"); !ok || value != "1" {
			t.Fatalf("got %q %v", value, ok)
		}
		if !slices.Equal(collect(h), [][2]string{{"x-foo", "1"}}) {
			t.Fatal(collect(h))
		}
	})
	t.Run("set replaces and append joins, keeping insertion order", func(t *testing.T) {
		h := Headers{}
		_ = h.Set("x-a", "1")
		_ = h.Set("x-b", "2")
		_ = h.Append("X-A", "3")
		_ = h.Set("x-b", "4")
		if !slices.Equal(collect(h), [][2]string{{"x-a", "1, 3"}, {"x-b", "4"}}) {
			t.Fatal(collect(h))
		}
		h.Delete("X-A")
		if h.Has("x-a") || h.Len() != 1 {
			t.Fatal(collect(h))
		}
	})
	t.Run("get reports missing keys", func(t *testing.T) {
		if _, ok := (Headers{}).Get("x-foo"); ok {
			t.Fatal("expected missing")
		}
	})
	t.Run("values are trimmed of spaces and tabs only", func(t *testing.T) {
		h := Headers{}
		_ = h.Set("x-foo", " \t a b \t ")
		if value, _ := h.Get("x-foo"); value != "a b" {
			t.Fatalf("got %q", value)
		}
		if TrimHeaderValue("\n a \n") != "\n a \n" {
			t.Fatal("trimmed a line feed")
		}
	})
	t.Run("clone doesn't share storage", func(t *testing.T) {
		h := Headers{}
		_ = h.Set("x-foo", "1")
		clone := h.Clone()
		_ = clone.Set("x-foo", "2")
		if value, _ := h.Get("x-foo"); value != "1" {
			t.Fatal("clone changed the original")
		}
	})
	t.Run("rejects invalid keys", func(t *testing.T) {
		for _, key := range []string{"", "x foo", "x:foo", "föo", "x\nfoo"} {
			var invalid *InvalidHeaderError
			if err := (&Headers{}).Set(key, "1"); !errors.As(err, &invalid) {
				t.Errorf("accepted key %q", key)
			}
		}
	})
	t.Run("rejects reserved keys in any casing", func(t *testing.T) {
		for _, key := range append(slices.Clone(ReservedHeaders), "Req-Id", "CONTENT-TYPE") {
			if err := (&Headers{}).Set(key, "1"); err == nil {
				t.Errorf("accepted reserved key %q", key)
			}
		}
	})
	t.Run("rejects keys reserved for transport bindings", func(t *testing.T) {
		for _, key := range []string{"arri-connection-id", "Arri-Foo"} {
			if err := (&Headers{}).Set(key, "1"); err == nil {
				t.Errorf("accepted binding key %q", key)
			}
		}
		for _, key := range []string{"arri", "arrifoo", "x-arri-foo"} {
			if err := (&Headers{}).Set(key, "1"); err != nil {
				t.Errorf("rejected key %q: %s", key, err)
			}
		}
	})
	t.Run("values may only be printable ASCII and tabs", func(t *testing.T) {
		for _, value := range []string{"caf\u00e9", "a\nb", "a\x00b", "a\rb"} {
			if err := (&Headers{}).Set("x-foo", value); err == nil {
				t.Errorf("accepted value %q", value)
			}
		}
		if err := (&Headers{}).Set("x-foo", "a\tb ~!@#$%^&*()_+-={}[]|\\:\";'<>?,./"); err != nil {
			t.Error(err)
		}
	})
}

func TestRpcKinds(t *testing.T) {
	if !IsRpcKind("unary") || !IsRpcKind("duplex_stream") || IsRpcKind("stream") || IsRpcKind("") {
		t.Fatal("IsRpcKind")
	}
	if KindUnary.HasInputStream() || !KindInStream.HasInputStream() || !KindDuplexStream.HasOutputStream() || KindInStream.HasOutputStream() {
		t.Fatal("stream directions")
	}
	cases := []struct {
		rpcName  string
		data     UnsupportedKindData
		expected string
	}{
		{"chat.send", UnsupportedKindData{Transport: "http", Kind: KindInStream, AvailableTransports: []string{"ws"}},
			`"chat.send" is an input stream, which the server doesn't serve over "http". It's available over "ws".`},
		{"chat.join", UnsupportedKindData{Transport: "http", Kind: KindDuplexStream, AvailableTransports: []string{"ws", "tcp", "quic"}},
			`"chat.join" is a bidirectional stream, which the server doesn't serve over "http". It's available over "ws", "tcp" and "quic".`},
		{"ping", UnsupportedKindData{Transport: "udp", Kind: KindUnary, AvailableTransports: []string{}},
			`"ping" is a unary procedure, which the server doesn't serve over "udp". None of the server's transports carry it.`},
	}
	for _, c := range cases {
		if got := UnsupportedKindMessage(c.rpcName, c.data); got != c.expected {
			t.Errorf("got %q\nwant %q", got, c.expected)
		}
	}
}

func TestErrorCodes(t *testing.T) {
	if !IsErrorCode("NOT_FOUND") || !IsErrorCode("CANCELLED") || IsErrorCode("not_found") {
		t.Fatal("IsErrorCode")
	}
	if !IsRetryableErrorCode(CodeUnavailable) || IsRetryableErrorCode(CodeNotFound) {
		t.Fatal("IsRetryableErrorCode")
	}
}

func mustEncode(t *testing.T, msg Message) string {
	t.Helper()
	encoded, err := EncodeMessage(msg)
	if err != nil {
		t.Fatal(err)
	}
	return string(encoded)
}

func expectEncodingError(t *testing.T, msg Message) {
	t.Helper()
	var encodingErr *MessageEncodingError
	if _, err := EncodeMessage(msg); !errors.As(err, &encodingErr) {
		t.Fatalf("expected a MessageEncodingError for %#v, got %v", msg, err)
	}
}

func TestEncoding(t *testing.T) {
	t.Run("writes custom headers as normalized", func(t *testing.T) {
		h, _ := NewHeaders([2]string{"X-Foo", " 1 "}, [2]string{"x-foo", "2"}, [2]string{"x-bar", "3"})
		got := mustEncode(t, &OkMessage{ReqId: "1", Headers: h})
		if got != "ARRIRPC/0 OK\nreq-id: 1\nx-foo: 1, 2\nx-bar: 3\n\n" {
			t.Fatalf("%q", got)
		}
	})
	t.Run("trims spaces and tabs from reserved header values", func(t *testing.T) {
		got := mustEncode(t, &StreamEndMessage{ReqId: " \t1\t ", Reason: "\t  done  \t"})
		if got != "ARRIRPC/0 STREAM_END\nreq-id: 1\nreason: done\n\n" {
			t.Fatalf("%q", got)
		}
	})
	t.Run("rejects invalid reserved header values", func(t *testing.T) {
		expectEncodingError(t, &StreamEndMessage{ReqId: "1", Reason: "a\r\nb"})
		expectEncodingError(t, &CancelMessage{ReqId: "1", Reason: "no más"})
	})
	t.Run("rejects invalid or missing req-ids", func(t *testing.T) {
		expectEncodingError(t, &CancelMessage{ReqId: ""})
		expectEncodingError(t, &CancelMessage{ReqId: " \t "})
		expectEncodingError(t, &CancelMessage{ReqId: "a b"})
		expectEncodingError(t, &CancelMessage{ReqId: strings.Repeat("a", 129)})
		mustEncode(t, &CancelMessage{ReqId: strings.Repeat("a", 128)})
		// a connection-level error has no req-id
		mustEncode(t, &ErrorMessage{})
	})
	t.Run("rejects invalid rpc names", func(t *testing.T) {
		for _, rpcName := range []string{"", "foo bar", "föo", "foo\nbar"} {
			expectEncodingError(t, &InvocationMessage{RpcName: rpcName, ReqId: "1"})
		}
	})
	t.Run("append leaves dst unchanged on error", func(t *testing.T) {
		dst := []byte("prefix")
		result, err := AppendMessage(dst, &CancelMessage{ReqId: "a b"})
		if err == nil || string(result) != "prefix" {
			t.Fatalf("%q %v", result, err)
		}
		result, err = AppendMessage(dst, &CancelMessage{ReqId: "1"})
		if err != nil || string(result) != "prefixARRIRPC/0 CANCEL\nreq-id: 1\n\n" {
			t.Fatalf("%q %v", result, err)
		}
	})
	t.Run("heartbeat interval of zero is written", func(t *testing.T) {
		zero := uint64(0)
		if got := mustEncode(t, &HeartbeatMessage{HeartbeatIntervalMs: &zero}); got != "ARRIRPC/0 HEARTBEAT\nheartbeat-interval: 0\n\n" {
			t.Fatalf("%q", got)
		}
	})
}

func TestParsing(t *testing.T) {
	t.Run("the body is a view into the input", func(t *testing.T) {
		input := []byte("ARRIRPC/0 STREAM_DATA\nreq-id: 1\n\nabc")
		msg, err := ParseMessage(input)
		if err != nil {
			t.Fatal(err)
		}
		input[len(input)-1] = 'z'
		if string(msg.(*StreamDataMessage).Body) != "abz" {
			t.Fatal("body was copied")
		}
	})
	t.Run("an empty body is no body", func(t *testing.T) {
		msg, err := ParseMessage([]byte("ARRIRPC/0 OK\nreq-id: 1\n\n"))
		if err != nil {
			t.Fatal(err)
		}
		if msg.(*OkMessage).Body != nil {
			t.Fatal("expected a nil body")
		}
		if got := mustEncode(t, &OkMessage{ReqId: "1", Body: []byte{}}); got != "ARRIRPC/0 OK\nreq-id: 1\n\n" {
			t.Fatalf("%q", got)
		}
	})
	t.Run("round trips arbitrary bytes", func(t *testing.T) {
		body := make([]byte, 256)
		for i := range body {
			body[i] = byte(i)
		}
		encoded := []byte(mustEncode(t, &StreamDataMessage{ReqId: "1", Body: body}))
		msg, err := ParseMessage(encoded)
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(msg.(*StreamDataMessage).Body, body) {
			t.Fatal("body changed")
		}
	})
	t.Run("recovers the req-id of a message in the wrong direction", func(t *testing.T) {
		_, err := ParseClientMessage([]byte("ARRIRPC/0 OK\nreq-id: 7\n\n"))
		if err == nil || err.ReqId != "7" {
			t.Fatalf("%#v", err)
		}
	})
	t.Run("does not recover an invalid req-id", func(t *testing.T) {
		_, err := ParseMessage([]byte("ARRIRPC/0 FOO\nreq-id: a b\n\n"))
		if err == nil || err.ReqId != "" {
			t.Fatalf("%#v", err)
		}
	})
}

func TestReservedRpcNames(t *testing.T) {
	for _, name := range []string{"arri.describe", "ARRI.foo", "Arri."} {
		if !IsReservedRpcName(name) {
			t.Errorf("%q should be reserved", name)
		}
	}
	for _, name := range []string{"arri", "arridescribe", "users.arri.foo"} {
		if IsReservedRpcName(name) {
			t.Errorf("%q should not be reserved", name)
		}
	}
}
