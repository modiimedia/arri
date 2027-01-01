package coderws

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	arri "github.com/modiimedia/arri/languages/go/go-core"
	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

type greeting struct {
	Name string
}

func newServer(t *testing.T) (*httptest.Server, *arriserver.WebSocketAdapter) {
	app := arriserver.NewApp(arriserver.AppOptions[arriserver.RpcCall]{
		NewCall: func(call *arriserver.RpcCall) *arriserver.RpcCall { return call },
	})
	ws := arriserver.NewWebSocketAdapter(arriserver.WebSocketAdapterOptions{
		MaxMessageBytes: 1024,
	})
	app.Transport(ws)
	arriserver.Rpc(app, "greet", func(in greeting, _ *arriserver.RpcCall) (greeting, error) {
		return greeting{Name: "hello " + in.Name}, nil
	}, arriserver.RpcOptions{})
	server := httptest.NewServer(Handler(ws))
	t.Cleanup(func() {
		app.Close()
		server.Close()
	})
	return server, ws
}

func dial(t *testing.T, server *httptest.Server, ws *arriserver.WebSocketAdapter) *websocket.Conn {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	url := "ws" + strings.TrimPrefix(server.URL, "http") + ws.Path()
	conn, res, err := websocket.Dial(ctx, url, &websocket.DialOptions{Subprotocols: []string{arriserver.WebSocketSubprotocol}})
	if err != nil {
		t.Fatal(err)
	}
	if res.Header.Get("Sec-Websocket-Protocol") != arriserver.WebSocketSubprotocol {
		t.Fatalf("expected the %s subprotocol", arriserver.WebSocketSubprotocol)
	}
	t.Cleanup(func() { conn.CloseNow() })
	return conn
}

func read(t *testing.T, conn *websocket.Conn) arri.ServerMessage {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	_, data, err := conn.Read(ctx)
	if err != nil {
		t.Fatal(err)
	}
	msg, parseErr := arri.ParseServerMessage(data)
	if parseErr != nil {
		t.Fatal(parseErr)
	}
	return msg
}

func write(t *testing.T, conn *websocket.Conn, msg arri.Message) {
	t.Helper()
	data, err := arri.EncodeMessage(msg)
	if err != nil {
		t.Fatal(err)
	}
	if err := conn.Write(context.Background(), websocket.MessageBinary, data); err != nil {
		t.Fatal(err)
	}
}

func TestUnaryCall(t *testing.T) {
	server, ws := newServer(t)
	conn := dial(t, server, ws)
	if _, ok := read(t, conn).(*arri.ConnectionStartMessage); !ok {
		t.Fatal("expected CONNECTION_START first")
	}
	write(t, conn, &arri.InvocationMessage{RpcName: "greet", ReqId: "1", Body: []byte(`{"name":"arri"}`)})
	ok, isOk := read(t, conn).(*arri.OkMessage)
	if !isOk || string(ok.Body) != `{"name":"hello arri"}` {
		t.Fatalf("unexpected response %+v", ok)
	}
}

func TestOversizedMessagesKeepTheSocketOpen(t *testing.T) {
	server, ws := newServer(t)
	conn := dial(t, server, ws)
	read(t, conn)
	write(t, conn, &arri.InvocationMessage{RpcName: "greet", ReqId: "1", Body: []byte(`{"name":"` + strings.Repeat("x", 2000) + `"}`)})
	if _, isErr := read(t, conn).(*arri.ErrorMessage); !isErr {
		t.Fatal("expected MESSAGE_TOO_LARGE")
	}
	write(t, conn, &arri.InvocationMessage{RpcName: "greet", ReqId: "2", Body: []byte(`{"name":"again"}`)})
	if _, isOk := read(t, conn).(*arri.OkMessage); !isOk {
		t.Fatal("the socket should still work")
	}
}

func TestRejectsOtherPaths(t *testing.T) {
	server, _ := newServer(t)
	res, err := http.Get(server.URL + "/nope")
	if err != nil {
		t.Fatal(err)
	}
	if res.StatusCode != http.StatusNotFound {
		t.Fatalf("expected 404, got %d", res.StatusCode)
	}
}
