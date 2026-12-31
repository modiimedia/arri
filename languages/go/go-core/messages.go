// Package arri holds what Arri RPC servers and clients share: the message format, headers,
// procedure kinds and error codes. See the Arri RPC spec in /specifications/arri_rpc.md.
package arri

import (
	"bytes"
	"fmt"
	"strconv"
	"strings"
)

// The version of the wire protocol. It's versioned independently from the app definition schema.
//
// Only the major version is sent over the wire. Optional features should be signaled through headers.
const ProtocolVersion = "0"

// The start of the first line of every message
const ProtocolPrefix = "ARRIRPC/" + ProtocolVersion

// The content type used whenever a message does not explicitly specify one
const DefaultContentType = "application/json"

// The longest a request id may be
const MaxReqIdLength = 128

// Rpc names starting with this prefix (in any case) are reserved for procedures defined by the spec,
// such as `arri.describe`. Applications cannot register them.
const ReservedRpcNamePrefix = "arri."

type MessageType string

const (
	TypeInvocation      MessageType = "INVOCATION"
	TypeOk              MessageType = "OK"
	TypeError           MessageType = "ERROR"
	TypeStreamStart     MessageType = "STREAM_START"
	TypeStreamData      MessageType = "STREAM_DATA"
	TypeStreamEnd       MessageType = "STREAM_END"
	TypeCancel          MessageType = "CANCEL"
	TypeConnectionStart MessageType = "CONNECTION_START"
	TypeHeartbeat       MessageType = "HEARTBEAT"
	TypeGoAway          MessageType = "GOAWAY"
)

// The message types clients send
var ClientMessageTypes = []MessageType{TypeInvocation, TypeStreamStart, TypeStreamData, TypeStreamEnd, TypeCancel}

// The message types servers send
var ServerMessageTypes = []MessageType{TypeOk, TypeError, TypeStreamStart, TypeStreamData, TypeStreamEnd, TypeConnectionStart, TypeHeartbeat, TypeGoAway}

// An Arri message. One of the *...Message types in this package.
//
// Optional string fields are empty when the message doesn't have them. A body is nil when the
// message has none, and an empty body is the same as no body.
type Message interface {
	Type() MessageType
	isMessage()
}

// A message a client sends: [*InvocationMessage], [*StreamStartMessage], [*StreamDataMessage],
// [*StreamEndMessage] or [*CancelMessage].
type ClientMessage interface {
	Message
	isClientMessage()
}

// A message a server sends: [*OkMessage], [*ErrorMessage], [*StreamStartMessage],
// [*StreamDataMessage], [*StreamEndMessage], [*ConnectionStartMessage], [*HeartbeatMessage] or
// [*GoAwayMessage].
type ServerMessage interface {
	Message
	isServerMessage()
}

// Starts a call. (Client → Server)
//
// When the procedure's input is a stream, this message has no body.
type InvocationMessage struct {
	RpcName string
	ReqId   string
	// The content type of this message's body. Empty means `application/json`.
	ContentType string
	// The content type the client wants to receive. Uses the same syntax as the HTTP `Accept` header.
	// If empty the server responds using ContentType.
	Accept        string
	ClientVersion string
	// The id of the last stream item the client received. Used to resume an output stream.
	LastMsgId string
	Headers   Headers
	Body      []byte
}

// The result of a call whose output is not a stream. Terminates the call. (Server → Client)
type OkMessage struct {
	ReqId string
	// The content type of this message's body. Empty means `application/json`.
	ContentType string
	Headers     Headers
	Body        []byte
}

// The call failed. Can be sent at any point in the call, including mid-stream. Terminates the call.
// Without a ReqId this is a connection-level error. (Server → Client)
type ErrorMessage struct {
	ReqId string
	// The content type of this message's body. Empty means `application/json`.
	ContentType string
	Headers     Headers
	Body        []byte
}

// Starts a stream. (Both directions)
//
//   - Client → Server: sent after INVOCATION when the procedure's input is a stream.
//   - Server → Client: sent before any output STREAM_DATA. Gives transports such as HTTP a point at
//     which to commit the response status and headers.
type StreamStartMessage struct {
	ReqId string
	// The content type of every later STREAM_DATA with the same ReqId from the same party. Empty
	// means `application/json`.
	ContentType string
	Headers     Headers
}

// A single stream item. Its content type is set by the STREAM_START with the same ReqId. (Both directions)
type StreamDataMessage struct {
	ReqId string
	MsgId string
	Body  []byte
}

// Ends a stream. (Both directions)
//
//   - Client → Server: the client is done sending input.
//   - Server → Client: the call is complete. Terminates the call.
type StreamEndMessage struct {
	ReqId  string
	Reason string
}

// The client is abandoning the call. Applies to any in-flight call, not only streams. Terminates the
// call. (Client → Server)
type CancelMessage struct {
	ReqId  string
	Reason string
}

// Sent once when a connection is established. (Server → Client)
type ConnectionStartMessage struct {
	// How often (in milliseconds) the server will send HEARTBEAT messages. Nil if it doesn't.
	HeartbeatIntervalMs *uint64
}

// Keeps the connection alive. (Server → Client)
type HeartbeatMessage struct {
	HeartbeatIntervalMs *uint64
}

// The server is going away. Clients should stop starting new calls on this connection, let in-flight
// calls finish, and then reconnect. (Server → Client)
type GoAwayMessage struct {
	Reason string
}

func (*InvocationMessage) Type() MessageType      { return TypeInvocation }
func (*OkMessage) Type() MessageType              { return TypeOk }
func (*ErrorMessage) Type() MessageType           { return TypeError }
func (*StreamStartMessage) Type() MessageType     { return TypeStreamStart }
func (*StreamDataMessage) Type() MessageType      { return TypeStreamData }
func (*StreamEndMessage) Type() MessageType       { return TypeStreamEnd }
func (*CancelMessage) Type() MessageType          { return TypeCancel }
func (*ConnectionStartMessage) Type() MessageType { return TypeConnectionStart }
func (*HeartbeatMessage) Type() MessageType       { return TypeHeartbeat }
func (*GoAwayMessage) Type() MessageType          { return TypeGoAway }

func (*InvocationMessage) isMessage()      {}
func (*OkMessage) isMessage()              {}
func (*ErrorMessage) isMessage()           {}
func (*StreamStartMessage) isMessage()     {}
func (*StreamDataMessage) isMessage()      {}
func (*StreamEndMessage) isMessage()       {}
func (*CancelMessage) isMessage()          {}
func (*ConnectionStartMessage) isMessage() {}
func (*HeartbeatMessage) isMessage()       {}
func (*GoAwayMessage) isMessage()          {}

func (*InvocationMessage) isClientMessage()  {}
func (*StreamStartMessage) isClientMessage() {}
func (*StreamDataMessage) isClientMessage()  {}
func (*StreamEndMessage) isClientMessage()   {}
func (*CancelMessage) isClientMessage()      {}

func (*OkMessage) isServerMessage()              {}
func (*ErrorMessage) isServerMessage()           {}
func (*StreamStartMessage) isServerMessage()     {}
func (*StreamDataMessage) isServerMessage()      {}
func (*StreamEndMessage) isServerMessage()       {}
func (*ConnectionStartMessage) isServerMessage() {}
func (*HeartbeatMessage) isServerMessage()       {}
func (*GoAwayMessage) isServerMessage()          {}

// Returns the message's request id, or "" for connection-level messages (CONNECTION_START, HEARTBEAT,
// GOAWAY, and ERROR without one).
func ReqIdOf(msg Message) string {
	switch m := msg.(type) {
	case *InvocationMessage:
		return m.ReqId
	case *OkMessage:
		return m.ReqId
	case *ErrorMessage:
		return m.ReqId
	case *StreamStartMessage:
		return m.ReqId
	case *StreamDataMessage:
		return m.ReqId
	case *StreamEndMessage:
		return m.ReqId
	case *CancelMessage:
		return m.ReqId
	}
	return ""
}

// Reports whether value is a valid request id: 1-128 visible ASCII characters (0x21-0x7E).
//
// Request ids are limited to visible ASCII so that they are safe to use as HTTP header values and
// compare identically in every language. The length limit stops clients from making servers store
// arbitrarily large keys for in-flight calls.
func IsValidReqId(value string) bool {
	return len(value) <= MaxReqIdLength && isVisibleAscii(value)
}

// Reports whether value is a valid rpc name: non-empty visible ASCII, without whitespace.
func IsValidRpcName(value string) bool {
	return isVisibleAscii(value)
}

func isVisibleAscii(value string) bool {
	if len(value) == 0 {
		return false
	}
	for i := 0; i < len(value); i++ {
		if value[i] < 0x21 || value[i] > 0x7e {
			return false
		}
	}
	return true
}

// Reports whether value starts with [ReservedRpcNamePrefix], in any case.
func IsReservedRpcName(value string) bool {
	return len(value) >= len(ReservedRpcNamePrefix) && strings.EqualFold(value[:len(ReservedRpcNamePrefix)], ReservedRpcNamePrefix)
}

// The error returned when a message can't be encoded because its rpc name or a reserved header
// value is invalid.
type MessageEncodingError struct {
	Message string
}

func (e *MessageEncodingError) Error() string {
	return e.Message
}

// Encodes a message in the canonical Arri message format.
func EncodeMessage(msg Message) ([]byte, error) {
	return AppendMessage(nil, msg)
}

// Appends the canonical encoding of msg to dst and returns the extended slice. On error dst is
// returned unchanged.
func AppendMessage(dst []byte, msg Message) ([]byte, error) {
	start := len(dst)
	output := dst
	fail := func(message string) ([]byte, error) {
		return dst[:start], &MessageEncodingError{Message: message}
	}
	output = append(output, ProtocolPrefix...)
	output = append(output, ' ')
	output = append(output, msg.Type()...)
	if invocation, ok := msg.(*InvocationMessage); ok {
		if !IsValidRpcName(invocation.RpcName) {
			return fail(fmt.Sprintf("Invalid rpc name %q. Rpc names must be non-empty visible ASCII characters.", invocation.RpcName))
		}
		output = append(output, ' ')
		output = append(output, invocation.RpcName...)
	}
	output = append(output, '\n')

	var headerErr string
	addHeader := func(key string, value string) {
		if value == "" || headerErr != "" {
			return
		}
		value = TrimHeaderValue(value)
		if key == "req-id" && !IsValidReqId(value) {
			headerErr = fmt.Sprintf("Invalid req-id %q. Request ids must be 1-%d visible ASCII characters.", value, MaxReqIdLength)
			return
		}
		if !IsValidHeaderValue(value) {
			headerErr = fmt.Sprintf("Invalid value for header %q. Header values may only contain printable ASCII characters and tabs.", key)
			return
		}
		output = append(output, key...)
		output = append(output, ": "...)
		output = append(output, value...)
		output = append(output, '\n')
	}
	addCustomHeaders := func(headers Headers) {
		for _, entry := range headers.entries {
			output = append(output, entry.key...)
			output = append(output, ": "...)
			output = append(output, entry.value...)
			output = append(output, '\n')
		}
	}
	addInterval := func(interval *uint64) {
		if interval != nil {
			addHeader("heartbeat-interval", strconv.FormatUint(*interval, 10))
		}
	}

	var body []byte
	switch m := msg.(type) {
	case *InvocationMessage:
		addHeader("req-id", m.ReqId)
		addHeader("content-type", m.ContentType)
		addHeader("accept", m.Accept)
		addHeader("client-version", m.ClientVersion)
		addHeader("last-msg-id", m.LastMsgId)
		addCustomHeaders(m.Headers)
		body = m.Body
	case *OkMessage:
		addHeader("req-id", m.ReqId)
		addHeader("content-type", m.ContentType)
		addCustomHeaders(m.Headers)
		body = m.Body
	case *ErrorMessage:
		addHeader("req-id", m.ReqId)
		addHeader("content-type", m.ContentType)
		addCustomHeaders(m.Headers)
		body = m.Body
	case *StreamStartMessage:
		addHeader("req-id", m.ReqId)
		addHeader("content-type", m.ContentType)
		addCustomHeaders(m.Headers)
	case *StreamDataMessage:
		addHeader("req-id", m.ReqId)
		addHeader("msg-id", m.MsgId)
		body = m.Body
	case *StreamEndMessage:
		addHeader("req-id", m.ReqId)
		addHeader("reason", m.Reason)
	case *CancelMessage:
		addHeader("req-id", m.ReqId)
		addHeader("reason", m.Reason)
	case *ConnectionStartMessage:
		addInterval(m.HeartbeatIntervalMs)
	case *HeartbeatMessage:
		addInterval(m.HeartbeatIntervalMs)
	case *GoAwayMessage:
		addHeader("reason", m.Reason)
	default:
		return fail(fmt.Sprintf("Unknown message type %T.", msg))
	}
	if headerErr != "" {
		return fail(headerErr)
	}
	// these messages require a req-id, and a receiver would reject them without one
	switch msg.(type) {
	case *InvocationMessage, *OkMessage, *StreamStartMessage, *StreamDataMessage, *StreamEndMessage, *CancelMessage:
		if ReqIdOf(msg) == "" {
			return fail(fmt.Sprintf("%s messages require a req-id.", msg.Type()))
		}
	}
	output = append(output, '\n')
	output = append(output, body...)
	return output, nil
}

// The error returned when a message fails to parse.
type ParseError struct {
	Message string
	// When a message fails to parse but its `req-id` could still be found, it's included here, so the
	// receiver can respond with an ERROR for that call instead of leaving the call hanging.
	ReqId string
}

func (e *ParseError) Error() string {
	return e.Message
}

// Parses a message in the Arri message format.
//
// The returned body is a sub-slice of input (no copy is made). Copy it if input will be reused.
//
// Reserved headers that don't apply to the message type are ignored, so that newer senders can add
// headers without breaking older receivers. Unknown headers become custom headers on message types
// that have them, and are ignored otherwise.
func ParseMessage(input []byte) (Message, *ParseError) {
	headEnd := bytes.Index(input, []byte("\n\n"))
	if headEnd < 0 {
		return nil, &ParseError{
			Message: "Invalid message. Missing empty line after headers.",
			ReqId:   recoverReqId(input),
		}
	}
	for i := 0; i < headEnd; i++ {
		b := input[i]
		if b != '\n' && !isValidHeadLineByte(b) {
			return nil, &ParseError{
				Message: fmt.Sprintf("Invalid message. Head contains a non-ASCII or control character at byte %d.", i),
				ReqId:   recoverReqId(input[:headEnd]),
			}
		}
	}
	head := string(input[:headEnd])
	var body []byte
	if bodyStart := headEnd + 2; len(input) > bodyStart {
		body = input[bodyStart:]
	}

	firstLine, rest, _ := strings.Cut(head, "\n")
	var reserved [8]string
	var hasReserved [8]bool
	custom := Headers{}
	headerErr := ""
	// the head never ends with "\n" (that would have been the end of the head), so every line in rest
	// is a header line
	for rest != "" {
		var line string
		line, rest, _ = strings.Cut(rest, "\n")
		sep := strings.IndexByte(line, ':')
		switch {
		case sep <= 0:
			if headerErr == "" {
				headerErr = fmt.Sprintf("Invalid header line %q.", line)
			}
		case !IsValidHeaderKey(line[:sep]):
			if headerErr == "" {
				headerErr = fmt.Sprintf("Invalid header key %q.", line[:sep])
			}
		default:
			key := strings.ToLower(line[:sep])
			value := TrimHeaderValue(line[sep+1:])
			if index := reservedHeaderIndex(key); index >= 0 {
				if hasReserved[index] {
					if headerErr == "" {
						headerErr = fmt.Sprintf("Duplicate header %q.", key)
					}
				} else {
					reserved[index] = value
					hasReserved[index] = true
				}
			} else if !IsBindingHeader(key) {
				if custom.indexOf(key) >= 0 {
					if headerErr == "" {
						headerErr = fmt.Sprintf("Duplicate header %q.", key)
					}
				} else {
					// the key and value were validated when the head was scanned
					custom.setValidated(key, value)
				}
			}
		}
	}

	reqId := ""
	if hasReserved[headerReqId] {
		if !IsValidReqId(reserved[headerReqId]) {
			return nil, &ParseError{Message: fmt.Sprintf("Invalid req-id %q. Request ids must be 1-%d visible ASCII characters.", reserved[headerReqId], MaxReqIdLength)}
		}
		reqId = reserved[headerReqId]
	}
	fail := func(message string) (Message, *ParseError) {
		return nil, &ParseError{Message: message, ReqId: reqId}
	}
	if headerErr != "" {
		return fail(headerErr)
	}

	parts := strings.Split(firstLine, " ")
	if !strings.HasPrefix(parts[0], "ARRIRPC/") {
		return fail(`Invalid message. Expected first line to start with "ARRIRPC/".`)
	}
	if parts[0] != ProtocolPrefix {
		return fail(fmt.Sprintf("Unsupported protocol version %q. Expected %q.", parts[0][len("ARRIRPC/"):], ProtocolVersion))
	}
	msgType := ""
	if len(parts) > 1 {
		msgType = parts[1]
	}
	if !isMessageType(msgType) {
		return fail(fmt.Sprintf("Unsupported message type %q.", msgType))
	}
	rpcName := ""
	if MessageType(msgType) == TypeInvocation {
		if len(parts) != 3 || parts[2] == "" {
			return fail("Invalid INVOCATION message. Expected exactly one rpc name.")
		}
		rpcName = parts[2]
	} else if len(parts) != 2 {
		return fail(fmt.Sprintf("Invalid %s message. Unexpected content in first line.", msgType))
	}

	var heartbeatInterval *uint64
	if hasReserved[headerHeartbeatInterval] {
		raw := reserved[headerHeartbeatInterval]
		value, err := strconv.ParseUint(raw, 10, 64)
		if err != nil || !isDigits(raw) {
			return fail(fmt.Sprintf("Invalid heartbeat-interval %q. Expected a non-negative integer.", raw))
		}
		heartbeatInterval = &value
	}

	switch MessageType(msgType) {
	case TypeError:
		return &ErrorMessage{ReqId: reqId, ContentType: reserved[headerContentType], Headers: custom, Body: body}, nil
	case TypeConnectionStart:
		return &ConnectionStartMessage{HeartbeatIntervalMs: heartbeatInterval}, nil
	case TypeHeartbeat:
		return &HeartbeatMessage{HeartbeatIntervalMs: heartbeatInterval}, nil
	case TypeGoAway:
		return &GoAwayMessage{Reason: reserved[headerReason]}, nil
	}

	if reqId == "" {
		return fail(fmt.Sprintf("%s messages require a req-id.", msgType))
	}
	switch MessageType(msgType) {
	case TypeInvocation:
		return &InvocationMessage{
			RpcName:       rpcName,
			ReqId:         reqId,
			ContentType:   reserved[headerContentType],
			Accept:        reserved[headerAccept],
			ClientVersion: reserved[headerClientVersion],
			LastMsgId:     reserved[headerLastMsgId],
			Headers:       custom,
			Body:          body,
		}, nil
	case TypeOk:
		return &OkMessage{ReqId: reqId, ContentType: reserved[headerContentType], Headers: custom, Body: body}, nil
	case TypeStreamStart:
		return &StreamStartMessage{ReqId: reqId, ContentType: reserved[headerContentType], Headers: custom}, nil
	case TypeStreamData:
		return &StreamDataMessage{ReqId: reqId, MsgId: reserved[headerMsgId], Body: body}, nil
	case TypeStreamEnd:
		return &StreamEndMessage{ReqId: reqId, Reason: reserved[headerReason]}, nil
	case TypeCancel:
		return &CancelMessage{ReqId: reqId, Reason: reserved[headerReason]}, nil
	}
	// unreachable: every message type is handled above
	return fail(fmt.Sprintf("Unsupported message type %q.", msgType))
}

// Parses a message sent by a client. Fails if it's a message type only servers send.
func ParseClientMessage(input []byte) (ClientMessage, *ParseError) {
	msg, err := ParseMessage(input)
	if err != nil {
		return nil, err
	}
	clientMsg, ok := msg.(ClientMessage)
	if !ok {
		return nil, &ParseError{Message: fmt.Sprintf("%s cannot be sent by a client.", msg.Type()), ReqId: ReqIdOf(msg)}
	}
	return clientMsg, nil
}

// Parses a message sent by a server. Fails if it's a message type only clients send.
func ParseServerMessage(input []byte) (ServerMessage, *ParseError) {
	msg, err := ParseMessage(input)
	if err != nil {
		return nil, err
	}
	serverMsg, ok := msg.(ServerMessage)
	if !ok {
		return nil, &ParseError{Message: fmt.Sprintf("%s cannot be sent by a server.", msg.Type()), ReqId: ReqIdOf(msg)}
	}
	return serverMsg, nil
}

// indexes into the parser's reserved header arrays, in the order of ReservedHeaders
const (
	headerReqId = iota
	headerContentType
	headerAccept
	headerClientVersion
	headerMsgId
	headerLastMsgId
	headerHeartbeatInterval
	headerReason
)

func reservedHeaderIndex(lowercaseKey string) int {
	switch lowercaseKey {
	case "req-id":
		return headerReqId
	case "content-type":
		return headerContentType
	case "accept":
		return headerAccept
	case "client-version":
		return headerClientVersion
	case "msg-id":
		return headerMsgId
	case "last-msg-id":
		return headerLastMsgId
	case "heartbeat-interval":
		return headerHeartbeatInterval
	case "reason":
		return headerReason
	}
	return -1
}

func isMessageType(value string) bool {
	switch MessageType(value) {
	case TypeInvocation, TypeOk, TypeError, TypeStreamStart, TypeStreamData, TypeStreamEnd, TypeCancel, TypeConnectionStart, TypeHeartbeat, TypeGoAway:
		return true
	}
	return false
}

func isDigits(value string) bool {
	if value == "" {
		return false
	}
	for i := 0; i < len(value); i++ {
		if value[i] < '0' || value[i] > '9' {
			return false
		}
	}
	return true
}

// recoverReqId looks for a valid req-id line in input, so that a message that fails to parse can
// still be reported for the right call.
func recoverReqId(input []byte) string {
	const prefix = "req-id:"
	for len(input) > 0 {
		line := input
		if i := bytes.IndexByte(input, '\n'); i >= 0 {
			line, input = input[:i], input[i+1:]
		} else {
			input = nil
		}
		if len(line) <= len(prefix) || !bytes.EqualFold(line[:len(prefix)], []byte(prefix)) {
			continue
		}
		valid := true
		for _, b := range line {
			if !isValidHeadLineByte(b) {
				valid = false
				break
			}
		}
		if !valid {
			continue
		}
		value := TrimHeaderValue(string(line[len(prefix):]))
		if IsValidReqId(value) {
			return value
		}
		return ""
	}
	return ""
}
