use std::fmt;

/// A broad category of error. Generic code (retry logic, middleware, UI error handling) can act on
/// the code without understanding the specific error `type`. See "Error Codes" in the Arri RPC spec.
///
/// Receivers treat codes they don't recognize as [`ErrorCode::Unknown`] (see
/// [`ErrorCode::from_wire`]).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ErrorCode {
    // raised by Arri itself
    /// A malformed message, broken framing, a message sent in the wrong direction, a duplicate
    /// req-id, or an unsupported protocol version
    ProtocolError,
    /// No procedure exists with the requested rpc name
    ProcedureNotFound,
    /// The input failed to decode or failed validation. `data` describes the failures.
    InvalidInput,
    /// The input's content type is unknown or unsupported
    UnsupportedContentType,
    /// The server cannot produce the content type the client accepts
    NotAcceptable,
    /// The message exceeds the maximum allowed size
    MessageTooLarge,
    /// The server's own output failed to encode or failed validation
    OutputEncodingError,

    // general errors
    BadRequest,
    Unauthenticated,
    PermissionDenied,
    NotFound,
    Conflict,
    FailedPrecondition,
    RateLimited,
    Internal,
    Unimplemented,
    Unavailable,
    Timeout,
    Unknown,

    // client errors. Never sent over the wire.
    /// The call was cancelled by the client
    Cancelled,
    /// The connection failed or was lost
    ConnectionError,
    /// The server's response could not be decoded
    InvalidResponse,
    /// Input was sent after the input stream was ended, or after the server finished the call
    StreamClosed,
}

impl ErrorCode {
    /// Every code, in the order the spec lists them
    pub const ALL: [ErrorCode; 23] = [
        ErrorCode::ProtocolError,
        ErrorCode::ProcedureNotFound,
        ErrorCode::InvalidInput,
        ErrorCode::UnsupportedContentType,
        ErrorCode::NotAcceptable,
        ErrorCode::MessageTooLarge,
        ErrorCode::OutputEncodingError,
        ErrorCode::BadRequest,
        ErrorCode::Unauthenticated,
        ErrorCode::PermissionDenied,
        ErrorCode::NotFound,
        ErrorCode::Conflict,
        ErrorCode::FailedPrecondition,
        ErrorCode::RateLimited,
        ErrorCode::Internal,
        ErrorCode::Unimplemented,
        ErrorCode::Unavailable,
        ErrorCode::Timeout,
        ErrorCode::Unknown,
        ErrorCode::Cancelled,
        ErrorCode::ConnectionError,
        ErrorCode::InvalidResponse,
        ErrorCode::StreamClosed,
    ];

    pub const fn as_str(self) -> &'static str {
        match self {
            ErrorCode::ProtocolError => "PROTOCOL_ERROR",
            ErrorCode::ProcedureNotFound => "PROCEDURE_NOT_FOUND",
            ErrorCode::InvalidInput => "INVALID_INPUT",
            ErrorCode::UnsupportedContentType => "UNSUPPORTED_CONTENT_TYPE",
            ErrorCode::NotAcceptable => "NOT_ACCEPTABLE",
            ErrorCode::MessageTooLarge => "MESSAGE_TOO_LARGE",
            ErrorCode::OutputEncodingError => "OUTPUT_ENCODING_ERROR",
            ErrorCode::BadRequest => "BAD_REQUEST",
            ErrorCode::Unauthenticated => "UNAUTHENTICATED",
            ErrorCode::PermissionDenied => "PERMISSION_DENIED",
            ErrorCode::NotFound => "NOT_FOUND",
            ErrorCode::Conflict => "CONFLICT",
            ErrorCode::FailedPrecondition => "FAILED_PRECONDITION",
            ErrorCode::RateLimited => "RATE_LIMITED",
            ErrorCode::Internal => "INTERNAL",
            ErrorCode::Unimplemented => "UNIMPLEMENTED",
            ErrorCode::Unavailable => "UNAVAILABLE",
            ErrorCode::Timeout => "TIMEOUT",
            ErrorCode::Unknown => "UNKNOWN",
            ErrorCode::Cancelled => "CANCELLED",
            ErrorCode::ConnectionError => "CONNECTION_ERROR",
            ErrorCode::InvalidResponse => "INVALID_RESPONSE",
            ErrorCode::StreamClosed => "STREAM_CLOSED",
        }
    }

    /// The code with this name, if it is one the spec defines
    pub fn parse(input: &str) -> Option<ErrorCode> {
        ErrorCode::ALL.into_iter().find(|code| code.as_str() == input)
    }

    /// Reads a code received over the wire. Codes this implementation doesn't know are
    /// [`ErrorCode::Unknown`], as the spec requires.
    pub fn from_wire(input: &str) -> ErrorCode {
        ErrorCode::parse(input).unwrap_or(ErrorCode::Unknown)
    }

    /// Whether the code is one that only clients create
    pub const fn is_client_code(self) -> bool {
        matches!(
            self,
            ErrorCode::Cancelled
                | ErrorCode::ConnectionError
                | ErrorCode::InvalidResponse
                | ErrorCode::StreamClosed
        )
    }

    /// Whether the code indicates a transient failure, so that calls failing with it may be retried
    /// (if the procedure is idempotent)
    pub const fn is_retryable(self) -> bool {
        matches!(
            self,
            ErrorCode::Unavailable
                | ErrorCode::Timeout
                | ErrorCode::RateLimited
                | ErrorCode::ConnectionError
        )
    }
}

impl fmt::Display for ErrorCode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

#[cfg(test)]
mod tests {
    use super::ErrorCode;

    #[test]
    fn round_trips() {
        for code in ErrorCode::ALL {
            assert_eq!(ErrorCode::parse(code.as_str()), Some(code));
        }
        assert_eq!(ErrorCode::parse("MY_CODE"), None);
        assert_eq!(ErrorCode::from_wire("MY_CODE"), ErrorCode::Unknown);
    }
}
