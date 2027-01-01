//! The WebSocket transport. See the WebSocket binding spec (`specifications/arri_rpc_ws.md`).

use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

use arri::rpc::{
    parse_server_message, CancelMessage, ClientMessage, ErrorCode, Headers, InvocationMessage,
    RpcKind, ServerMessage, StreamDataMessage, StreamEndMessage, StreamStartMessage,
    DEFAULT_CONTENT_TYPE, PROTOCOL_VERSION,
};
use futures::{channel::mpsc, future::BoxFuture, FutureExt, SinkExt, StreamExt};
use futures_timer::Delay;
use tokio_tungstenite::tungstenite::{
    self,
    client::IntoClientRequest,
    protocol::{frame::coding::CloseCode, CloseFrame},
    Message as WsMessage,
};

use crate::{
    dispatcher::{
        response_queue, spawn, CallHandle, CallRequest, CallResponse, DispatchedCall,
        DispatcherSetup, ResponseQueue, RpcDispatcher,
    },
    errors::{error_code_from_http_status, ArriClientError, DispatcherSetupError},
    timers::{IdleTimer, DEFAULT_IDLE_TIMEOUT, MISSED_HEARTBEATS_BEFORE_DEAD},
};

/// Where servers accept WebSocket upgrades unless the app definition says otherwise
pub const DEFAULT_WEBSOCKET_PATH: &str = "/arri/ws";

/// The WebSocket subprotocol for this protocol version
pub fn websocket_subprotocol() -> String {
    format!("arrirpc.{PROTOCOL_VERSION}")
}

/// Sends calls over WebSockets as described in the WebSocket binding spec. Every call shares one
/// socket, opened on the first call and closed once it has had no calls for its idle timeout.
/// After a GOAWAY, new calls open a new socket while calls in progress finish on the old one.
///
/// Custom headers are sent with each call's INVOCATION, not on the upgrade request.
pub struct WsDispatcher {
    name: String,
    options_url: Option<String>,
    /// `None`: not set
    options_idle_timeout: Option<Option<Duration>>,
    state: Mutex<WsState>,
}

struct WsState {
    url: Option<String>,
    is_set_up: bool,
    idle_timeout: Option<Duration>,
    current: Option<Arc<Socket>>,
    sockets: Vec<Arc<Socket>>,
}

impl Default for WsDispatcher {
    fn default() -> Self {
        Self::new()
    }
}

impl WsDispatcher {
    pub fn new() -> Self {
        Self {
            name: "ws".to_string(),
            options_url: None,
            options_idle_timeout: None,
            state: Mutex::new(WsState {
                url: None,
                is_set_up: false,
                idle_timeout: Some(DEFAULT_IDLE_TIMEOUT),
                current: None,
                sockets: Vec::new(),
            }),
        }
    }

    /// The full URL of the server's WebSocket endpoint, e.g. `wss://api.example.com/arri/ws`.
    /// Defaults to the client's base URL with a `ws://` or `wss://` scheme, plus the app
    /// definition's `transports.ws.path` (`/arri/ws` if it has none). Required when the
    /// dispatcher is used on its own.
    pub fn url(mut self, url: impl Into<String>) -> Self {
        let url = url.into();
        self.options_url = Some(url.clone());
        self.lock().url = Some(url);
        self
    }

    /// Name of the transport, matching the server's WebSocket adapter. Defaults to `ws`.
    pub fn name(mut self, name: impl Into<String>) -> Self {
        self.name = name.into();
        self
    }

    /// How long the socket stays open with no calls in progress. Defaults to the client's idle
    /// timeout, or 60 seconds. `None` keeps it open until [`RpcDispatcher::close`].
    pub fn idle_timeout(mut self, idle_timeout: impl Into<Option<Duration>>) -> Self {
        let idle_timeout = idle_timeout.into();
        self.options_idle_timeout = Some(idle_timeout);
        self.lock().idle_timeout = idle_timeout;
        self
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, WsState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn socket(&self) -> Result<Arc<Socket>, ArriClientError> {
        let mut state = self.lock();
        if let Some(current) = &state.current {
            if current.is_usable() {
                return Ok(current.clone());
            }
        }
        let Some(url) = state.url.clone() else {
            return Err(ArriClientError::new(
                ErrorCode::ConnectionError,
                format!(
                    "The {} transport needs a url. Pass one, or pass the dispatcher to a client that has a base url.",
                    self.name
                ),
            ));
        };
        state.sockets.retain(|s| !s.is_closed());
        let socket = Socket::open(url, state.idle_timeout);
        state.sockets.push(socket.clone());
        state.current = Some(socket.clone());
        Ok(socket)
    }
}

impl RpcDispatcher for WsDispatcher {
    fn transport(&self) -> &str {
        &self.name
    }

    fn setup(&self, setup: &DispatcherSetup<'_>) -> Result<(), DispatcherSetupError> {
        let url = match &self.options_url {
            Some(url) => Some(url.clone()),
            None => setup.base_url.map(|base| {
                let base = base.trim_end_matches('/');
                let base = if let Some(rest) = strip_prefix_ignore_case(base, "https://") {
                    format!("wss://{rest}")
                } else if let Some(rest) = strip_prefix_ignore_case(base, "http://") {
                    format!("ws://{rest}")
                } else {
                    base.to_string()
                };
                let path = setup
                    .entry
                    .and_then(|e| e.setting_str("path"))
                    .unwrap_or(DEFAULT_WEBSOCKET_PATH);
                format!("{base}{path}")
            }),
        };
        let Some(url) = url else {
            return Err(DispatcherSetupError::new(format!(
                "The {} transport needs a url, or a base url to derive it from",
                self.name
            )));
        };
        let mut state = self.lock();
        if state.is_set_up {
            if state.url.as_deref() != Some(url.as_str()) {
                return Err(DispatcherSetupError::new(format!(
                    "This {} dispatcher is already set up for {}, so it can't also be used for {url}. Give each client its own dispatcher.",
                    self.name,
                    state.url.as_deref().unwrap_or("")
                )));
            }
            return Ok(());
        }
        state.is_set_up = true;
        state.url = Some(url);
        if self.options_idle_timeout.is_none() {
            state.idle_timeout = setup.idle_timeout;
        }
        Ok(())
    }

    fn dispatch(&self, request: CallRequest) -> DispatchedCall {
        let socket = match self.socket() {
            Ok(socket) => socket,
            Err(err) => return DispatchedCall::failed(err),
        };
        let req_id = socket.allocate_req_id();
        let (queue, receiver) = response_queue();
        socket.track(&req_id, queue.clone());
        let kind = request.kind;
        let call = Arc::new(WsCall {
            socket: socket.clone(),
            req_id: req_id.clone(),
            rpc_name: request.rpc_name.clone(),
            kind,
            queue,
            is_ended: AtomicBool::new(false),
        });
        // a failure is recorded in the call's queue
        let _ = call.send_message(ClientMessage::Invocation(InvocationMessage {
            rpc_name: request.rpc_name,
            req_id: req_id.clone(),
            content_type: request.content_type.clone(),
            accept: request.accept,
            client_version: request.client_version,
            last_msg_id: request.last_msg_id,
            headers: request.headers,
            body: if kind.has_input_stream() {
                None
            } else {
                request.body
            },
        }));
        if kind.has_input_stream() {
            let _ = call.send_message(ClientMessage::StreamStart(StreamStartMessage {
                req_id,
                content_type: Some(
                    request
                        .content_type
                        .unwrap_or_else(|| DEFAULT_CONTENT_TYPE.to_string()),
                ),
                headers: Headers::new(),
            }));
        }
        DispatchedCall::new(receiver, call)
    }

    fn close(&self) -> BoxFuture<'static, ()> {
        let sockets: Vec<_> = {
            let mut state = self.lock();
            state.current = None;
            std::mem::take(&mut state.sockets)
        };
        for socket in sockets {
            for call in socket.calls() {
                call.fail(ArriClientError::cancelled(Some("dispatcher closed")));
            }
            socket.close(CloseCode::Normal, "client closed the connection");
        }
        futures::future::ready(()).boxed()
    }
}

fn strip_prefix_ignore_case<'a>(value: &'a str, prefix: &str) -> Option<&'a str> {
    (value.len() >= prefix.len() && value[..prefix.len()].eq_ignore_ascii_case(prefix))
        .then(|| &value[prefix.len()..])
}

struct WsCall {
    socket: Arc<Socket>,
    req_id: String,
    rpc_name: String,
    kind: RpcKind,
    queue: ResponseQueue,
    is_ended: AtomicBool,
}

impl WsCall {
    /// Hands the message to the socket. If the socket is gone the call fails.
    fn send_message(&self, msg: ClientMessage) -> Result<(), ArriClientError> {
        let result = self.socket.send(&msg);
        if let Err(err) = &result {
            self.queue.fail(err.clone());
        }
        result
    }

    fn send_input(&self, msg: ClientMessage) -> BoxFuture<'static, Result<(), ArriClientError>> {
        let result = if !self.kind.has_input_stream() {
            Err(ArriClientError::new(
                ErrorCode::BadRequest,
                format!("{:?} does not take a stream of inputs", self.rpc_name),
            ))
        } else if !self.queue.is_open() {
            Err(self.queue.call_over_error())
        } else {
            self.send_message(msg)
        };
        futures::future::ready(result).boxed()
    }
}

impl CallHandle for WsCall {
    fn send(&self, body: Vec<u8>) -> BoxFuture<'static, Result<(), ArriClientError>> {
        if self.is_ended.load(Ordering::Acquire) {
            return futures::future::ready(Err(ArriClientError::send_after_end())).boxed();
        }
        self.send_input(ClientMessage::StreamData(StreamDataMessage {
            req_id: self.req_id.clone(),
            msg_id: None,
            body: Some(body).filter(|b| !b.is_empty()),
        }))
    }

    fn end(&self) -> BoxFuture<'static, Result<(), ArriClientError>> {
        if self.is_ended.swap(true, Ordering::AcqRel) {
            return futures::future::ready(Ok(())).boxed();
        }
        self.send_input(ClientMessage::StreamEnd(StreamEndMessage {
            req_id: self.req_id.clone(),
            reason: None,
        }))
    }

    fn cancel(&self, reason: Option<&str>) {
        if !self.queue.is_open() {
            return;
        }
        self.queue.fail(ArriClientError::cancelled(reason));
        self.socket.release(&self.req_id);
        if !self.socket.is_closed() {
            let _ = self.socket.send(&ClientMessage::Cancel(CancelMessage {
                req_id: self.req_id.clone(),
                reason: reason.map(str::to_string),
            }));
        }
    }
}

enum Outgoing {
    Frame(Vec<u8>),
    Close(CloseCode, String),
}

/// One WebSocket and the calls on it
struct Socket {
    outgoing: mpsc::UnboundedSender<Outgoing>,
    state: Mutex<SocketState>,
    next_req_id: AtomicU64,
    idle_timer: IdleTimer,
}

struct SocketState {
    calls: HashMap<String, ResponseQueue>,
    is_going_away: bool,
    is_closed: bool,
    /// A connection-level ERROR that was the last message received. If the socket closes right
    /// after one, the server rejected the connection, and its calls fail with that error.
    rejection: Option<ArriClientError>,
}

impl Socket {
    fn open(url: String, idle_timeout: Option<Duration>) -> Arc<Socket> {
        let (outgoing, outgoing_rx) = mpsc::unbounded();
        let socket = Arc::new(Socket {
            outgoing,
            state: Mutex::new(SocketState {
                calls: HashMap::new(),
                is_going_away: false,
                is_closed: false,
                rejection: None,
            }),
            next_req_id: AtomicU64::new(1),
            idle_timer: IdleTimer::new(idle_timeout),
        });
        spawn(run_socket(socket.clone(), url, outgoing_rx));
        socket
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, SocketState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn is_usable(&self) -> bool {
        let state = self.lock();
        !state.is_closed && !state.is_going_away
    }

    fn is_closed(&self) -> bool {
        self.lock().is_closed
    }

    fn calls(&self) -> Vec<ResponseQueue> {
        self.lock().calls.values().cloned().collect()
    }

    fn allocate_req_id(&self) -> String {
        self.next_req_id.fetch_add(1, Ordering::Relaxed).to_string()
    }

    /// A call has started on this socket
    fn track(&self, req_id: &str, queue: ResponseQueue) {
        self.lock().calls.insert(req_id.to_string(), queue);
        self.idle_timer.stop();
    }

    /// Queues a message. Messages are sent in the order this is called, once the socket is open.
    fn send(&self, msg: &ClientMessage) -> Result<(), ArriClientError> {
        if self.is_closed() {
            return Err(ArriClientError::new(
                ErrorCode::ConnectionError,
                "WebSocket is closed",
            ));
        }
        let frame = msg.encode().map_err(|err| {
            ArriClientError::new(ErrorCode::BadRequest, err.message.clone()).with_cause(err)
        })?;
        self.outgoing
            .unbounded_send(Outgoing::Frame(frame))
            .map_err(|_| ArriClientError::new(ErrorCode::ConnectionError, "WebSocket is closed"))
    }

    /// The call is over. Closes the socket if it's draining after a GOAWAY, and otherwise starts
    /// the idle timeout once no calls are left.
    fn release(self: &Arc<Self>, req_id: &str) {
        let is_going_away = {
            let mut state = self.lock();
            if state.calls.remove(req_id).is_none() || !state.calls.is_empty() {
                return;
            }
            state.is_going_away
        };
        if is_going_away {
            self.close(CloseCode::Normal, "client closed the connection");
        } else {
            let weak = Arc::downgrade(self);
            self.idle_timer.start(move |idle_for| {
                if let Some(socket) = weak.upgrade() {
                    socket.close(
                        CloseCode::Normal,
                        &format!("no calls for {}ms", idle_for.as_millis()),
                    );
                }
            });
        }
    }

    fn close(&self, code: CloseCode, reason: &str) {
        if self.is_closed() {
            return;
        }
        let _ = self
            .outgoing
            .unbounded_send(Outgoing::Close(code, reason.to_string()));
        self.handle_closed(ArriClientError::new(ErrorCode::ConnectionError, reason));
    }

    fn handle_closed(&self, error: ArriClientError) {
        let calls = {
            let mut state = self.lock();
            if state.is_closed {
                return;
            }
            state.is_closed = true;
            std::mem::take(&mut state.calls)
        };
        self.idle_timer.stop();
        self.outgoing.close_channel();
        for call in calls.values() {
            call.fail(error.clone());
        }
    }

    /// Handles one message from the server. Returns the heartbeat interval if it announced one.
    fn handle_message(self: &Arc<Self>, data: &[u8]) -> Option<u64> {
        let msg = match parse_server_message(data) {
            Ok(msg) => msg,
            // The server sent something unreadable. Its call (if we can tell) can't continue.
            Err(err) => {
                if let Some(req_id) = err.req_id {
                    self.finish(
                        &req_id,
                        Some(ArriClientError::new(ErrorCode::InvalidResponse, err.message)),
                    );
                }
                return None;
            }
        };
        self.lock().rejection = match &msg {
            ServerMessage::Error(error) if error.req_id.is_none() => Some(error_from_message(error)),
            _ => None,
        };
        match msg {
            ServerMessage::GoAway(_) => {
                let is_idle = {
                    let mut state = self.lock();
                    state.is_going_away = true;
                    state.calls.is_empty()
                };
                if is_idle {
                    self.close(CloseCode::Normal, "client closed the connection");
                }
            }
            ServerMessage::ConnectionStart(start) => return start.heartbeat_interval_ms,
            ServerMessage::Heartbeat(_) => {}
            ServerMessage::Error(error) => {
                // Without a req-id it's about the connection, not a call. If the socket closes
                // next, it's why (see `rejection`)
                if let Some(req_id) = &error.req_id {
                    self.finish(req_id, Some(error_from_message(&error)));
                }
            }
            ServerMessage::Ok(ok) => {
                let req_id = ok.req_id.clone();
                if let Some(call) = self.lock().calls.get(&req_id) {
                    call.push(CallResponse::Ok(ok));
                }
                self.finish(&req_id, None);
            }
            ServerMessage::StreamStart(start) => {
                if let Some(call) = self.lock().calls.get(&start.req_id) {
                    call.push(CallResponse::StreamStart(start));
                }
            }
            ServerMessage::StreamData(data) => {
                if let Some(call) = self.lock().calls.get(&data.req_id) {
                    call.push(CallResponse::StreamData(data));
                }
            }
            ServerMessage::StreamEnd(end) => self.finish(&end.req_id, None),
        }
        None
    }

    fn finish(self: &Arc<Self>, req_id: &str, error: Option<ArriClientError>) {
        let Some(call) = self.lock().calls.get(req_id).cloned() else {
            return;
        };
        match error {
            Some(error) => call.fail(error),
            None => call.end(),
        }
        self.release(req_id);
    }
}

fn error_from_message(msg: &arri::rpc::ErrorMessage) -> ArriClientError {
    ArriClientError::from_body(msg.body.as_deref().unwrap_or_default(), None).unwrap_or_else(|| {
        ArriClientError::new(
            ErrorCode::InvalidResponse,
            "received an invalid ERROR message",
        )
    })
}

/// Owns the WebSocket: connects, writes queued messages, reads messages, and watches heartbeats
async fn run_socket(
    socket: Arc<Socket>,
    url: String,
    mut outgoing: mpsc::UnboundedReceiver<Outgoing>,
) {
    let connected = match connect(&url).await {
        Ok(connected) => connected,
        Err(err) => return socket.handle_closed(err),
    };
    let (mut sink, mut stream) = connected.split();
    let mut silent_limit: Option<Duration> = None;
    let mut watchdog: Option<Delay> = None;
    let close_error = loop {
        tokio::select! {
            out = outgoing.next() => match out {
                Some(Outgoing::Frame(frame)) => {
                    if let Err(err) = sink.send(WsMessage::Binary(frame.into())).await {
                        break ArriClientError::new(ErrorCode::ConnectionError, err.to_string()).with_cause(err);
                    }
                }
                Some(Outgoing::Close(code, reason)) => {
                    let _ = sink
                        .send(WsMessage::Close(Some(CloseFrame { code, reason: reason.clone().into() })))
                        .await;
                    break ArriClientError::new(ErrorCode::ConnectionError, reason);
                }
                // the socket was closed locally
                None => {
                    let _ = sink.close().await;
                    break ArriClientError::new(ErrorCode::ConnectionError, "WebSocket is closed");
                }
            },
            incoming = stream.next() => {
                if let (Some(watchdog), Some(limit)) = (&mut watchdog, silent_limit) {
                    watchdog.reset(limit);
                }
                let data = match incoming {
                    Some(Ok(WsMessage::Binary(data))) => data.to_vec(),
                    Some(Ok(WsMessage::Text(text))) => text.as_bytes().to_vec(),
                    Some(Ok(WsMessage::Close(frame))) => {
                        break closed_error(&socket, frame.as_ref());
                    }
                    Some(Ok(_)) => continue,
                    Some(Err(err)) => {
                        break socket.lock().rejection.clone().unwrap_or_else(|| {
                            ArriClientError::new(ErrorCode::ConnectionError, format!("WebSocket failed: {err}")).with_cause(err)
                        });
                    }
                    None => break closed_error(&socket, None),
                };
                if let Some(interval) = socket.handle_message(&data).filter(|&ms| ms > 0) {
                    let limit = Duration::from_millis(interval * MISSED_HEARTBEATS_BEFORE_DEAD as u64);
                    silent_limit = Some(limit);
                    watchdog = Some(Delay::new(limit));
                }
            },
            _ = async { watchdog.as_mut().unwrap().await }, if watchdog.is_some() => {
                let limit = silent_limit.unwrap_or_default().as_millis();
                let reason = format!(
                    "nothing received for {limit}ms, more than {MISSED_HEARTBEATS_BEFORE_DEAD} heartbeat intervals"
                );
                let _ = sink
                    .send(WsMessage::Close(Some(CloseFrame { code: CloseCode::Normal, reason: reason.clone().into() })))
                    .await;
                break ArriClientError::new(ErrorCode::ConnectionError, reason);
            },
        }
    };
    socket.handle_closed(close_error);
}

fn closed_error(socket: &Socket, frame: Option<&CloseFrame>) -> ArriClientError {
    if let Some(rejection) = socket.lock().rejection.clone() {
        return rejection;
    }
    let code: u16 = frame.map(|f| f.code.into()).unwrap_or(1005);
    let reason = frame.map(|f| f.reason.to_string()).unwrap_or_default();
    let suffix = if reason.is_empty() {
        String::new()
    } else {
        format!(": {reason}")
    };
    ArriClientError::new(
        ErrorCode::ConnectionError,
        format!("WebSocket closed (code {code}){suffix}"),
    )
    .with_data(serde_json::json!({ "closeCode": code, "closeReason": reason }))
}

type WsStream = tokio_tungstenite::WebSocketStream<
    tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
>;

async fn connect(url: &str) -> Result<WsStream, ArriClientError> {
    let mut request = url.into_client_request().map_err(|err| {
        ArriClientError::new(
            ErrorCode::ConnectionError,
            format!("invalid WebSocket url {url:?}: {err}"),
        )
        .with_cause(err)
    })?;
    request.headers_mut().insert(
        "sec-websocket-protocol",
        websocket_subprotocol()
            .parse()
            .expect("the subprotocol is a valid header value"),
    );
    match tokio_tungstenite::connect_async_with_config(request, None, true).await {
        Ok((stream, _)) => Ok(stream),
        // the server rejected the upgrade. Its status says why
        Err(tungstenite::Error::Http(response)) => {
            let status = response.status().as_u16();
            let body = response.body().as_deref().unwrap_or_default();
            let mut err = ArriClientError::from_body(body, Some(status)).unwrap_or_else(|| {
                ArriClientError::new(
                    error_code_from_http_status(status),
                    format!("WebSocket upgrade failed with status {status}"),
                )
            });
            err.http_status = Some(status);
            Err(err)
        }
        Err(err) => Err(ArriClientError::new(
            ErrorCode::ConnectionError,
            format!("WebSocket closed before it opened: {err}"),
        )
        .with_cause(err)),
    }
}
