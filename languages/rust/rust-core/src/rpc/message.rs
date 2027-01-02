use std::fmt;

use super::headers::{
    Headers, is_binding_header, is_valid_head_byte, is_valid_header_key, is_valid_header_value,
    trim_header_value,
};

/// The version of the wire protocol. Only the major version is sent over the wire.
pub const PROTOCOL_VERSION: &str = "0";

/// The start of the first line of every message
pub const PROTOCOL_PREFIX: &str = "ARRIRPC/0";

/// The content type used whenever a message doesn't explicitly specify one
pub const DEFAULT_CONTENT_TYPE: &str = "application/json";

/// The longest a request id may be
pub const MAX_REQ_ID_LENGTH: usize = 128;

/// Rpc names starting with this prefix (in any case) are reserved for procedures the spec defines,
/// such as `arri.describe`
pub const RESERVED_RPC_NAME_PREFIX: &str = "arri.";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum MessageType {
    Invocation,
    Ok,
    Error,
    StreamStart,
    StreamData,
    StreamEnd,
    Cancel,
    ConnectionStart,
    Heartbeat,
    GoAway,
}

impl MessageType {
    pub const ALL: [MessageType; 10] = [
        MessageType::Invocation,
        MessageType::Ok,
        MessageType::Error,
        MessageType::StreamStart,
        MessageType::StreamData,
        MessageType::StreamEnd,
        MessageType::Cancel,
        MessageType::ConnectionStart,
        MessageType::Heartbeat,
        MessageType::GoAway,
    ];

    pub const fn as_str(self) -> &'static str {
        match self {
            MessageType::Invocation => "INVOCATION",
            MessageType::Ok => "OK",
            MessageType::Error => "ERROR",
            MessageType::StreamStart => "STREAM_START",
            MessageType::StreamData => "STREAM_DATA",
            MessageType::StreamEnd => "STREAM_END",
            MessageType::Cancel => "CANCEL",
            MessageType::ConnectionStart => "CONNECTION_START",
            MessageType::Heartbeat => "HEARTBEAT",
            MessageType::GoAway => "GOAWAY",
        }
    }

    pub fn parse(input: &str) -> Option<MessageType> {
        MessageType::ALL.into_iter().find(|t| t.as_str() == input)
    }

    /// Whether clients send this message type
    pub const fn is_client_type(self) -> bool {
        matches!(
            self,
            MessageType::Invocation
                | MessageType::StreamStart
                | MessageType::StreamData
                | MessageType::StreamEnd
                | MessageType::Cancel
        )
    }

    /// Whether servers send this message type
    pub const fn is_server_type(self) -> bool {
        !matches!(self, MessageType::Invocation | MessageType::Cancel)
    }
}

impl fmt::Display for MessageType {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// Starts a call. (Client → Server)
///
/// When the procedure's input is a stream, this message has no body.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct InvocationMessage {
    pub rpc_name: String,
    pub req_id: String,
    /// The content type of the body. `None` means `application/json`.
    pub content_type: Option<String>,
    /// The content type the client wants to receive (HTTP `Accept` syntax). `None` means the
    /// server responds using `content_type`.
    pub accept: Option<String>,
    pub client_version: Option<String>,
    /// The id of the last stream item the client received. Used to resume an output stream.
    pub last_msg_id: Option<String>,
    pub headers: Headers,
    /// `None` when the message has no body. An empty body is the same as no body.
    pub body: Option<Vec<u8>>,
}

/// The result of a call whose output is not a stream. Terminates the call. (Server → Client)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct OkMessage {
    pub req_id: String,
    pub content_type: Option<String>,
    pub headers: Headers,
    pub body: Option<Vec<u8>>,
}

/// The call failed. Terminates the call. Without a `req_id` this is a connection-level error.
/// (Server → Client)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ErrorMessage {
    pub req_id: Option<String>,
    pub content_type: Option<String>,
    pub headers: Headers,
    pub body: Option<Vec<u8>>,
}

/// Starts a stream. (Both directions)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct StreamStartMessage {
    pub req_id: String,
    /// The content type of every later STREAM_DATA with the same `req_id` from the same party
    pub content_type: Option<String>,
    pub headers: Headers,
}

/// A single stream item. (Both directions)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct StreamDataMessage {
    pub req_id: String,
    pub msg_id: Option<String>,
    pub body: Option<Vec<u8>>,
}

/// Ends a stream. From the client: it's done sending input. From the server: the call is complete.
/// (Both directions)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct StreamEndMessage {
    pub req_id: String,
    pub reason: Option<String>,
}

/// The client is abandoning the call. Terminates the call. (Client → Server)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CancelMessage {
    pub req_id: String,
    pub reason: Option<String>,
}

/// Sent once when a connection is established. (Server → Client)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ConnectionStartMessage {
    /// How often (in milliseconds) the server sends HEARTBEAT messages. `None` if it doesn't.
    pub heartbeat_interval_ms: Option<u64>,
}

/// Keeps the connection alive. (Server → Client)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct HeartbeatMessage {
    pub heartbeat_interval_ms: Option<u64>,
}

/// The server is going away. Clients stop starting new calls on the connection, let in-flight calls
/// finish, and then reconnect. (Server → Client)
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct GoAwayMessage {
    pub reason: Option<String>,
}

/// Any Arri message
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Message {
    Invocation(InvocationMessage),
    Ok(OkMessage),
    Error(ErrorMessage),
    StreamStart(StreamStartMessage),
    StreamData(StreamDataMessage),
    StreamEnd(StreamEndMessage),
    Cancel(CancelMessage),
    ConnectionStart(ConnectionStartMessage),
    Heartbeat(HeartbeatMessage),
    GoAway(GoAwayMessage),
}

/// A message a client sends
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ClientMessage {
    Invocation(InvocationMessage),
    StreamStart(StreamStartMessage),
    StreamData(StreamDataMessage),
    StreamEnd(StreamEndMessage),
    Cancel(CancelMessage),
}

/// A message a server sends
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ServerMessage {
    Ok(OkMessage),
    Error(ErrorMessage),
    StreamStart(StreamStartMessage),
    StreamData(StreamDataMessage),
    StreamEnd(StreamEndMessage),
    ConnectionStart(ConnectionStartMessage),
    Heartbeat(HeartbeatMessage),
    GoAway(GoAwayMessage),
}

impl Message {
    pub fn message_type(&self) -> MessageType {
        match self {
            Message::Invocation(_) => MessageType::Invocation,
            Message::Ok(_) => MessageType::Ok,
            Message::Error(_) => MessageType::Error,
            Message::StreamStart(_) => MessageType::StreamStart,
            Message::StreamData(_) => MessageType::StreamData,
            Message::StreamEnd(_) => MessageType::StreamEnd,
            Message::Cancel(_) => MessageType::Cancel,
            Message::ConnectionStart(_) => MessageType::ConnectionStart,
            Message::Heartbeat(_) => MessageType::Heartbeat,
            Message::GoAway(_) => MessageType::GoAway,
        }
    }

    /// The message's request id. `None` for connection-level messages (CONNECTION_START,
    /// HEARTBEAT, GOAWAY, and ERROR without one).
    pub fn req_id(&self) -> Option<&str> {
        match self {
            Message::Invocation(m) => Some(&m.req_id),
            Message::Ok(m) => Some(&m.req_id),
            Message::Error(m) => m.req_id.as_deref(),
            Message::StreamStart(m) => Some(&m.req_id),
            Message::StreamData(m) => Some(&m.req_id),
            Message::StreamEnd(m) => Some(&m.req_id),
            Message::Cancel(m) => Some(&m.req_id),
            Message::ConnectionStart(_) | Message::Heartbeat(_) | Message::GoAway(_) => None,
        }
    }

    /// Encodes the message in the canonical Arri message format
    pub fn encode(&self) -> Result<Vec<u8>, MessageEncodingError> {
        let mut output = Vec::new();
        self.encode_into(&mut output)?;
        Ok(output)
    }

    /// Appends the canonical encoding to `output`. On error `output` is left unchanged.
    pub fn encode_into(&self, output: &mut Vec<u8>) -> Result<(), MessageEncodingError> {
        encode_into(MessageRef::from(self), output)
    }
}

impl From<ClientMessage> for Message {
    fn from(msg: ClientMessage) -> Self {
        match msg {
            ClientMessage::Invocation(m) => Message::Invocation(m),
            ClientMessage::StreamStart(m) => Message::StreamStart(m),
            ClientMessage::StreamData(m) => Message::StreamData(m),
            ClientMessage::StreamEnd(m) => Message::StreamEnd(m),
            ClientMessage::Cancel(m) => Message::Cancel(m),
        }
    }
}

impl From<ServerMessage> for Message {
    fn from(msg: ServerMessage) -> Self {
        match msg {
            ServerMessage::Ok(m) => Message::Ok(m),
            ServerMessage::Error(m) => Message::Error(m),
            ServerMessage::StreamStart(m) => Message::StreamStart(m),
            ServerMessage::StreamData(m) => Message::StreamData(m),
            ServerMessage::StreamEnd(m) => Message::StreamEnd(m),
            ServerMessage::ConnectionStart(m) => Message::ConnectionStart(m),
            ServerMessage::Heartbeat(m) => Message::Heartbeat(m),
            ServerMessage::GoAway(m) => Message::GoAway(m),
        }
    }
}

impl TryFrom<Message> for ClientMessage {
    type Error = Message;
    fn try_from(msg: Message) -> Result<Self, Message> {
        Ok(match msg {
            Message::Invocation(m) => ClientMessage::Invocation(m),
            Message::StreamStart(m) => ClientMessage::StreamStart(m),
            Message::StreamData(m) => ClientMessage::StreamData(m),
            Message::StreamEnd(m) => ClientMessage::StreamEnd(m),
            Message::Cancel(m) => ClientMessage::Cancel(m),
            other => return Err(other),
        })
    }
}

impl TryFrom<Message> for ServerMessage {
    type Error = Message;
    fn try_from(msg: Message) -> Result<Self, Message> {
        Ok(match msg {
            Message::Ok(m) => ServerMessage::Ok(m),
            Message::Error(m) => ServerMessage::Error(m),
            Message::StreamStart(m) => ServerMessage::StreamStart(m),
            Message::StreamData(m) => ServerMessage::StreamData(m),
            Message::StreamEnd(m) => ServerMessage::StreamEnd(m),
            Message::ConnectionStart(m) => ServerMessage::ConnectionStart(m),
            Message::Heartbeat(m) => ServerMessage::Heartbeat(m),
            Message::GoAway(m) => ServerMessage::GoAway(m),
            other => return Err(other),
        })
    }
}

impl ClientMessage {
    /// Encodes the message in the canonical Arri message format
    pub fn encode(&self) -> Result<Vec<u8>, MessageEncodingError> {
        let mut output = Vec::new();
        self.encode_into(&mut output)?;
        Ok(output)
    }

    /// Appends the canonical encoding to `output`. On error `output` is left unchanged.
    pub fn encode_into(&self, output: &mut Vec<u8>) -> Result<(), MessageEncodingError> {
        encode_into(MessageRef::from(self), output)
    }
}

impl ServerMessage {
    /// Encodes the message in the canonical Arri message format
    pub fn encode(&self) -> Result<Vec<u8>, MessageEncodingError> {
        let mut output = Vec::new();
        self.encode_into(&mut output)?;
        Ok(output)
    }

    /// Appends the canonical encoding to `output`. On error `output` is left unchanged.
    pub fn encode_into(&self, output: &mut Vec<u8>) -> Result<(), MessageEncodingError> {
        encode_into(MessageRef::from(self), output)
    }
}

/// A borrowed message, so every message enum shares one encoder without cloning bodies
#[derive(Clone, Copy)]
enum MessageRef<'a> {
    Invocation(&'a InvocationMessage),
    Ok(&'a OkMessage),
    Error(&'a ErrorMessage),
    StreamStart(&'a StreamStartMessage),
    StreamData(&'a StreamDataMessage),
    StreamEnd(&'a StreamEndMessage),
    Cancel(&'a CancelMessage),
    ConnectionStart(&'a ConnectionStartMessage),
    Heartbeat(&'a HeartbeatMessage),
    GoAway(&'a GoAwayMessage),
}

impl MessageRef<'_> {
    fn message_type(self) -> MessageType {
        match self {
            MessageRef::Invocation(_) => MessageType::Invocation,
            MessageRef::Ok(_) => MessageType::Ok,
            MessageRef::Error(_) => MessageType::Error,
            MessageRef::StreamStart(_) => MessageType::StreamStart,
            MessageRef::StreamData(_) => MessageType::StreamData,
            MessageRef::StreamEnd(_) => MessageType::StreamEnd,
            MessageRef::Cancel(_) => MessageType::Cancel,
            MessageRef::ConnectionStart(_) => MessageType::ConnectionStart,
            MessageRef::Heartbeat(_) => MessageType::Heartbeat,
            MessageRef::GoAway(_) => MessageType::GoAway,
        }
    }
}

impl<'a> From<&'a Message> for MessageRef<'a> {
    fn from(msg: &'a Message) -> Self {
        match msg {
            Message::Invocation(m) => MessageRef::Invocation(m),
            Message::Ok(m) => MessageRef::Ok(m),
            Message::Error(m) => MessageRef::Error(m),
            Message::StreamStart(m) => MessageRef::StreamStart(m),
            Message::StreamData(m) => MessageRef::StreamData(m),
            Message::StreamEnd(m) => MessageRef::StreamEnd(m),
            Message::Cancel(m) => MessageRef::Cancel(m),
            Message::ConnectionStart(m) => MessageRef::ConnectionStart(m),
            Message::Heartbeat(m) => MessageRef::Heartbeat(m),
            Message::GoAway(m) => MessageRef::GoAway(m),
        }
    }
}

impl<'a> From<&'a ClientMessage> for MessageRef<'a> {
    fn from(msg: &'a ClientMessage) -> Self {
        match msg {
            ClientMessage::Invocation(m) => MessageRef::Invocation(m),
            ClientMessage::StreamStart(m) => MessageRef::StreamStart(m),
            ClientMessage::StreamData(m) => MessageRef::StreamData(m),
            ClientMessage::StreamEnd(m) => MessageRef::StreamEnd(m),
            ClientMessage::Cancel(m) => MessageRef::Cancel(m),
        }
    }
}

impl<'a> From<&'a ServerMessage> for MessageRef<'a> {
    fn from(msg: &'a ServerMessage) -> Self {
        match msg {
            ServerMessage::Ok(m) => MessageRef::Ok(m),
            ServerMessage::Error(m) => MessageRef::Error(m),
            ServerMessage::StreamStart(m) => MessageRef::StreamStart(m),
            ServerMessage::StreamData(m) => MessageRef::StreamData(m),
            ServerMessage::StreamEnd(m) => MessageRef::StreamEnd(m),
            ServerMessage::ConnectionStart(m) => MessageRef::ConnectionStart(m),
            ServerMessage::Heartbeat(m) => MessageRef::Heartbeat(m),
            ServerMessage::GoAway(m) => MessageRef::GoAway(m),
        }
    }
}

/// Appends the canonical encoding to `output`. On error `output` is left unchanged.
fn encode_into(msg: MessageRef<'_>, output: &mut Vec<u8>) -> Result<(), MessageEncodingError> {
    let start = output.len();
    let result = encode(msg, output);
    if result.is_err() {
        output.truncate(start);
    }
    result
}

/// Whether `value` is a valid request id: 1-128 visible ASCII characters (0x21-0x7E)
#[inline]
pub fn is_valid_req_id(value: &str) -> bool {
    value.len() <= MAX_REQ_ID_LENGTH && is_visible_ascii(value)
}

/// Whether `value` is a valid rpc name: non-empty visible ASCII
#[inline]
pub fn is_valid_rpc_name(value: &str) -> bool {
    is_visible_ascii(value)
}

/// Whether `value` starts with [`RESERVED_RPC_NAME_PREFIX`], in any case
pub fn is_reserved_rpc_name(value: &str) -> bool {
    value.len() >= RESERVED_RPC_NAME_PREFIX.len()
        && value.as_bytes()[..RESERVED_RPC_NAME_PREFIX.len()]
            .eq_ignore_ascii_case(RESERVED_RPC_NAME_PREFIX.as_bytes())
}

#[inline]
fn is_visible_ascii(value: &str) -> bool {
    !value.is_empty() && value.bytes().all(|b| (0x21..=0x7e).contains(&b))
}

/// A message couldn't be encoded because its rpc name or a reserved header value is invalid
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MessageEncodingError {
    pub message: String,
}

impl fmt::Display for MessageEncodingError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for MessageEncodingError {}

fn encode(msg: MessageRef<'_>, output: &mut Vec<u8>) -> Result<(), MessageEncodingError> {
    let fail = |message: String| Err(MessageEncodingError { message });
    output.extend_from_slice(PROTOCOL_PREFIX.as_bytes());
    output.push(b' ');
    output.extend_from_slice(msg.message_type().as_str().as_bytes());
    if let MessageRef::Invocation(m) = msg {
        if !is_valid_rpc_name(&m.rpc_name) {
            return fail(format!(
                "Invalid rpc name {:?}. Rpc names must be non-empty visible ASCII characters.",
                m.rpc_name
            ));
        }
        output.push(b' ');
        output.extend_from_slice(m.rpc_name.as_bytes());
    }
    output.push(b'\n');

    fn header(
        output: &mut Vec<u8>,
        key: &str,
        value: Option<&str>,
    ) -> Result<(), MessageEncodingError> {
        let Some(value) = value else { return Ok(()) };
        let value = trim_header_value(value);
        if value.is_empty() {
            return Ok(());
        }
        if key == "req-id" && !is_valid_req_id(value) {
            return Err(MessageEncodingError {
                message: format!(
                    "Invalid req-id {value:?}. Request ids must be 1-{MAX_REQ_ID_LENGTH} visible ASCII characters."
                ),
            });
        }
        if !is_valid_header_value(value) {
            return Err(MessageEncodingError {
                message: format!(
                    "Invalid value for header {key:?}. Header values may only contain printable ASCII characters and tabs."
                ),
            });
        }
        output.extend_from_slice(key.as_bytes());
        output.extend_from_slice(b": ");
        output.extend_from_slice(value.as_bytes());
        output.push(b'\n');
        Ok(())
    }
    fn custom(output: &mut Vec<u8>, headers: &Headers) {
        for (key, value) in headers {
            output.extend_from_slice(key.as_bytes());
            output.extend_from_slice(b": ");
            output.extend_from_slice(value.as_bytes());
            output.push(b'\n');
        }
    }
    fn require_req_id(msg: MessageRef<'_>, req_id: &str) -> Result<(), MessageEncodingError> {
        if req_id.is_empty() {
            return Err(MessageEncodingError {
                message: format!("{} messages require a req-id.", msg.message_type()),
            });
        }
        Ok(())
    }
    let interval = |value: Option<u64>| value.map(|v| v.to_string());

    let body: Option<&[u8]> = match msg {
        MessageRef::Invocation(m) => {
            require_req_id(msg, &m.req_id)?;
            header(output, "req-id", Some(&m.req_id))?;
            header(output, "content-type", m.content_type.as_deref())?;
            header(output, "accept", m.accept.as_deref())?;
            header(output, "client-version", m.client_version.as_deref())?;
            header(output, "last-msg-id", m.last_msg_id.as_deref())?;
            custom(output, &m.headers);
            m.body.as_deref()
        }
        MessageRef::Ok(m) => {
            require_req_id(msg, &m.req_id)?;
            header(output, "req-id", Some(&m.req_id))?;
            header(output, "content-type", m.content_type.as_deref())?;
            custom(output, &m.headers);
            m.body.as_deref()
        }
        MessageRef::Error(m) => {
            header(output, "req-id", m.req_id.as_deref())?;
            header(output, "content-type", m.content_type.as_deref())?;
            custom(output, &m.headers);
            m.body.as_deref()
        }
        MessageRef::StreamStart(m) => {
            require_req_id(msg, &m.req_id)?;
            header(output, "req-id", Some(&m.req_id))?;
            header(output, "content-type", m.content_type.as_deref())?;
            custom(output, &m.headers);
            None
        }
        MessageRef::StreamData(m) => {
            require_req_id(msg, &m.req_id)?;
            header(output, "req-id", Some(&m.req_id))?;
            header(output, "msg-id", m.msg_id.as_deref())?;
            m.body.as_deref()
        }
        MessageRef::StreamEnd(m) => {
            require_req_id(msg, &m.req_id)?;
            header(output, "req-id", Some(&m.req_id))?;
            header(output, "reason", m.reason.as_deref())?;
            None
        }
        MessageRef::Cancel(m) => {
            require_req_id(msg, &m.req_id)?;
            header(output, "req-id", Some(&m.req_id))?;
            header(output, "reason", m.reason.as_deref())?;
            None
        }
        MessageRef::ConnectionStart(m) => {
            header(
                output,
                "heartbeat-interval",
                interval(m.heartbeat_interval_ms).as_deref(),
            )?;
            None
        }
        MessageRef::Heartbeat(m) => {
            header(
                output,
                "heartbeat-interval",
                interval(m.heartbeat_interval_ms).as_deref(),
            )?;
            None
        }
        MessageRef::GoAway(m) => {
            header(output, "reason", m.reason.as_deref())?;
            None
        }
    };
    output.push(b'\n');
    if let Some(body) = body {
        output.extend_from_slice(body);
    }
    Ok(())
}

/// A message failed to parse
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParseError {
    pub message: String,
    /// The message's `req-id`, when it could still be found, so the receiver can respond with an
    /// ERROR for that call instead of leaving it hanging
    pub req_id: Option<String>,
}

impl fmt::Display for ParseError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for ParseError {}

// indexes of the reserved headers, in the order of RESERVED_HEADERS
const REQ_ID: usize = 0;
const CONTENT_TYPE: usize = 1;
const ACCEPT: usize = 2;
const CLIENT_VERSION: usize = 3;
const MSG_ID: usize = 4;
const LAST_MSG_ID: usize = 5;
const HEARTBEAT_INTERVAL: usize = 6;
const REASON: usize = 7;

#[inline]
fn reserved_index(lowercase_key: &str) -> Option<usize> {
    Some(match lowercase_key {
        "req-id" => REQ_ID,
        "content-type" => CONTENT_TYPE,
        "accept" => ACCEPT,
        "client-version" => CLIENT_VERSION,
        "msg-id" => MSG_ID,
        "last-msg-id" => LAST_MSG_ID,
        "heartbeat-interval" => HEARTBEAT_INTERVAL,
        "reason" => REASON,
        _ => return None,
    })
}

/// Parses a message in the Arri message format.
///
/// Reserved headers that don't apply to the message type are ignored, so that newer senders can
/// add headers without breaking older receivers. Unknown headers become custom headers on message
/// types that have them, and are ignored otherwise.
pub fn parse_message(input: &[u8]) -> Result<Message, ParseError> {
    let Some(head_end) = find_head_end(input) else {
        return Err(ParseError {
            message: "Invalid message. Missing empty line after headers.".to_string(),
            req_id: recover_req_id(input),
        });
    };
    if let Some(i) = input[..head_end]
        .iter()
        .position(|&b| b != b'\n' && !is_valid_head_byte(b))
    {
        return Err(ParseError {
            message: format!(
                "Invalid message. Head contains a non-ASCII or control character at byte {i}."
            ),
            req_id: recover_req_id(&input[..head_end]),
        });
    }
    // checked above: the head is ASCII
    let head = std::str::from_utf8(&input[..head_end]).unwrap_or_default();
    let body = input
        .get(head_end + 2..)
        .filter(|b| !b.is_empty())
        .map(<[u8]>::to_vec);

    let (first_line, rest) = head.split_once('\n').unwrap_or((head, ""));
    let mut reserved: [Option<&str>; 8] = [None; 8];
    let mut custom = Headers::new();
    let mut header_err: Option<String> = None;
    // the head never ends with "\n" (that would have been the end of the head), so every line in
    // rest is a header line
    if !rest.is_empty() {
        for line in rest.split('\n') {
            let Some(sep) = line.find(':').filter(|&sep| sep > 0) else {
                header_err.get_or_insert_with(|| format!("Invalid header line {line:?}."));
                continue;
            };
            let raw_key = &line[..sep];
            if !is_valid_header_key(raw_key) {
                header_err.get_or_insert_with(|| format!("Invalid header key {raw_key:?}."));
                continue;
            }
            let key = raw_key.to_ascii_lowercase();
            let value = trim_header_value(&line[sep + 1..]);
            if let Some(index) = reserved_index(&key) {
                if reserved[index].is_some() {
                    header_err.get_or_insert_with(|| format!("Duplicate header {key:?}."));
                } else {
                    reserved[index] = Some(value);
                }
            } else if !is_binding_header(&key) {
                if custom.contains(&key) {
                    header_err.get_or_insert_with(|| format!("Duplicate header {key:?}."));
                } else {
                    // the key and value were validated when the head was scanned
                    custom.push_validated(key, value.to_string());
                }
            }
        }
    }

    let req_id = match reserved[REQ_ID] {
        Some(value) if !is_valid_req_id(value) => {
            return Err(ParseError {
                message: format!(
                    "Invalid req-id {value:?}. Request ids must be 1-{MAX_REQ_ID_LENGTH} visible ASCII characters."
                ),
                req_id: None,
            });
        }
        value => value.map(str::to_string),
    };
    let fail = |message: String| {
        Err(ParseError {
            message,
            req_id: req_id.clone(),
        })
    };
    if let Some(message) = header_err {
        return fail(message);
    }

    let parts: Vec<&str> = first_line.split(' ').collect();
    let Some(version) = parts[0].strip_prefix("ARRIRPC/") else {
        return fail(r#"Invalid message. Expected first line to start with "ARRIRPC/"."#.to_string());
    };
    if version != PROTOCOL_VERSION {
        return fail(format!(
            "Unsupported protocol version {version:?}. Expected {PROTOCOL_VERSION:?}."
        ));
    }
    let raw_type = parts.get(1).copied().unwrap_or("");
    let Some(msg_type) = MessageType::parse(raw_type) else {
        return fail(format!("Unsupported message type {raw_type:?}."));
    };
    let mut rpc_name = String::new();
    if msg_type == MessageType::Invocation {
        if parts.len() != 3 || parts[2].is_empty() {
            return fail("Invalid INVOCATION message. Expected exactly one rpc name.".to_string());
        }
        rpc_name = parts[2].to_string();
    } else if parts.len() != 2 {
        return fail(format!(
            "Invalid {msg_type} message. Unexpected content in first line."
        ));
    }

    let mut heartbeat_interval_ms = None;
    if let Some(raw) = reserved[HEARTBEAT_INTERVAL] {
        match raw.parse::<u64>() {
            Ok(value) if !raw.is_empty() && raw.bytes().all(|b| b.is_ascii_digit()) => {
                heartbeat_interval_ms = Some(value)
            }
            _ => {
                return fail(format!(
                    "Invalid heartbeat-interval {raw:?}. Expected a non-negative integer."
                ));
            }
        }
    }

    let opt = |index: usize| {
        reserved[index]
            .filter(|value| !value.is_empty())
            .map(str::to_string)
    };
    match msg_type {
        MessageType::Error => {
            return Ok(Message::Error(ErrorMessage {
                req_id,
                content_type: opt(CONTENT_TYPE),
                headers: custom,
                body,
            }));
        }
        MessageType::ConnectionStart => {
            return Ok(Message::ConnectionStart(ConnectionStartMessage {
                heartbeat_interval_ms,
            }));
        }
        MessageType::Heartbeat => {
            return Ok(Message::Heartbeat(HeartbeatMessage {
                heartbeat_interval_ms,
            }));
        }
        MessageType::GoAway => {
            return Ok(Message::GoAway(GoAwayMessage {
                reason: opt(REASON),
            }));
        }
        _ => {}
    }
    let Some(req_id) = req_id.clone() else {
        return fail(format!("{msg_type} messages require a req-id."));
    };
    Ok(match msg_type {
        MessageType::Invocation => Message::Invocation(InvocationMessage {
            rpc_name,
            req_id,
            content_type: opt(CONTENT_TYPE),
            accept: opt(ACCEPT),
            client_version: opt(CLIENT_VERSION),
            last_msg_id: opt(LAST_MSG_ID),
            headers: custom,
            body,
        }),
        MessageType::Ok => Message::Ok(OkMessage {
            req_id,
            content_type: opt(CONTENT_TYPE),
            headers: custom,
            body,
        }),
        MessageType::StreamStart => Message::StreamStart(StreamStartMessage {
            req_id,
            content_type: opt(CONTENT_TYPE),
            headers: custom,
        }),
        MessageType::StreamData => Message::StreamData(StreamDataMessage {
            req_id,
            msg_id: opt(MSG_ID),
            body,
        }),
        MessageType::StreamEnd => Message::StreamEnd(StreamEndMessage {
            req_id,
            reason: opt(REASON),
        }),
        MessageType::Cancel => Message::Cancel(CancelMessage {
            req_id,
            reason: opt(REASON),
        }),
        // handled above
        MessageType::Error
        | MessageType::ConnectionStart
        | MessageType::Heartbeat
        | MessageType::GoAway => unreachable!(),
    })
}

/// Parses a message sent by a client. Fails if it's a message type only servers send.
pub fn parse_client_message(input: &[u8]) -> Result<ClientMessage, ParseError> {
    let msg = parse_message(input)?;
    ClientMessage::try_from(msg).map_err(|msg| ParseError {
        message: format!("{} cannot be sent by a client.", msg.message_type()),
        req_id: msg.req_id().map(str::to_string),
    })
}

/// Parses a message sent by a server. Fails if it's a message type only clients send.
pub fn parse_server_message(input: &[u8]) -> Result<ServerMessage, ParseError> {
    let msg = parse_message(input)?;
    ServerMessage::try_from(msg).map_err(|msg| ParseError {
        message: format!("{} cannot be sent by a server.", msg.message_type()),
        req_id: msg.req_id().map(str::to_string),
    })
}

#[inline]
fn find_head_end(input: &[u8]) -> Option<usize> {
    input.windows(2).position(|w| w == b"\n\n")
}

/// Looks for a valid req-id line, so that a message that fails to parse can still be reported for
/// the right call
fn recover_req_id(input: &[u8]) -> Option<String> {
    const PREFIX: &[u8] = b"req-id:";
    for line in input.split(|&b| b == b'\n') {
        if line.len() <= PREFIX.len() || !line[..PREFIX.len()].eq_ignore_ascii_case(PREFIX) {
            continue;
        }
        if !line.iter().all(|&b| is_valid_head_byte(b)) {
            continue;
        }
        let value = trim_header_value(std::str::from_utf8(&line[PREFIX.len()..]).ok()?);
        return is_valid_req_id(value).then(|| value.to_string());
    }
    None
}
