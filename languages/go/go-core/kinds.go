package arri

import (
	"fmt"
	"strings"
)

// The kind of a procedure. See "Overview" in the Arri RPC spec.
type RpcKind string

const (
	// One input, one output
	KindUnary RpcKind = "unary"
	// One input, a stream of outputs
	KindOutStream RpcKind = "out_stream"
	// A stream of inputs, one output
	KindInStream RpcKind = "in_stream"
	// A stream of inputs and a stream of outputs
	KindDuplexStream RpcKind = "duplex_stream"
)

// Every kind of procedure, in the order the spec lists them.
var RpcKinds = []RpcKind{KindUnary, KindOutStream, KindInStream, KindDuplexStream}

func IsRpcKind(input string) bool {
	switch RpcKind(input) {
	case KindUnary, KindOutStream, KindInStream, KindDuplexStream:
		return true
	}
	return false
}

// Reports whether the procedure's input is a stream
func (k RpcKind) HasInputStream() bool {
	return k == KindInStream || k == KindDuplexStream
}

// Reports whether the procedure's output is a stream
func (k RpcKind) HasOutputStream() bool {
	return k == KindOutStream || k == KindDuplexStream
}

func (k RpcKind) describe() string {
	switch k {
	case KindUnary:
		return "a unary procedure"
	case KindOutStream:
		return "an output stream"
	case KindInStream:
		return "an input stream"
	case KindDuplexStream:
		return "a bidirectional stream"
	}
	return fmt.Sprintf("a %q procedure", string(k))
}

// The data of the `UNIMPLEMENTED` error for a call on a transport that doesn't carry its kind. See
// "Choosing a Transport" in the Arri RPC spec.
type UnsupportedKindData struct {
	// The transport the call was made on
	Transport string  `json:"transport"`
	Kind      RpcKind `json:"kind"`
	// The server's transports that do carry this kind, in its order of preference
	AvailableTransports []string `json:"availableTransports"`
}

// The message of the `UNIMPLEMENTED` error for a call on a transport that doesn't carry its kind.
// Servers and clients in every language use the same wording.
func UnsupportedKindMessage(rpcName string, data UnsupportedKindData) string {
	quoted := make([]string, len(data.AvailableTransports))
	for i, t := range data.AvailableTransports {
		quoted[i] = fmt.Sprintf("%q", t)
	}
	alternatives := "None of the server's transports carry it."
	if len(quoted) > 0 {
		alternatives = fmt.Sprintf("It's available over %s.", joinWithAnd(quoted))
	}
	return fmt.Sprintf("%q is %s, which the server doesn't serve over %q. %s", rpcName, data.Kind.describe(), data.Transport, alternatives)
}

func joinWithAnd(items []string) string {
	if len(items) <= 2 {
		return strings.Join(items, " and ")
	}
	return strings.Join(items[:len(items)-1], ", ") + " and " + items[len(items)-1]
}
