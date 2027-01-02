use std::{fmt, sync::Arc};

use arri::rpc::{ErrorCode, InvalidHeaderError};

/// Any error a call can fail with: one the server sent, or one of the client error codes
/// ([`ErrorCode::Cancelled`], [`ErrorCode::ConnectionError`], [`ErrorCode::InvalidResponse`],
/// [`ErrorCode::StreamClosed`]).
///
/// Cloning is cheap. Every party waiting on a failed call gets the same error.
#[derive(Clone)]
pub struct ArriClientError {
    /// Codes this client doesn't know are [`ErrorCode::Unknown`]
    pub code: ErrorCode,
    pub message: String,
    /// The specific error (e.g. `USER_NOT_FOUND`), if the server sent one
    pub error_type: Option<String>,
    pub data: Option<serde_json::Value>,
    /// HTTP: the status of the response the error came from
    pub http_status: Option<u16>,
    /// HTTP: the raw body of a response that wasn't an Arri error body
    pub response_body: Option<String>,
    /// The underlying error (e.g. from reqwest), also available through
    /// [`std::error::Error::source`]
    pub cause: Option<Arc<dyn std::error::Error + Send + Sync>>,
}

impl ArriClientError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
            error_type: None,
            data: None,
            http_status: None,
            response_body: None,
            cause: None,
        }
    }

    pub fn with_data(mut self, data: serde_json::Value) -> Self {
        self.data = Some(data);
        self
    }

    pub fn with_cause(mut self, cause: impl std::error::Error + Send + Sync + 'static) -> Self {
        self.cause = Some(Arc::new(cause));
        self
    }

    /// `CANCELLED`, with the reason the call was cancelled for
    pub fn cancelled(reason: Option<&str>) -> Self {
        Self::new(
            ErrorCode::Cancelled,
            reason.unwrap_or("call was cancelled"),
        )
    }

    /// What sending input fails with after the input stream was ended
    pub fn send_after_end() -> Self {
        Self::new(ErrorCode::StreamClosed, "send() was called after end()")
    }

    /// Reads an Arri error body (`{"code": ..., "message": ...}`). `None` if `body` isn't one.
    pub fn from_body(body: &[u8], http_status: Option<u16>) -> Option<Self> {
        if body.is_empty() {
            return None;
        }
        let serde_json::Value::Object(mut parsed) =
            serde_json::from_slice::<serde_json::Value>(body).ok()?
        else {
            return None;
        };
        let Some(serde_json::Value::String(raw_code)) = parsed.remove("code") else {
            return None;
        };
        let code = ErrorCode::from_wire(&raw_code);
        // a code this client doesn't know is UNKNOWN, but the message keeps what the server sent
        let message = match parsed.remove("message") {
            Some(serde_json::Value::String(message)) => message,
            _ => raw_code,
        };
        let error_type = match parsed.remove("type") {
            Some(serde_json::Value::String(error_type)) => Some(error_type),
            _ => None,
        };
        Some(Self {
            code,
            message,
            error_type,
            data: parsed.remove("data"),
            http_status,
            response_body: None,
            cause: None,
        })
    }
}

/// See "HTTP Status Codes to Error Codes" in the HTTP binding spec. Used when an error response
/// didn't come from an Arri server (e.g. a proxy's 502 page).
pub fn error_code_from_http_status(status: u16) -> ErrorCode {
    match status {
        400 => ErrorCode::BadRequest,
        401 => ErrorCode::Unauthenticated,
        403 => ErrorCode::PermissionDenied,
        404 => ErrorCode::NotFound,
        406 => ErrorCode::NotAcceptable,
        408 => ErrorCode::Timeout,
        409 => ErrorCode::Conflict,
        412 => ErrorCode::FailedPrecondition,
        413 => ErrorCode::MessageTooLarge,
        415 => ErrorCode::UnsupportedContentType,
        429 => ErrorCode::RateLimited,
        501 => ErrorCode::Unimplemented,
        502 | 503 => ErrorCode::Unavailable,
        504 => ErrorCode::Timeout,
        _ => ErrorCode::Unknown,
    }
}

impl fmt::Debug for ArriClientError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let mut s = f.debug_struct("ArriClientError");
        s.field("code", &self.code).field("message", &self.message);
        if let Some(error_type) = &self.error_type {
            s.field("error_type", error_type);
        }
        if let Some(data) = &self.data {
            s.field("data", data);
        }
        if let Some(status) = &self.http_status {
            s.field("http_status", status);
        }
        if let Some(body) = &self.response_body {
            s.field("response_body", body);
        }
        if let Some(cause) = &self.cause {
            s.field("cause", cause);
        }
        s.finish()
    }
}

impl fmt::Display for ArriClientError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "[{}] {}", self.code, self.message)
    }
}

impl std::error::Error for ArriClientError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        self.cause
            .as_deref()
            .map(|cause| cause as &(dyn std::error::Error + 'static))
    }
}

/// Two errors are equal when they carry the same information. The cause isn't compared.
impl PartialEq for ArriClientError {
    fn eq(&self, other: &Self) -> bool {
        self.code == other.code
            && self.message == other.message
            && self.error_type == other.error_type
            && self.data == other.data
            && self.http_status == other.http_status
            && self.response_body == other.response_body
    }
}

/// A header that breaks Arri's header rules, e.g. in a headers function: `BAD_REQUEST`, since
/// the call can't be sent
impl From<InvalidHeaderError> for ArriClientError {
    fn from(err: InvalidHeaderError) -> Self {
        ArriClientError::new(ErrorCode::BadRequest, err.message.clone()).with_cause(err)
    }
}

/// A dispatcher can't work with what it was given, e.g. it has no address
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DispatcherSetupError {
    pub message: String,
}

impl DispatcherSetupError {
    pub fn new(message: impl Into<String>) -> Self {
        Self {
            message: message.into(),
        }
    }
}

impl fmt::Display for DispatcherSetupError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for DispatcherSetupError {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_error_bodies() {
        let err = ArriClientError::from_body(
            br#"{"code":"NOT_FOUND","message":"Book not found","type":"BOOK_NOT_FOUND","data":{"bookId":"1"}}"#,
            Some(404),
        )
        .unwrap();
        assert_eq!(err.code, ErrorCode::NotFound);
        assert_eq!(err.message, "Book not found");
        assert_eq!(err.error_type.as_deref(), Some("BOOK_NOT_FOUND"));
        assert_eq!(err.data, Some(serde_json::json!({"bookId": "1"})));
        assert_eq!(err.http_status, Some(404));

        let unknown = ArriClientError::from_body(br#"{"code":"MY_CODE"}"#, None).unwrap();
        assert_eq!(unknown.code, ErrorCode::Unknown);
        assert_eq!(unknown.message, "MY_CODE");

        assert!(ArriClientError::from_body(b"", None).is_none());
        assert!(ArriClientError::from_body(b"<html>", None).is_none());
        assert!(ArriClientError::from_body(br#"{"code":1}"#, None).is_none());
        assert!(ArriClientError::from_body(br#"[]"#, None).is_none());
    }

    #[test]
    fn maps_http_statuses() {
        assert_eq!(error_code_from_http_status(502), ErrorCode::Unavailable);
        assert_eq!(error_code_from_http_status(504), ErrorCode::Timeout);
        assert_eq!(error_code_from_http_status(418), ErrorCode::Unknown);
    }
}
