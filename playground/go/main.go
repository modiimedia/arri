package main

import (
	"fmt"
	"net/http"

	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

func main() {
	app := arriserver.NewApp(http.DefaultServeMux, arriserver.AppOptions[arriserver.DefaultEvent]{
		OnRequest: func(event *arriserver.DefaultEvent) arriserver.RpcError {
			event.Writer().Header().Add("Access-Control-Allow-Origin", "*")
			return nil
		},
	}, arriserver.CreateDefaultEvent)
	arriserver.Rpc(&app, SayHello, arriserver.RpcOptions{})
	app.Run(arriserver.RunOptions{})
}

type SayHelloParams struct {
	Name string
}

type SayHelloResponse struct {
	Message string
}

func SayHello(params SayHelloParams, event arriserver.DefaultEvent) (SayHelloResponse, arriserver.RpcError) {
	return SayHelloResponse{Message: fmt.Sprintf("Hello %s", params.Name)}, nil
}
