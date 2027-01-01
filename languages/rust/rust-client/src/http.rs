//! The HTTP transport. See the HTTP binding spec (`specifications/arri_rpc_http.md`).

use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, Mutex, Weak,
    },
    time::Duration,
};

use arri::rpc::{
    is_binding_header, is_reserved_header, ClientMessage, ErrorCode, Headers, OkMessage,
    StreamDataMessage, StreamEndMessage, StreamStartMessage, DEFAULT_CONTENT_TYPE,
};
use futures::{
    channel::oneshot,
    future::{AbortHandle, Abortable, BoxFuture, Either, Shared},
    FutureExt, StreamExt,
};
use futures_timer::Delay;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue};

use crate::{
    dispatcher::{
        response_queue, spawn, CallHandle, CallRequest, CallResponse, DispatchedCall,
        DispatcherSetup, ResponseQueue, RpcDispatcher,
    },
    errors::{error_code_from_http_status, ArriClientError, DispatcherSetupError},
    sse::SseParser,
    timers::{IdleTimer, DEFAULT_IDLE_TIMEOUT, MISSED_HEARTBEATS_BEFORE_DEAD},
};

const CONNECTION_ID_HEADER: &str = "arri-connection-id";
const SEQUENCE_HEADER: &str = "arri-seq";

/// Header names with special meaning in HTTP or in this binding. Custom headers can't use them,
/// and they're never copied from responses into Arri headers.
const PROTECTED_HEADERS: [&str; 14] = [
    "connection",
    "content-encoding",
    "content-length",
    "expect",
    "host",
    "keep-alive",
    "last-event-id",
    "proxy-authenticate",
    "proxy-authorization",
    "proxy-connection",
    "te",
    "trailer",
    "transfer-encoding",
    "upgrade",
];

/// Response headers HTTP itself manages. Not copied into Arri headers either.
const HTTP_MANAGED_RESPONSE_HEADERS: [&str; 5] = [
    "content-type",
    "cache-control",
    "x-accel-buffering",
    "date",
    "vary",
];

type RpcPathFn = Arc<dyn Fn(&str) -> String + Send + Sync>;

/// The HTTP binding's default rpc path: `users.getUser` → `/users/get-user`
pub fn default_rpc_path(rpc_name: &str) -> String {
    let mut path = String::with_capacity(rpc_name.len() + 8);
    for part in rpc_name.split('.') {
        path.push('/');
        let chars: Vec<char> = part.chars().collect();
        for (i, &c) in chars.iter().enumerate() {
            if c.is_ascii_uppercase() {
                let prev = i.checked_sub(1).map(|p| chars[p]);
                let next = chars.get(i + 1);
                let starts_word = match prev {
                    Some(p) if p.is_ascii_lowercase() || p.is_ascii_digit() => true,
                    Some(p) if p.is_ascii_uppercase() => next.is_some_and(|n| n.is_ascii_lowercase()),
                    _ => false,
                };
                if starts_word && !path.ends_with(['/', '-']) {
                    path.push('-');
                }
                path.push(c.to_ascii_lowercase());
            } else if c == '_' || c == ' ' {
                if !path.ends_with(['/', '-']) {
                    path.push('-');
                }
            } else if c.is_ascii_alphanumeric() || c == '-' || c == '~' {
                path.push(c);
            }
        }
    }
    path
}

/// Sends calls over HTTP as described in the HTTP binding spec.
///
/// - Unary calls and output streams are a single `POST`. Output streams arrive as Server-Sent
///   Events.
/// - Input and bidirectional streams are split calls on a logical connection, which this
///   dispatcher opens when it first needs one, closes once it has had no split calls for its idle
///   timeout, and reopens if it expires.
///
/// ```
/// use arri_client::HttpDispatcher;
///
/// let dispatcher = HttpDispatcher::new()
///     .base_url("https://api.example.com")
///     .http_client(reqwest::Client::new());
/// ```
pub struct HttpDispatcher {
    shared: Arc<HttpShared>,
}

struct HttpOptions {
    name: String,
    base_url: Option<String>,
    prefix: Option<String>,
    client: reqwest::Client,
    rpc_path: RpcPathFn,
    /// `None`: not set
    idle_timeout: Option<Option<Duration>>,
}

struct HttpShared {
    options: HttpOptions,
    state: Mutex<HttpState>,
    /// Never reused, as split calls require
    next_req_id: AtomicU64,
    next_call_id: AtomicU64,
}

type ConnectionFuture = Shared<BoxFuture<'static, Result<String, ArriClientError>>>;

struct HttpState {
    base_url: Option<String>,
    prefix: String,
    is_set_up: bool,
    idle_timer: Arc<IdleTimer>,
    logical_connection: Option<(u64, ConnectionFuture)>,
    /// The custom headers of the request that opened the logical connection. Sent again when
    /// disconnecting, since servers may bind a logical connection to whoever opened it.
    logical_connection_headers: Headers,
    connection_generation: u64,
    split_calls_in_progress: usize,
    active_calls: HashMap<u64, Arc<dyn CallHandle>>,
}

impl Default for HttpDispatcher {
    fn default() -> Self {
        Self::new()
    }
}

impl HttpDispatcher {
    pub fn new() -> Self {
        Self {
            shared: Arc::new(HttpShared {
                options: HttpOptions {
                    name: "http".to_string(),
                    base_url: None,
                    prefix: None,
                    client: reqwest::Client::new(),
                    rpc_path: Arc::new(default_rpc_path),
                    idle_timeout: None,
                },
                state: Mutex::new(HttpState {
                    base_url: None,
                    prefix: String::new(),
                    is_set_up: false,
                    idle_timer: Arc::new(IdleTimer::new(Some(DEFAULT_IDLE_TIMEOUT))),
                    logical_connection: None,
                    logical_connection_headers: Headers::new(),
                    connection_generation: 0,
                    split_calls_in_progress: 0,
                    active_calls: HashMap::new(),
                }),
                next_req_id: AtomicU64::new(1),
                next_call_id: AtomicU64::new(1),
            }),
        }
    }

    fn configure(mut self, f: impl FnOnce(&mut HttpShared)) -> Self {
        let shared = Arc::get_mut(&mut self.shared)
            .expect("configure an HttpDispatcher before passing it to a client");
        f(shared);
        self
    }

    /// The server's origin, plus any path a proxy in front of the server adds. Procedure paths
    /// from the app definition are relative to it. Defaults to the client's base URL; required
    /// when the dispatcher is used on its own.
    pub fn base_url(self, base_url: impl Into<String>) -> Self {
        let base_url = trim_trailing_slashes(&base_url.into()).to_string();
        self.configure(|s| {
            s.options.base_url = Some(base_url.clone());
            s.state_mut().base_url = Some(base_url);
        })
    }

    /// The server's HTTP adapter prefix. The binding's endpoints live under it
    /// (`{prefix}/arri/connect`, ...), and so do procedure paths derived from the name when a call
    /// has no `http_path`. Defaults to the app definition's `transports.http.prefix`, or `""`.
    pub fn prefix(self, prefix: impl Into<String>) -> Self {
        let prefix = trim_trailing_slashes(&prefix.into()).to_string();
        self.configure(|s| {
            s.options.prefix = Some(prefix.clone());
            s.state_mut().prefix = prefix;
        })
    }

    /// The HTTP client to send requests with. Defaults to `reqwest::Client::new()`.
    pub fn http_client(self, client: reqwest::Client) -> Self {
        self.configure(|s| s.options.client = client)
    }

    /// Maps an rpc name to its path, for calls without an `http_path`. Must match the server's.
    /// Defaults to [`default_rpc_path`].
    pub fn rpc_path(self, rpc_path: impl Fn(&str) -> String + Send + Sync + 'static) -> Self {
        self.configure(|s| s.options.rpc_path = Arc::new(rpc_path))
    }

    /// Name of the transport, matching the server's HTTP adapter. Defaults to `http`.
    pub fn name(self, name: impl Into<String>) -> Self {
        let name = name.into();
        self.configure(|s| s.options.name = name)
    }

    /// How long the logical connection that split calls use stays open with no split calls in
    /// progress. Defaults to the client's idle timeout, or 60 seconds. `None` keeps it until
    /// [`RpcDispatcher::close`], or until the server forgets it.
    pub fn idle_timeout(self, idle_timeout: impl Into<Option<Duration>>) -> Self {
        let idle_timeout = idle_timeout.into();
        self.configure(|s| {
            s.options.idle_timeout = Some(idle_timeout);
            s.state_mut().idle_timer = Arc::new(IdleTimer::new(idle_timeout));
        })
    }
}

impl HttpShared {
    fn state_mut(&mut self) -> &mut HttpState {
        self.state.get_mut().unwrap_or_else(|e| e.into_inner())
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, HttpState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn url(&self, path: &str) -> Option<String> {
        self.lock().base_url.as_ref().map(|base| format!("{base}{path}"))
    }

    fn rpc_url(&self, request: &CallRequest) -> Option<String> {
        let path = match &request.http_path {
            Some(path) => path.clone(),
            None => format!(
                "{}{}",
                self.lock().prefix,
                (self.options.rpc_path)(&request.rpc_name)
            ),
        };
        self.url(&path)
    }

    /// One of the binding's own endpoints, e.g. `/arri/connect`
    fn binding_url(&self, path: &str) -> Option<String> {
        let prefix = self.lock().prefix.clone();
        self.url(&format!("{prefix}{path}"))
    }

    fn remove_active(&self, call_id: u64) {
        self.lock().active_calls.remove(&call_id);
    }

    /// The logical connection, opened if there isn't one
    fn connect(self: &Arc<Self>, request: &CallRequest) -> (u64, ConnectionFuture) {
        let mut state = self.lock();
        if let Some(existing) = &state.logical_connection {
            return existing.clone();
        }
        state.connection_generation += 1;
        let generation = state.connection_generation;
        state.logical_connection_headers = request.headers.clone();
        let url = state
            .base_url
            .as_ref()
            .map(|base| format!("{base}{}/arri/connect", state.prefix));
        let client = self.options.client.clone();
        let headers = call_headers(request);
        let weak = Arc::downgrade(self);
        let future = async move {
            let result = open_connection(client, url, headers).await;
            if result.is_err() {
                if let Some(shared) = weak.upgrade() {
                    shared.forget_connection(generation);
                }
            }
            result
        }
        .boxed()
        .shared();
        state.logical_connection = Some((generation, future.clone()));
        (generation, future)
    }

    fn forget_connection(&self, generation: u64) {
        let mut state = self.lock();
        if matches!(&state.logical_connection, Some((g, _)) if *g == generation) {
            state.logical_connection = None;
        }
    }

    /// Ends the logical connection, if there is one. The next split call opens a new one.
    async fn disconnect(&self) {
        let (connection, opened_with, url) = {
            let mut state = self.lock();
            let url = state
                .base_url
                .as_ref()
                .map(|base| format!("{base}{}/arri/disconnect", state.prefix));
            (
                state.logical_connection.take(),
                std::mem::take(&mut state.logical_connection_headers),
                url,
            )
        };
        let (Some((_, connection)), Some(url)) = (connection, url) else {
            return;
        };
        let Ok(connection_id) = connection.await else {
            return;
        };
        let mut headers = HeaderMap::new();
        for (key, value) in &opened_with {
            insert_header(&mut headers, key, value);
        }
        insert_header(&mut headers, CONNECTION_ID_HEADER, &connection_id);
        // the server forgets idle connections anyway
        let _ = self.options.client.post(url).headers(headers).send().await;
    }

    fn idle_timer(&self) -> Arc<IdleTimer> {
        self.lock().idle_timer.clone()
    }
}

async fn open_connection(
    client: reqwest::Client,
    url: Option<String>,
    headers: Result<HeaderMap, ArriClientError>,
) -> Result<String, ArriClientError> {
    let url = url.ok_or_else(no_base_url)?;
    let response = client
        .post(url)
        .headers(headers?)
        .send()
        .await
        .map_err(connection_error)?;
    if !response.status().is_success() {
        return Err(read_error(response).await);
    }
    let body = response.bytes().await.map_err(connection_error)?;
    match serde_json::from_slice::<serde_json::Value>(&body) {
        Ok(serde_json::Value::Object(mut body)) => match body.remove("connectionId") {
            Some(serde_json::Value::String(id)) => Ok(id),
            _ => Err(ArriClientError::new(
                ErrorCode::InvalidResponse,
                "connect response has no connectionId",
            )),
        },
        _ => Err(ArriClientError::new(
            ErrorCode::InvalidResponse,
            "connect response has no connectionId",
        )),
    }
}

impl RpcDispatcher for HttpDispatcher {
    fn transport(&self) -> &str {
        &self.shared.options.name
    }

    fn setup(&self, setup: &DispatcherSetup<'_>) -> Result<(), DispatcherSetupError> {
        let options = &self.shared.options;
        let Some(base) = options.base_url.as_deref().or(setup.base_url) else {
            return Err(DispatcherSetupError::new(format!(
                "The {} transport needs a base url",
                options.name
            )));
        };
        let base = trim_trailing_slashes(base).to_string();
        let prefix = trim_trailing_slashes(
            options
                .prefix
                .as_deref()
                .or(setup.entry.and_then(|e| e.setting_str("prefix")))
                .unwrap_or(""),
        )
        .to_string();
        let mut state = self.shared.lock();
        if state.is_set_up {
            if state.base_url.as_deref() != Some(base.as_str()) || state.prefix != prefix {
                return Err(DispatcherSetupError::new(format!(
                    "This {} dispatcher is already set up for {}{}, so it can't also be used for {base}{prefix}. Give each client its own dispatcher.",
                    options.name,
                    state.base_url.as_deref().unwrap_or(""),
                    state.prefix
                )));
            }
            return Ok(());
        }
        state.is_set_up = true;
        state.base_url = Some(base);
        state.prefix = prefix;
        if options.idle_timeout.is_none() {
            state.idle_timer.stop();
            state.idle_timer = Arc::new(IdleTimer::new(setup.idle_timeout));
        }
        Ok(())
    }

    fn dispatch(&self, request: CallRequest) -> DispatchedCall {
        if self.shared.lock().base_url.is_none() {
            return DispatchedCall::failed(no_base_url());
        }
        if request.kind.has_input_stream() {
            dispatch_split_call(&self.shared, request)
        } else {
            dispatch_single_call(&self.shared, request)
        }
    }

    fn close(&self) -> BoxFuture<'static, ()> {
        let shared = self.shared.clone();
        async move {
            let calls: Vec<_> = shared.lock().active_calls.values().cloned().collect();
            for call in calls {
                call.cancel(Some("dispatcher closed"));
            }
            shared.idle_timer().stop();
            shared.disconnect().await;
        }
        .boxed()
    }
}

// -------------------------------------------------------------------------------------------------
// Unary calls and output streams: one request carries the call
// -------------------------------------------------------------------------------------------------

struct SingleCall {
    shared: Arc<HttpShared>,
    call_id: u64,
    rpc_name: String,
    queue: ResponseQueue,
    abort: AbortHandle,
}

impl CallHandle for SingleCall {
    fn send(&self, _: Vec<u8>) -> BoxFuture<'static, Result<(), ArriClientError>> {
        futures::future::ready(Err(not_an_input_stream(&self.rpc_name))).boxed()
    }

    fn end(&self) -> BoxFuture<'static, Result<(), ArriClientError>> {
        futures::future::ready(Err(not_an_input_stream(&self.rpc_name))).boxed()
    }

    fn cancel(&self, reason: Option<&str>) {
        if !self.queue.is_open() {
            return;
        }
        self.queue.fail(ArriClientError::cancelled(reason));
        // drops the request, which closes its connection, so the server stops the call
        self.abort.abort();
        self.shared.remove_active(self.call_id);
    }
}

fn dispatch_single_call(shared: &Arc<HttpShared>, request: CallRequest) -> DispatchedCall {
    let (queue, receiver) = response_queue();
    let (abort, registration) = AbortHandle::new_pair();
    let call_id = shared.next_call_id.fetch_add(1, Ordering::Relaxed);
    let call = Arc::new(SingleCall {
        shared: shared.clone(),
        call_id,
        rpc_name: request.rpc_name.clone(),
        queue: queue.clone(),
        abort,
    });
    shared.lock().active_calls.insert(call_id, call.clone());
    let shared = shared.clone();
    spawn(async move {
        let task = async {
            if let Err(err) = run_single_call(&shared, &request, &queue).await {
                queue.fail(err);
            }
        };
        let _ = Abortable::new(task, registration).await;
        shared.remove_active(call_id);
    });
    DispatchedCall::new(receiver, call)
}

async fn run_single_call(
    shared: &HttpShared,
    request: &CallRequest,
    queue: &ResponseQueue,
) -> Result<(), ArriClientError> {
    let url = shared.rpc_url(request).ok_or_else(no_base_url)?;
    let mut headers = call_headers(request)?;
    let mut builder = shared.options.client.post(url);
    if let Some(body) = request.body.as_ref().filter(|b| !b.is_empty()) {
        insert_header(
            &mut headers,
            "content-type",
            request.content_type.as_deref().unwrap_or(DEFAULT_CONTENT_TYPE),
        );
        builder = builder.body(body.clone());
    }
    let response = builder
        .headers(headers)
        .send()
        .await
        .map_err(connection_error)?;
    read_response(request, response, queue).await
}

// -------------------------------------------------------------------------------------------------
// Input and bidirectional streams: split calls
// -------------------------------------------------------------------------------------------------

/// The call is started by one request, which receives the output, and its input is sent as
/// separate requests on a logical connection
struct SplitCall {
    shared: Arc<HttpShared>,
    call_id: u64,
    request: CallRequest,
    req_id: String,
    queue: ResponseQueue,
    abort: AbortHandle,
    /// STREAM_START is always 0
    next_seq: AtomicU64,
    is_ended: AtomicBool,
    is_done: AtomicBool,
    /// Set once the call has a logical connection
    connection_id: Mutex<Option<String>>,
    /// Resolves with the connection id once the server has accepted STREAM_START, or `None` if
    /// the call failed to start
    started: Shared<BoxFuture<'static, Option<String>>>,
}

impl SplitCall {
    /// The call is over, however it ended
    fn done(&self) {
        if self.is_done.swap(true, Ordering::AcqRel) {
            return;
        }
        let idle_timer = {
            let mut state = self.shared.lock();
            state.active_calls.remove(&self.call_id);
            state.split_calls_in_progress -= 1;
            (state.split_calls_in_progress == 0).then(|| state.idle_timer.clone())
        };
        if let Some(idle_timer) = idle_timer {
            let weak: Weak<HttpShared> = Arc::downgrade(&self.shared);
            idle_timer.start(move |_| {
                if let Some(shared) = weak.upgrade() {
                    spawn(async move { shared.disconnect().await });
                }
            });
        }
    }

    /// Sends one input message. Sequence numbers are assigned in the order this is called. The
    /// requests themselves go out concurrently once the call has started, and the server puts
    /// them back in order.
    fn enqueue(
        self: &Arc<Self>,
        msg: ClientMessage,
    ) -> BoxFuture<'static, Result<(), ArriClientError>> {
        let seq = self.next_seq.fetch_add(1, Ordering::AcqRel);
        let call = self.clone();
        let (result_tx, result_rx) = oneshot::channel();
        // runs whether or not the returned future is polled, so no sequence number is skipped
        spawn(async move {
            let result = match call.started.clone().await {
                Some(connection_id) if call.queue.is_open() => {
                    send_message(&call.shared, &call.request, &connection_id, &msg, Some(seq)).await
                }
                // the call is over, or failed to start, so the queue has the reason
                _ => Err(call.queue.call_over_error()),
            };
            let _ = result_tx.send(result);
        });
        async move {
            result_rx
                .await
                .unwrap_or_else(|_| Err(ArriClientError::cancelled(None)))
        }
        .boxed()
    }
}

/// `CallHandle` is implemented on a wrapper so `enqueue` can clone the `Arc`
struct SplitCallHandle(Arc<SplitCall>);

impl CallHandle for SplitCallHandle {
    fn send(&self, body: Vec<u8>) -> BoxFuture<'static, Result<(), ArriClientError>> {
        let call = &self.0;
        if call.is_ended.load(Ordering::Acquire) {
            return futures::future::ready(Err(ArriClientError::send_after_end())).boxed();
        }
        call.enqueue(ClientMessage::StreamData(StreamDataMessage {
            req_id: call.req_id.clone(),
            msg_id: None,
            body: Some(body).filter(|b| !b.is_empty()),
        }))
    }

    fn end(&self) -> BoxFuture<'static, Result<(), ArriClientError>> {
        let call = &self.0;
        if call.is_ended.swap(true, Ordering::AcqRel) {
            return futures::future::ready(Ok(())).boxed();
        }
        call.enqueue(ClientMessage::StreamEnd(StreamEndMessage {
            req_id: call.req_id.clone(),
            reason: None,
        }))
    }

    fn cancel(&self, reason: Option<&str>) {
        let call = &self.0;
        if !call.queue.is_open() {
            return;
        }
        call.queue.fail(ArriClientError::cancelled(reason));
        call.abort.abort();
        call.done();
        let connection_id = call
            .connection_id
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone();
        if let Some(connection_id) = connection_id {
            let call = call.clone();
            let reason = reason.map(str::to_string);
            spawn(async move {
                let msg = ClientMessage::Cancel(arri::rpc::CancelMessage {
                    req_id: call.req_id.clone(),
                    reason,
                });
                let _ = send_message(&call.shared, &call.request, &connection_id, &msg, None).await;
            });
        }
    }
}

fn dispatch_split_call(shared: &Arc<HttpShared>, request: CallRequest) -> DispatchedCall {
    let (queue, receiver) = response_queue();
    let (abort, registration) = AbortHandle::new_pair();
    let (started_tx, started_rx) = oneshot::channel::<String>();
    let call_id = shared.next_call_id.fetch_add(1, Ordering::Relaxed);
    let call = Arc::new(SplitCall {
        shared: shared.clone(),
        call_id,
        req_id: shared.next_req_id.fetch_add(1, Ordering::Relaxed).to_string(),
        request,
        queue,
        abort,
        next_seq: AtomicU64::new(1),
        is_ended: AtomicBool::new(false),
        is_done: AtomicBool::new(false),
        connection_id: Mutex::new(None),
        started: started_rx.map(Result::ok).boxed().shared(),
    });
    let handle: Arc<dyn CallHandle> = Arc::new(SplitCallHandle(call.clone()));
    let idle_timer = {
        let mut state = shared.lock();
        state.active_calls.insert(call_id, handle.clone());
        state.split_calls_in_progress += 1;
        state.idle_timer.clone()
    };
    idle_timer.stop();
    spawn(async move {
        let task = run_split_call(&call, started_tx);
        let _ = Abortable::new(task, registration).await;
        call.done();
    });
    DispatchedCall::new(receiver, handle)
}

/// Starts the call and sends STREAM_START, then reads the output. Once the server has accepted
/// STREAM_START the logical connection is known to be alive. If it had expired, nothing has run
/// yet, so the call is started again on a new connection.
async fn run_split_call(call: &Arc<SplitCall>, started_tx: oneshot::Sender<String>) {
    let shared = &call.shared;
    let request = &call.request;
    let queue = &call.queue;
    let mut is_retry = false;
    loop {
        let (generation, connection) = shared.connect(request);
        let connection_id = match connection.await {
            Ok(id) => id,
            Err(err) => return queue.fail(err),
        };
        *call.connection_id.lock().unwrap_or_else(|e| e.into_inner()) = Some(connection_id.clone());
        let mut headers = match call_headers(request) {
            Ok(headers) => headers,
            Err(err) => return queue.fail(err),
        };
        insert_header(&mut headers, CONNECTION_ID_HEADER, &connection_id);
        insert_header(&mut headers, "req-id", &call.req_id);
        let Some(url) = shared.rpc_url(request) else {
            return queue.fail(no_base_url());
        };
        // don't wait for the output request: its response may not come until the call ends
        let mut output = Some(shared.options.client.post(url).headers(headers).send().boxed());
        let mut output_result = None;
        let stream_start = ClientMessage::StreamStart(StreamStartMessage {
            req_id: call.req_id.clone(),
            content_type: Some(
                request
                    .content_type
                    .clone()
                    .unwrap_or_else(|| DEFAULT_CONTENT_TYPE.to_string()),
            ),
            headers: Headers::new(),
        });
        let start = send_message(shared, request, &connection_id, &stream_start, Some(0)).boxed();
        let started = match futures::future::select(start, output.as_mut().unwrap()).await {
            Either::Left((started, _)) => started,
            Either::Right((response, start)) => {
                output = None;
                output_result = Some(response);
                start.await
            }
        };
        let output_response = async {
            match (output_result, output) {
                (Some(response), _) => response,
                (None, Some(output)) => output.await,
                (None, None) => unreachable!(),
            }
        };
        match started {
            Ok(()) => {
                let _ = started_tx.send(connection_id);
                match output_response.await {
                    Ok(response) => read_response(request, response, queue).await.unwrap_or_else(|e| queue.fail(e)),
                    Err(err) => queue.fail(connection_error(err)),
                }
                return;
            }
            Err(err) if !is_retry && err.error_type.as_deref() == Some("UNKNOWN_CONNECTION") => {
                // dropping the output request aborts it
                drop(output_response);
                shared.forget_connection(generation);
                is_retry = true;
            }
            Err(err) => {
                if err.code == ErrorCode::NotFound {
                    // The call ended before it got its input, e.g. middleware rejected it. The
                    // output request has the reason, and it is already complete.
                    match output_response.await {
                        Ok(response) => {
                            if let Err(output_err) = read_response(request, response, queue).await {
                                queue.fail(output_err);
                            }
                        }
                        Err(output_err) => queue.fail(connection_error(output_err)),
                    }
                }
                return queue.fail(err);
            }
        }
    }
}

async fn send_message(
    shared: &HttpShared,
    request: &CallRequest,
    connection_id: &str,
    msg: &ClientMessage,
    seq: Option<u64>,
) -> Result<(), ArriClientError> {
    let url = shared.binding_url("/arri/messages").ok_or_else(no_base_url)?;
    let mut headers = call_headers(request)?;
    insert_header(&mut headers, CONNECTION_ID_HEADER, connection_id);
    if let Some(seq) = seq {
        insert_header(&mut headers, SEQUENCE_HEADER, &seq.to_string());
    }
    let body = msg.encode().map_err(|err| {
        ArriClientError::new(ErrorCode::BadRequest, err.message.clone()).with_cause(err)
    })?;
    let response = shared
        .options
        .client
        .post(url)
        .headers(headers)
        .body(body)
        .send()
        .await
        .map_err(connection_error)?;
    if response.status().as_u16() != 204 {
        return Err(read_error(response).await);
    }
    Ok(())
}

// -------------------------------------------------------------------------------------------------
// Responses
// -------------------------------------------------------------------------------------------------

/// Turns the response that carries a call's output into messages
async fn read_response(
    request: &CallRequest,
    response: reqwest::Response,
    queue: &ResponseQueue,
) -> Result<(), ArriClientError> {
    if !response.status().is_success() {
        return Err(read_error(response).await);
    }
    let content_type = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_string();
    let is_event_stream = media_type(&content_type) == "text/event-stream";
    if !request.kind.has_output_stream() {
        if is_event_stream {
            return Err(ArriClientError::new(
                ErrorCode::InvalidResponse,
                format!(
                    "expected a single response for {:?} but got an event stream",
                    request.rpc_name
                ),
            ));
        }
        let headers = to_arri_headers(response.headers());
        let body = response.bytes().await.map_err(connection_error)?;
        queue.push(CallResponse::Ok(OkMessage {
            req_id: String::new(),
            content_type: Some(content_type).filter(|c| !c.is_empty()),
            headers,
            body: Some(body.to_vec()).filter(|b| !b.is_empty()),
        }));
        queue.end();
        return Ok(());
    }
    if !is_event_stream {
        let mut err = ArriClientError::new(
            ErrorCode::InvalidResponse,
            format!(
                "expected an event stream for {:?} but got {content_type:?}",
                request.rpc_name
            ),
        );
        err.http_status = Some(response.status().as_u16());
        return Err(err);
    }
    queue.push(CallResponse::StreamStart(StreamStartMessage {
        req_id: String::new(),
        content_type: None,
        headers: to_arri_headers(response.headers()),
    }));
    let heartbeat_interval = response
        .headers()
        .get("heartbeat-interval")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.trim().parse::<u64>().ok())
        .filter(|&ms| ms > 0);
    read_events(response, queue, heartbeat_interval).await
}

async fn read_events(
    response: reqwest::Response,
    queue: &ResponseQueue,
    heartbeat_interval_ms: Option<u64>,
) -> Result<(), ArriClientError> {
    let mut body = response.bytes_stream();
    let mut parser = SseParser::new();
    let mut events = Vec::new();
    let silent_limit =
        heartbeat_interval_ms.map(|ms| Duration::from_millis(ms * MISSED_HEARTBEATS_BEFORE_DEAD as u64));
    let mut watchdog = silent_limit.map(Delay::new);
    loop {
        let next = body.next();
        let chunk = match (&mut watchdog, silent_limit) {
            (Some(watchdog), Some(limit)) => {
                tokio::select! {
                    biased;
                    chunk = next => chunk,
                    _ = watchdog => {
                        // dropping the response aborts the request
                        return Err(ArriClientError::new(
                            ErrorCode::ConnectionError,
                            format!(
                                "nothing received for {}ms, more than {MISSED_HEARTBEATS_BEFORE_DEAD} heartbeat intervals",
                                limit.as_millis()
                            ),
                        ));
                    }
                }
            }
            _ => next.await,
        };
        let chunk = match chunk {
            None => break,
            Some(Err(err)) => return Err(connection_error(err)),
            Some(Ok(chunk)) => chunk,
        };
        if let (Some(watchdog), Some(limit)) = (&mut watchdog, silent_limit) {
            watchdog.reset(limit);
        }
        parser.push(&chunk, &mut events);
        for event in events.drain(..) {
            if !queue.is_open() {
                return Ok(());
            }
            match event.event.as_deref() {
                None | Some("") | Some("message") => {
                    queue.push(CallResponse::StreamData(StreamDataMessage {
                        req_id: String::new(),
                        msg_id: event.id,
                        body: Some(event.data).filter(|b| !b.is_empty()),
                    }))
                }
                Some("STREAM_END") => {
                    queue.end();
                    return Ok(());
                }
                Some("ERROR") => {
                    return Err(
                        ArriClientError::from_body(&event.data, None).unwrap_or_else(|| {
                            let mut err = ArriClientError::new(
                                ErrorCode::InvalidResponse,
                                "received an invalid ERROR event",
                            );
                            err.response_body = Some(String::from_utf8_lossy(&event.data).into_owned());
                            err
                        }),
                    );
                }
                _ => {}
            }
        }
    }
    Err(ArriClientError::new(
        ErrorCode::ConnectionError,
        "the stream ended before STREAM_END",
    ))
}

async fn read_error(response: reqwest::Response) -> ArriClientError {
    let status = response.status();
    let text = response.text().await.unwrap_or_default();
    ArriClientError::from_body(text.as_bytes(), Some(status.as_u16())).unwrap_or_else(|| {
        let mut err = ArriClientError::new(
            error_code_from_http_status(status.as_u16()),
            format!(
                "{} {}",
                status.as_u16(),
                status.canonical_reason().unwrap_or("")
            )
            .trim()
            .to_string(),
        );
        err.http_status = Some(status.as_u16());
        err.response_body = Some(text);
        err
    })
}

// -------------------------------------------------------------------------------------------------
// Headers
// -------------------------------------------------------------------------------------------------

/// The HTTP headers of every request for a call. Fails if a custom header uses a protected name.
fn call_headers(request: &CallRequest) -> Result<HeaderMap, ArriClientError> {
    let mut headers = HeaderMap::new();
    for (key, value) in &request.headers {
        if PROTECTED_HEADERS.contains(&key) {
            return Err(ArriClientError::new(
                ErrorCode::BadRequest,
                format!("{key:?} has special meaning in HTTP, so it can't be used as a custom header"),
            ));
        }
        insert_header(&mut headers, key, value);
    }
    if let Some(client_version) = &request.client_version {
        insert_header(&mut headers, "client-version", client_version);
    }
    if let Some(last_msg_id) = &request.last_msg_id {
        insert_header(&mut headers, "last-event-id", last_msg_id);
    }
    let accept = request.accept.as_ref().or(request.content_type.as_ref());
    if request.kind.has_output_stream() {
        match accept {
            Some(accept) => insert_header(&mut headers, "accept", &format!("text/event-stream, {accept}")),
            None => insert_header(&mut headers, "accept", "text/event-stream"),
        }
    } else if let Some(accept) = accept {
        insert_header(&mut headers, "accept", accept);
    }
    Ok(headers)
}

/// Arri header keys and values are always valid HTTP
#[inline]
fn insert_header(headers: &mut HeaderMap, key: &str, value: &str) {
    if let (Ok(name), Ok(value)) = (
        HeaderName::from_bytes(key.as_bytes()),
        HeaderValue::from_str(value),
    ) {
        headers.insert(name, value);
    }
}

fn to_arri_headers(headers: &HeaderMap) -> Headers {
    let mut result = Headers::new();
    for (key, value) in headers {
        let key = key.as_str();
        if PROTECTED_HEADERS.contains(&key)
            || HTTP_MANAGED_RESPONSE_HEADERS.contains(&key)
            || is_reserved_header(key)
            || is_binding_header(key)
        {
            continue;
        }
        if let Ok(value) = value.to_str() {
            // not every HTTP header is representable as an Arri header
            let _ = result.append(key, value);
        }
    }
    result
}

fn media_type(content_type: &str) -> String {
    content_type
        .split(';')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase()
}

fn trim_trailing_slashes(value: &str) -> &str {
    value.trim_end_matches('/')
}

fn connection_error(err: reqwest::Error) -> ArriClientError {
    ArriClientError::new(ErrorCode::ConnectionError, err.to_string()).with_cause(err)
}

fn no_base_url() -> ArriClientError {
    ArriClientError::new(
        ErrorCode::ConnectionError,
        "The http transport needs a base url. Pass one, or pass the dispatcher to a client that has one.",
    )
}

fn not_an_input_stream(rpc_name: &str) -> ArriClientError {
    ArriClientError::new(
        ErrorCode::BadRequest,
        format!("{rpc_name:?} does not take a stream of inputs"),
    )
}

#[cfg(test)]
mod tests {
    use super::default_rpc_path;

    #[test]
    fn derives_rpc_paths() {
        assert_eq!(default_rpc_path("users.getUser"), "/users/get-user");
        assert_eq!(
            default_rpc_path("tests.sendObjectWithSnakeCaseKeys"),
            "/tests/send-object-with-snake-case-keys"
        );
        assert_eq!(default_rpc_path("HTTPServer.get_v2"), "/http-server/get-v2");
        assert_eq!(default_rpc_path("sendObject"), "/send-object");
    }
}
