package arri

import (
	"encoding/json"
	"errors"
	"fmt"
)

// An Arri RPC error: what an ERROR message carries.
//
// Code is the broad category from the fixed set the spec defines. Type optionally identifies the
// specific error (e.g. "USER_NOT_FOUND") and, when present, determines the shape of Data.
//
// Cause is never sent to clients. It holds what the error was made from, e.g. the original error a
// handler returned that wasn't an *Error (see [ErrorFrom]), and [errors.Unwrap] returns it.
type Error struct {
	Code    ErrorCode
	Message string
	// Identifies the specific error. Defined by the application.
	Type string
	// Sent to the client. Encoded with encoding/json.
	Data any
	// A stack trace. Only sent when set, which should only happen in development.
	Trace []string
	// What caused this error. Never sent to clients.
	Cause error
}

// NewError creates an error with a code and message.
func NewError(code ErrorCode, message string) *Error {
	return &Error{Code: code, Message: message}
}

// Errorf creates an error with a code and a formatted message.
func Errorf(code ErrorCode, format string, args ...any) *Error {
	return &Error{Code: code, Message: fmt.Sprintf(format, args...)}
}

func (e *Error) Error() string {
	if e.Message == "" {
		return string(e.Code)
	}
	return string(e.Code) + ": " + e.Message
}

func (e *Error) Unwrap() error {
	return e.Cause
}

// The message sent to clients for errors that didn't come from an *Error
const InternalErrorMessage = "internal server error"

// ErrorFrom returns err as an *Error: the first *Error in err's chain (see [errors.As]), or else
// an INTERNAL error with a generic message and err as its Cause, so err's details aren't sent to
// clients. Returns nil for a nil err.
func ErrorFrom(err error) *Error {
	if err == nil {
		return nil
	}
	var arriErr *Error
	if errors.As(err, &arriErr) {
		return arriErr
	}
	return &Error{Code: CodeInternal, Message: InternalErrorMessage, Cause: err}
}

type errorBody struct {
	Code    ErrorCode `json:"code"`
	Message string    `json:"message"`
	Type    string    `json:"type,omitempty"`
	Data    any       `json:"data,omitempty"`
	Trace   []string  `json:"trace,omitempty"`
}

// EncodeBody encodes the error as an ERROR message body (application/json). If Data can't be
// encoded the body is sent without it.
func (e *Error) EncodeBody() []byte {
	body := errorBody{Code: e.Code, Message: e.Message, Type: e.Type, Data: e.Data, Trace: e.Trace}
	result, err := json.Marshal(body)
	if err != nil {
		body.Data = nil
		result, _ = json.Marshal(body)
	}
	return result
}

// ToMessage converts the error to an ERROR message. An empty reqId makes it a connection-level
// error. Errors are always sent as JSON.
func (e *Error) ToMessage(reqId string) *ErrorMessage {
	return &ErrorMessage{ReqId: reqId, ContentType: DefaultContentType, Body: e.EncodeBody()}
}

// DecodeErrorBody decodes an ERROR message body. Unknown codes become [CodeUnknown], as the spec
// requires of receivers.
func DecodeErrorBody(body []byte) (*Error, bool) {
	var raw struct {
		Code    *string         `json:"code"`
		Message *string         `json:"message"`
		Type    string          `json:"type"`
		Data    json.RawMessage `json:"data"`
		Trace   []string        `json:"trace"`
	}
	if err := json.Unmarshal(body, &raw); err != nil || raw.Code == nil || raw.Message == nil {
		return nil, false
	}
	code := ErrorCode(*raw.Code)
	if !IsErrorCode(*raw.Code) {
		code = CodeUnknown
	}
	result := &Error{Code: code, Message: *raw.Message, Type: raw.Type, Trace: raw.Trace}
	if len(raw.Data) > 0 && string(raw.Data) != "null" {
		result.Data = raw.Data
	}
	return result, true
}
