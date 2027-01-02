//! What Arri RPC servers and clients share: the message format, headers, procedure kinds and error
//! codes. See the [Arri RPC spec](https://github.com/modiimedia/arri/blob/master/specifications/arri_rpc.md).
//!
//! ```
//! use arri::rpc::{Headers, InvocationMessage, Message, parse_message};
//!
//! let msg = Message::Invocation(InvocationMessage {
//!     rpc_name: "users.getUser".to_string(),
//!     req_id: "1".to_string(),
//!     headers: Headers::from_pairs([("authorization", "Bearer abc123")]).unwrap(),
//!     body: Some(br#"{"id":"12345"}"#.to_vec()),
//!     ..Default::default()
//! });
//! let bytes = msg.encode().unwrap();
//! assert_eq!(
//!     bytes,
//!     b"ARRIRPC/0 INVOCATION users.getUser\nreq-id: 1\nauthorization: Bearer abc123\n\n{\"id\":\"12345\"}"
//! );
//! assert_eq!(parse_message(&bytes).unwrap(), msg);
//! ```

mod error_code;
mod headers;
mod kind;
mod message;

pub use error_code::ErrorCode;
pub use headers::{
    BINDING_HEADER_PREFIX, Headers, InvalidHeaderError, RESERVED_HEADERS, is_binding_header,
    is_reserved_header, is_valid_header_key, is_valid_header_value, trim_header_value,
};
pub use kind::{RpcKind, UnsupportedKindData, unsupported_kind_message};
pub use message::{
    CancelMessage, ClientMessage, ConnectionStartMessage, DEFAULT_CONTENT_TYPE, ErrorMessage,
    GoAwayMessage, HeartbeatMessage, InvocationMessage, MAX_REQ_ID_LENGTH, Message,
    MessageEncodingError, MessageType, OkMessage, PROTOCOL_PREFIX, PROTOCOL_VERSION, ParseError,
    RESERVED_RPC_NAME_PREFIX, ServerMessage, StreamDataMessage, StreamEndMessage,
    StreamStartMessage, is_reserved_rpc_name, is_valid_req_id, is_valid_rpc_name, parse_client_message,
    parse_message, parse_server_message,
};
