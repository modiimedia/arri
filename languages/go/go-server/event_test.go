package arriserver_test

import (
	"net/http"
	"testing"

	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

type CustomEvent struct {
	req *http.Request
	res http.ResponseWriter
}

func (e CustomEvent) Request() *http.Request {
	return e.req
}

func (e CustomEvent) Writer() http.ResponseWriter {
	return e.res
}

func TestIsEvent(t *testing.T) {
	if !arriserver.IsEvent(arriserver.DefaultEvent{}) {
		t.Fatal()
	}
	if !arriserver.IsEvent(CustomEvent{}) {
		t.Fatal()
	}
}
