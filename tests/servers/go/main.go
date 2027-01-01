package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/modiimedia/arri/languages/go/adapters/coderws"
	"github.com/modiimedia/arri/languages/go/adapters/gorillaws"
	arri "github.com/modiimedia/arri/languages/go/go-core"
	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

// The call type handlers and middleware receive
type Call struct {
	*arriserver.RpcCall
}

// short heartbeats so the integration tests can check that idle streams stay open
const heartbeatInterval = 500 * time.Millisecond

// the only browser origin allowed to call the server. Used by the CORS and WebSocket origin tests
const allowedOrigin = "https://allowed.arri.test"

func main() {
	app := arriserver.NewApp(arriserver.AppOptions[Call]{
		NewCall: func(call *arriserver.RpcCall) *Call { return &Call{RpcCall: call} },
		Info:    arriserver.AppInfo{Version: "10"},
	})

	httpAdapter := arriserver.NewHttpAdapter(arriserver.HttpAdapterOptions{
		Prefix:            "/rpcs",
		HeartbeatInterval: arri.Some(arri.NotNull(heartbeatInterval)),
		// short, so the integration tests can check that clients replace an expired logical connection
		ConnectionIdleTimeout: time.Second,
		// checks that clients send their headers on every request of a split call
		GetConnectionIdentity: func(r *http.Request) (string, error) {
			return r.Header.Get("x-test-header"), nil
		},
		AllowedOrigins: []string{allowedOrigin},
		Cors:           arriserver.CorsOptions{ExposedHeaders: []string{"x-request-id"}},
	})
	// both transports live under /rpcs. Clients learn the paths from the app definition, so their
	// base URL is just the server's origin
	app.Transport(httpAdapter)
	wsAdapter := arriserver.NewWebSocketAdapter(arriserver.WebSocketAdapterOptions{
		Path:              "/rpcs/arri/ws",
		HeartbeatInterval: arri.Some(arri.NotNull(heartbeatInterval)),
		AllowedOrigins:    []string{allowedOrigin},
		OnConnectionOpen: func(event arriserver.WebSocketConnectionOpenEvent) error {
			// lets clients test how they report rejected connections
			code := event.Request.URL.Query().Get("reject-connection")
			if code == string(arri.CodeUnauthenticated) || code == string(arri.CodePermissionDenied) {
				return arri.Errorf(arri.ErrorCode(code), "connection rejected with %s", code)
			}
			return nil
		},
	})
	app.Transport(wsAdapter)

	arriserver.Use(app, func(call *Call, next func() *arri.Error) error {
		if value, _ := call.Headers.Get("x-test-header"); value == "" {
			return arri.NewError(arri.CodeUnauthenticated, "Missing test auth header 'x-test-header'")
		}
		next()
		return nil
	})

	registerProcedures(app)

	if handled, err := arriserver.HandleCli(app, os.Args[1:]); handled || err != nil {
		if err != nil {
			log.Fatal(err)
		}
		return
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/status", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(200)
		w.Write([]byte("ok"))
	})
	// WS_LIBRARY=gorilla runs the WebSocket transport on gorilla/websocket instead of coder/websocket
	wsHandler := coderws.Handler(wsAdapter)
	if os.Getenv("WS_LIBRARY") == "gorilla" {
		wsHandler = gorillaws.Handler(wsAdapter)
	}
	mux.Handle(wsAdapter.Path(), wsHandler)
	mux.Handle("/", httpAdapter)

	port := os.Getenv("PORT")
	if port == "" {
		port = "2020"
	}
	server := &http.Server{Addr: ":" + port, Handler: mux}
	go func() {
		signals := make(chan os.Signal, 1)
		signal.Notify(signals, syscall.SIGINT, syscall.SIGTERM)
		<-signals
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		app.Shutdown(ctx)
		server.Shutdown(ctx)
	}()
	log.Printf("Starting server at http://localhost:%s", port)
	if err := server.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
}
