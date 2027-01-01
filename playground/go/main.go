package main

import (
	"fmt"
	"log"
	"net/http"
	"os"

	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

func main() {
	// handlers get the plain *arriserver.RpcCall. Use your own type to give them more
	app := arriserver.NewApp(arriserver.AppOptions[arriserver.RpcCall]{
		NewCall: func(call *arriserver.RpcCall) *arriserver.RpcCall { return call },
	})
	httpAdapter := arriserver.NewHttpAdapter(arriserver.HttpAdapterOptions{
		AllowOrigin: func(string) bool { return true },
	})
	app.Transport(httpAdapter)
	arriserver.Rpc(app, "sayHello", SayHello, arriserver.RpcOptions{})
	if handled, err := arriserver.HandleCli(app, os.Args[1:]); handled || err != nil {
		if err != nil {
			log.Fatal(err)
		}
		return
	}
	serve(httpAdapter)
}

func serve(handler http.Handler) {
	log.Println("listening on http://localhost:3000")
	log.Fatal(http.ListenAndServe(":3000", handler))
}

type SayHelloParams struct {
	Name string
}

type SayHelloResponse struct {
	Message string
}

func SayHello(params SayHelloParams, _ *arriserver.RpcCall) (SayHelloResponse, error) {
	return SayHelloResponse{Message: fmt.Sprintf("Hello %s", params.Name)}, nil
}
