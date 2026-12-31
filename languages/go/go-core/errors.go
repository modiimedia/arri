package arri

// A broad category of error. Generic code (retry logic, middleware, etc) can act on the code without
// needing to understand the specific error `type`.
//
// Receivers must treat codes they don't recognize as [CodeUnknown].
type ErrorCode string

// Raised by Arri itself when a message or call cannot be processed.
const (
	// A malformed message, broken framing, a message sent in the wrong direction, a duplicate
	// req-id, or an unsupported protocol version
	CodeProtocolError ErrorCode = "PROTOCOL_ERROR"
	// No procedure exists with the requested rpc name
	CodeProcedureNotFound ErrorCode = "PROCEDURE_NOT_FOUND"
	// The input failed to decode or failed validation. `data` describes the failures.
	CodeInvalidInput ErrorCode = "INVALID_INPUT"
	// The input's content type is unknown or unsupported
	CodeUnsupportedContentType ErrorCode = "UNSUPPORTED_CONTENT_TYPE"
	// The server cannot produce the content type the client accepts
	CodeNotAcceptable ErrorCode = "NOT_ACCEPTABLE"
	// The message exceeds the maximum allowed size
	CodeMessageTooLarge ErrorCode = "MESSAGE_TOO_LARGE"
	// The server's own output failed to encode or failed validation
	CodeOutputEncodingError ErrorCode = "OUTPUT_ENCODING_ERROR"
)

// General purpose error codes. Intended for use by applications, but Arri may also raise them.
const (
	CodeBadRequest         ErrorCode = "BAD_REQUEST"
	CodeUnauthenticated    ErrorCode = "UNAUTHENTICATED"
	CodePermissionDenied   ErrorCode = "PERMISSION_DENIED"
	CodeNotFound           ErrorCode = "NOT_FOUND"
	CodeConflict           ErrorCode = "CONFLICT"
	CodeFailedPrecondition ErrorCode = "FAILED_PRECONDITION"
	CodeRateLimited        ErrorCode = "RATE_LIMITED"
	CodeInternal           ErrorCode = "INTERNAL"
	CodeUnimplemented      ErrorCode = "UNIMPLEMENTED"
	CodeUnavailable        ErrorCode = "UNAVAILABLE"
	CodeTimeout            ErrorCode = "TIMEOUT"
	CodeUnknown            ErrorCode = "UNKNOWN"
)

// Created by clients for failures that happen on the client side. They are never sent over the wire.
const (
	// The call was cancelled by the client
	CodeCancelled ErrorCode = "CANCELLED"
	// The connection failed or was lost
	CodeConnectionError ErrorCode = "CONNECTION_ERROR"
	// The server's response could not be decoded
	CodeInvalidResponse ErrorCode = "INVALID_RESPONSE"
	// Input was sent after the input stream was ended, or after the server finished the call
	CodeStreamClosed ErrorCode = "STREAM_CLOSED"
)

// Codes raised by Arri itself
var ArriErrorCodes = []ErrorCode{
	CodeProtocolError,
	CodeProcedureNotFound,
	CodeInvalidInput,
	CodeUnsupportedContentType,
	CodeNotAcceptable,
	CodeMessageTooLarge,
	CodeOutputEncodingError,
}

// Codes intended for applications
var GeneralErrorCodes = []ErrorCode{
	CodeBadRequest,
	CodeUnauthenticated,
	CodePermissionDenied,
	CodeNotFound,
	CodeConflict,
	CodeFailedPrecondition,
	CodeRateLimited,
	CodeInternal,
	CodeUnimplemented,
	CodeUnavailable,
	CodeTimeout,
	CodeUnknown,
}

// Codes that only clients create
var ClientErrorCodes = []ErrorCode{
	CodeCancelled,
	CodeConnectionError,
	CodeInvalidResponse,
	CodeStreamClosed,
}

// Reports whether input is one of the error codes the spec defines
func IsErrorCode(input string) bool {
	for _, codes := range [][]ErrorCode{ArriErrorCodes, GeneralErrorCodes, ClientErrorCodes} {
		for _, code := range codes {
			if string(code) == input {
				return true
			}
		}
	}
	return false
}

// Reports whether code indicates a transient failure. By default clients may retry calls that fail
// with these codes.
//
// This only means the failure is transient. Whether it is safe to retry a call also depends on
// whether the procedure is idempotent.
func IsRetryableErrorCode(code ErrorCode) bool {
	switch code {
	case CodeUnavailable, CodeTimeout, CodeRateLimited, CodeConnectionError:
		return true
	}
	return false
}
