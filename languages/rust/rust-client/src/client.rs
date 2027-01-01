use std::{
    collections::HashMap,
    future::Future,
    marker::PhantomData,
    pin::Pin,
    sync::{Arc, Mutex},
    task::{Context, Poll},
    time::Duration,
};

use arri::rpc::{
    unsupported_kind_message, ErrorCode, Headers, RpcKind, UnsupportedKindData,
};
use futures::{
    channel::oneshot,
    future::{BoxFuture, Either, Shared},
    FutureExt, Stream, StreamExt,
};
use futures_timer::Delay;

use crate::{
    dispatcher::{
        CallHandle, CallInput, CallRequest, CallResponse, DispatchedCall, DispatcherSetup,
        ResponseStream, RpcDispatcher, TransportDefinitions,
    },
    errors::{ArriClientError, DispatcherSetupError},
    http::HttpDispatcher,
    timers::{reconnect_delay, DEFAULT_IDLE_TIMEOUT},
    ws::WsDispatcher,
    ArriModel,
};

type HeadersFn =
    Arc<dyn Fn() -> BoxFuture<'static, Result<Headers, ArriClientError>> + Send + Sync>;
type ErrorHook = Arc<dyn Fn(&ArriClientError) + Send + Sync>;

#[derive(Clone)]
enum HeaderSource {
    Static(Headers),
    Dynamic(HeadersFn),
}

/// Settings for a generated client. Build one with [`ArriClientConfig::new`] and the builder
/// methods:
///
/// ```
/// use arri_client::{ArriClientConfig, Headers};
/// use std::time::Duration;
///
/// let config = ArriClientConfig::new()
///     .base_url("https://api.example.com")
///     .headers(Headers::from_pairs([("authorization", "Bearer abc123")]).unwrap())
///     .timeout(Duration::from_secs(10));
/// ```
#[derive(Clone)]
pub struct ArriClientConfig {
    base_url: Option<String>,
    transport: Option<String>,
    headers: HeaderSource,
    idle_timeout: Option<Duration>,
    dispatchers: Vec<Arc<dyn RpcDispatcher>>,
    on_error: Option<ErrorHook>,
    auto_reconnect: bool,
    timeout: Option<Duration>,
}

impl Default for ArriClientConfig {
    fn default() -> Self {
        Self {
            base_url: None,
            transport: None,
            headers: HeaderSource::Static(Headers::new()),
            idle_timeout: Some(DEFAULT_IDLE_TIMEOUT),
            dispatchers: Vec::new(),
            on_error: None,
            auto_reconnect: true,
            timeout: None,
        }
    }
}

impl ArriClientConfig {
    pub fn new() -> Self {
        Self::default()
    }

    /// The server's origin (e.g. `https://api.example.com`), plus any path a proxy in front of the
    /// server adds. Paths from the app definition are relative to it.
    pub fn base_url(mut self, base_url: impl Into<String>) -> Self {
        self.base_url = Some(base_url.into());
        self
    }

    /// The transport every call uses unless it says otherwise: `http`, `ws`, or the name of one of
    /// [`ArriClientConfig::dispatcher`]. Calls fail rather than switch to another transport if this
    /// one can't carry them.
    ///
    /// When it isn't set the app definition decides: each call uses the first of the server's
    /// transports, in the order it lists them, that this client can use and that carries the
    /// call's kind.
    pub fn transport(mut self, transport: impl Into<String>) -> Self {
        self.transport = Some(transport.into());
        self
    }

    /// Headers sent with every call. Replaces [`ArriClientConfig::headers_fn`].
    pub fn headers(mut self, headers: Headers) -> Self {
        self.headers = HeaderSource::Static(headers);
        self
    }

    /// Computes the headers for every call, e.g. to read a fresh access token. Output streams call
    /// it again each time they reconnect. If it fails, the call fails with its error. Replaces
    /// [`ArriClientConfig::headers`].
    pub fn headers_fn<F, Fut>(mut self, headers: F) -> Self
    where
        F: Fn() -> Fut + Send + Sync + 'static,
        Fut: Future<Output = Result<Headers, ArriClientError>> + Send + 'static,
    {
        self.headers = HeaderSource::Dynamic(Arc::new(move || headers().boxed()));
        self
    }

    /// How long the built-in transports keep a connection open with no calls in progress: the
    /// WebSocket, and the HTTP logical connection that input and bidirectional streams use. The
    /// next call opens a new one. Defaults to 60 seconds. `None` keeps connections open until
    /// [`ArriClientContext::close`]. A dispatcher's own setting wins over this.
    ///
    /// Output streams count as calls in progress.
    pub fn idle_timeout(mut self, idle_timeout: impl Into<Option<Duration>>) -> Self {
        self.idle_timeout = idle_timeout.into();
        self
    }

    /// A dispatcher for a transport other than the built-in ones, or a built-in one configured
    /// your way (e.g. `HttpDispatcher::new().http_client(client)`). One with the same transport
    /// name as a built-in one replaces it. The built-in `http` and `ws` dispatchers are otherwise
    /// created when first needed, if the app definition lists them.
    pub fn dispatcher(mut self, dispatcher: impl RpcDispatcher) -> Self {
        self.dispatchers.push(Arc::new(dispatcher));
        self
    }

    /// Like [`ArriClientConfig::dispatcher`], for a dispatcher shared with other clients
    pub fn shared_dispatcher(mut self, dispatcher: Arc<dyn RpcDispatcher>) -> Self {
        self.dispatchers.push(dispatcher);
        self
    }

    /// Called with every error a call fails with, before the call reports it. Not called for
    /// `CANCELLED` (which only happens when you cancel a call or close the client), or for a lost
    /// connection an output stream reconnects after.
    pub fn on_error(mut self, on_error: impl Fn(&ArriClientError) + Send + Sync + 'static) -> Self {
        self.on_error = Some(Arc::new(on_error));
        self
    }

    /// Reconnect output streams that lose their connection (`CONNECTION_ERROR`) or that the server
    /// can't continue for now (`UNAVAILABLE`). The stream is called again with the id of the last
    /// item received, and headers are resolved again. Input and bidirectional streams never
    /// reconnect, since the input already sent can't be replayed. Defaults to true.
    pub fn auto_reconnect(mut self, auto_reconnect: bool) -> Self {
        self.auto_reconnect = auto_reconnect;
        self
    }

    /// Fail unary calls and input streams that haven't finished in time with `TIMEOUT`. The call
    /// is cancelled, so the server stops working on it. A call's own timeout overrides this.
    /// Output and bidirectional streams have no timeout. Defaults to `None` (no timeout).
    pub fn timeout(mut self, timeout: impl Into<Option<Duration>>) -> Self {
        self.timeout = timeout.into();
        self
    }
}

/// Options for unary calls and input streams
#[derive(Debug, Clone, Default)]
pub struct CallOptions {
    headers: Headers,
    transport: Option<String>,
    /// `None`: the client's timeout
    timeout: Option<Option<Duration>>,
}

impl CallOptions {
    pub fn new() -> Self {
        Self::default()
    }

    /// Merged over the client's headers
    pub fn headers(mut self, headers: Headers) -> Self {
        self.headers = headers;
        self
    }

    /// Override the client's transport for this call
    pub fn transport(mut self, transport: impl Into<String>) -> Self {
        self.transport = Some(transport.into());
        self
    }

    /// Fail the call with `TIMEOUT` if it hasn't finished in time, cancelling it. Overrides the
    /// client's timeout. `None` turns the client's timeout off for this call. For an input stream
    /// the time runs until its result arrives.
    pub fn timeout(mut self, timeout: impl Into<Option<Duration>>) -> Self {
        self.timeout = Some(timeout.into());
        self
    }
}

/// Options for output streams
#[derive(Clone, Default)]
pub struct OutStreamOptions {
    headers: Headers,
    transport: Option<String>,
    last_msg_id: Option<String>,
    auto_reconnect: Option<bool>,
    on_open: Option<Arc<dyn Fn() + Send + Sync>>,
}

impl OutStreamOptions {
    pub fn new() -> Self {
        Self::default()
    }

    /// Merged over the client's headers
    pub fn headers(mut self, headers: Headers) -> Self {
        self.headers = headers;
        self
    }

    /// Override the client's transport for this stream
    pub fn transport(mut self, transport: impl Into<String>) -> Self {
        self.transport = Some(transport.into());
        self
    }

    /// Resume a stream after this item
    pub fn last_msg_id(mut self, last_msg_id: impl Into<String>) -> Self {
        self.last_msg_id = Some(last_msg_id.into());
        self
    }

    /// Overrides the client's [`ArriClientConfig::auto_reconnect`] for this stream
    pub fn auto_reconnect(mut self, auto_reconnect: bool) -> Self {
        self.auto_reconnect = Some(auto_reconnect);
        self
    }

    /// Called when the server starts the stream, and again each time it reconnects
    pub fn on_open(mut self, on_open: impl Fn() + Send + Sync + 'static) -> Self {
        self.on_open = Some(Arc::new(on_open));
        self
    }
}

/// Options for bidirectional streams
#[derive(Debug, Clone, Default)]
pub struct DuplexStreamOptions {
    headers: Headers,
    transport: Option<String>,
}

impl DuplexStreamOptions {
    pub fn new() -> Self {
        Self::default()
    }

    /// Merged over the client's headers
    pub fn headers(mut self, headers: Headers) -> Self {
        self.headers = headers;
        self
    }

    /// Override the client's transport for this stream
    pub fn transport(mut self, transport: impl Into<String>) -> Self {
        self.transport = Some(transport.into());
        self
    }
}

/// Identifies a procedure. Generated clients pass one with each call.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Procedure {
    /// The procedure's full name, as the server knows it (e.g. `users.getUser`)
    pub rpc_name: &'static str,
    /// HTTP: the procedure's path from the app definition
    pub http_path: Option<&'static str>,
}

/// How a call's input is encoded. Implemented for every [`ArriModel`], and for `()` (no input).
pub trait RpcInput {
    /// `None` for procedures without an input
    fn encode_input(&self) -> Option<Vec<u8>>;
}

impl<T: ArriModel> RpcInput for T {
    #[inline]
    fn encode_input(&self) -> Option<Vec<u8>> {
        Some(self.to_json_string().into_bytes())
    }
}

impl RpcInput for () {
    #[inline]
    fn encode_input(&self) -> Option<Vec<u8>> {
        None
    }
}

/// How a call's output is decoded. Implemented for every [`ArriModel`], and for `()` (no output).
///
/// Decoding is permissive: invalid output becomes the type's default rather than an error.
pub trait RpcOutput: Sized {
    fn decode_output(body: Option<Vec<u8>>) -> Self;
}

impl<T: ArriModel> RpcOutput for T {
    #[inline]
    fn decode_output(body: Option<Vec<u8>>) -> Self {
        match body {
            Some(body) => match String::from_utf8(body) {
                Ok(text) => T::from_json_string(text),
                Err(err) => T::from_json_string(String::from_utf8_lossy(err.as_bytes()).into_owned()),
            },
            None => T::from_json_string(String::new()),
        }
    }
}

impl RpcOutput for () {
    #[inline]
    fn decode_output(_: Option<Vec<u8>>) -> Self {}
}

/// What a generated client passes when it creates its context
#[derive(Debug, Clone, Default)]
pub struct ArriClientContextOptions {
    /// Sent as `client-version`
    pub client_version: Option<String>,
    /// The app definition's `transports`. It decides which transport each call uses by default
    /// (see [`ArriClientConfig::transport`]), and dispatchers read their entries in
    /// [`RpcDispatcher::setup`]. Only the built-in transports listed here are used. Dispatchers
    /// passed with [`ArriClientConfig::dispatcher`] are always used.
    pub transports: TransportDefinitions,
}

/// Holds what a generated client and its services share: configuration and connections. Calls are
/// made through it. Cheap to clone; clones share connections.
#[derive(Clone)]
pub struct ArriClientContext {
    inner: Arc<ContextInner>,
}

struct ContextInner {
    config: ArriClientConfig,
    client_version: Option<String>,
    transports: TransportDefinitions,
    dispatchers: Mutex<HashMap<String, Arc<dyn RpcDispatcher>>>,
}

impl ArriClientContext {
    /// Sets up every dispatcher in the config. Fails if one of them can't work with what it's
    /// given (e.g. it has no address), or if calls that don't name a transport couldn't use any.
    pub fn new(
        config: ArriClientConfig,
        options: ArriClientContextOptions,
    ) -> Result<Self, DispatcherSetupError> {
        let mut dispatchers: HashMap<String, Arc<dyn RpcDispatcher>> = HashMap::new();
        for dispatcher in &config.dispatchers {
            dispatchers.insert(dispatcher.transport().to_string(), dispatcher.clone());
        }
        let context = Self {
            inner: Arc::new(ContextInner {
                config,
                client_version: options.client_version.filter(|v| !v.is_empty()),
                transports: options.transports,
                dispatchers: Mutex::new(HashMap::new()),
            }),
        };
        for (transport, dispatcher) in &dispatchers {
            dispatcher.setup(&context.dispatcher_setup(transport))?;
        }
        *context.lock_dispatchers() = dispatchers;
        // Calls that don't name a transport need one. Without it no call could work, so fail here
        // rather than on every call
        let default_transport = match context.inner.config.transport.clone() {
            Some(transport) => transport,
            None => context
                .inner
                .transports
                .names()
                .find(|t| context.can_use(t))
                .ok_or_else(|| DispatcherSetupError::new(context.no_usable_transport()))?
                .to_string(),
        };
        let missing = context.missing_dispatcher(&default_transport, &context.lock_dispatchers());
        if let Some(message) = missing {
            return Err(DispatcherSetupError::new(message));
        }
        Ok(context)
    }

    pub fn client_version(&self) -> Option<&str> {
        self.inner.client_version.as_deref()
    }

    pub fn transports(&self) -> &TransportDefinitions {
        &self.inner.transports
    }

    fn lock_dispatchers(&self) -> std::sync::MutexGuard<'_, HashMap<String, Arc<dyn RpcDispatcher>>> {
        self.inner
            .dispatchers
            .lock()
            .unwrap_or_else(|e| e.into_inner())
    }

    fn dispatcher_setup<'a>(&'a self, transport: &str) -> DispatcherSetup<'a> {
        DispatcherSetup {
            entry: self.inner.transports.get(transport),
            base_url: self.inner.config.base_url.as_deref(),
            idle_timeout: self.inner.config.idle_timeout,
        }
    }

    /// The transport a call of `kind` uses: see [`ArriClientConfig::transport`]. Fails with
    /// `UNIMPLEMENTED` if no transport can carry it.
    pub fn choose_transport(
        &self,
        kind: RpcKind,
        rpc_name: &str,
        requested: Option<&str>,
    ) -> Result<String, ArriClientError> {
        if let Some(explicit) = requested.or(self.inner.config.transport.as_deref()) {
            if !self.carries(explicit, kind) {
                return Err(self.unsupported_kind(rpc_name, explicit, kind));
            }
            return Ok(explicit.to_string());
        }
        let usable: Vec<&str> = self
            .inner
            .transports
            .names()
            .filter(|t| self.can_use(t))
            .collect();
        if let Some(chosen) = usable.iter().find(|t| self.carries(t, kind)) {
            return Ok(chosen.to_string());
        }
        match usable.first() {
            Some(first) => Err(self.unsupported_kind(rpc_name, first, kind)),
            None => Err(ArriClientError::new(
                ErrorCode::Unimplemented,
                self.no_usable_transport(),
            )),
        }
    }

    /// The dispatcher for a transport, created when first needed. `None` means the transport calls
    /// use when they don't say: [`ArriClientConfig::transport`], or else the first of the app
    /// definition's transports that this client can use.
    pub fn dispatcher(
        &self,
        transport: Option<&str>,
    ) -> Result<Arc<dyn RpcDispatcher>, ArriClientError> {
        let transport = match transport.or(self.inner.config.transport.as_deref()) {
            Some(t) => t.to_string(),
            None => self
                .inner
                .transports
                .names()
                .find(|t| self.can_use(t))
                .ok_or_else(|| {
                    ArriClientError::new(ErrorCode::Unimplemented, self.no_usable_transport())
                })?
                .to_string(),
        };
        let mut dispatchers = self.lock_dispatchers();
        if let Some(existing) = dispatchers.get(&transport) {
            return Ok(existing.clone());
        }
        if let Some(message) = self.missing_dispatcher(&transport, &dispatchers) {
            return Err(ArriClientError::new(ErrorCode::Unimplemented, message));
        }
        let dispatcher: Arc<dyn RpcDispatcher> = if transport == "http" {
            Arc::new(HttpDispatcher::new())
        } else {
            Arc::new(WsDispatcher::new())
        };
        dispatcher
            .setup(&self.dispatcher_setup(&transport))
            .map_err(|err| {
                ArriClientError::new(ErrorCode::Unimplemented, err.message.clone()).with_cause(err)
            })?;
        dispatchers.insert(transport, dispatcher.clone());
        Ok(dispatcher)
    }

    /// Whether the server serves `kind` over `transport`, as far as the definition says.
    /// Transports it doesn't list aren't restricted here.
    fn carries(&self, transport: &str, kind: RpcKind) -> bool {
        match self.inner.transports.get(transport) {
            None => true,
            Some(entry) => entry.supported_kinds.contains(&kind),
        }
    }

    /// Why this client has no dispatcher for `transport` and can't create one, if it can't
    fn missing_dispatcher(
        &self,
        transport: &str,
        dispatchers: &HashMap<String, Arc<dyn RpcDispatcher>>,
    ) -> Option<String> {
        if dispatchers.contains_key(transport) {
            return None;
        }
        if transport != "http" && transport != "ws" {
            return Some(format!(
                "No dispatcher for transport {transport:?}. Pass one with ArriClientConfig::dispatcher()."
            ));
        }
        if !self.inner.transports.contains(transport) {
            return Some(format!(
                "The server doesn't offer the {transport:?} transport. Its app definition lists {}.",
                self.offered()
            ));
        }
        if self.inner.config.base_url.is_none() {
            return Some(format!(
                "The {transport:?} transport needs a base url. Set one with ArriClientConfig::base_url(), or pass a dispatcher for it with ArriClientConfig::dispatcher()."
            ));
        }
        None
    }

    /// Whether this client has, or can create, a dispatcher for `transport`
    fn can_use(&self, transport: &str) -> bool {
        if self.lock_dispatchers().contains_key(transport) {
            return true;
        }
        (transport == "http" || transport == "ws") && self.inner.config.base_url.is_some()
    }

    fn offered(&self) -> String {
        let offered: Vec<String> = self
            .inner
            .transports
            .names()
            .map(|t| format!("{t:?}"))
            .collect();
        if offered.is_empty() {
            "none".to_string()
        } else {
            offered.join(", ")
        }
    }

    fn unsupported_kind(&self, rpc_name: &str, transport: &str, kind: RpcKind) -> ArriClientError {
        let data = UnsupportedKindData {
            transport: transport.to_string(),
            kind,
            available_transports: self
                .inner
                .transports
                .names()
                .filter(|t| self.carries(t, kind))
                .map(str::to_string)
                .collect(),
        };
        ArriClientError::new(
            ErrorCode::Unimplemented,
            unsupported_kind_message(rpc_name, &data),
        )
        .with_data(serde_json::json!({
            "transport": data.transport,
            "kind": data.kind.as_str(),
            "availableTransports": data.available_transports,
        }))
    }

    fn no_usable_transport(&self) -> String {
        if self.inner.transports.is_empty() {
            "The server's app definition lists no transports".to_string()
        } else {
            format!(
                "This client can't use any of the server's transports ({}). Set a base url, or pass a dispatcher for one of them.",
                self.offered()
            )
        }
    }

    /// Cancel every call in progress and close connections. The client can still be used
    /// afterwards.
    pub async fn close(&self) {
        let dispatchers: Vec<_> = self.lock_dispatchers().values().cloned().collect();
        futures::future::join_all(dispatchers.iter().map(|d| d.close())).await;
    }

    fn report(&self, error: &ArriClientError) {
        if error.code == ErrorCode::Cancelled {
            return;
        }
        if let Some(on_error) = &self.inner.config.on_error {
            on_error(error);
        }
    }

    fn timeout_for(&self, requested: Option<Option<Duration>>) -> Option<Duration> {
        requested.unwrap_or(self.inner.config.timeout)
    }

    /// Resolves the headers (which may be async), then dispatches the call
    fn start_call(
        &self,
        kind: RpcKind,
        procedure: Procedure,
        requested_transport: Option<&str>,
        call_headers: Headers,
        last_msg_id: Option<String>,
        body: Option<Vec<u8>>,
    ) -> DispatchedCall {
        let dispatcher = match self
            .choose_transport(kind, procedure.rpc_name, requested_transport)
            .and_then(|transport| self.dispatcher(Some(&transport)))
        {
            Ok(dispatcher) => dispatcher,
            // fails like any other call, whichever kind it is
            Err(err) => return DispatchedCall::failed(err),
        };
        let headers = self.inner.config.headers.clone();
        let client_version = self.inner.client_version.clone();
        deferred_call(async move {
            let mut resolved = match headers {
                HeaderSource::Static(headers) => headers,
                HeaderSource::Dynamic(headers_fn) => match headers_fn().await {
                    Ok(headers) => headers,
                    Err(err) => return Box::new(move || DispatchedCall::failed(err)) as Dispatch,
                },
            };
            resolved.merge(&call_headers);
            let request = CallRequest {
                rpc_name: procedure.rpc_name.to_string(),
                kind,
                http_path: procedure.http_path.map(str::to_string),
                body,
                content_type: None,
                accept: None,
                headers: resolved,
                client_version,
                last_msg_id,
            };
            Box::new(move || dispatcher.dispatch(request)) as Dispatch
        })
    }

    pub async fn unary<I: RpcInput, O: RpcOutput>(
        &self,
        procedure: Procedure,
        input: I,
        options: CallOptions,
    ) -> Result<O, ArriClientError> {
        let timeout = self.timeout_for(options.timeout);
        let mut call = self.start_call(
            RpcKind::Unary,
            procedure,
            options.transport.as_deref(),
            options.headers,
            None,
            input.encode_input(),
        );
        let input = call.input().clone();
        let result = with_timeout(read_result(&mut call), timeout, &input, None)
            .await
            .map(O::decode_output);
        if let Err(err) = &result {
            self.report(err);
        }
        result
    }

    pub fn out_stream<I: RpcInput, O: RpcOutput>(
        &self,
        procedure: Procedure,
        input: I,
        options: OutStreamOptions,
    ) -> OutputStream<O> {
        let body = input.encode_input();
        let context = self.clone();
        let transport = options.transport.clone();
        let headers = options.headers.clone();
        OutputStream {
            start: Some(Box::new(move |last_msg_id| {
                context
                    .start_call(
                        RpcKind::OutStream,
                        procedure,
                        transport.as_deref(),
                        headers.clone(),
                        last_msg_id,
                        body.clone(),
                    )
                    .into_parts()
                    .0
            })),
            call: None,
            waiting: None,
            is_done: false,
            last_msg_id: options.last_msg_id,
            auto_reconnect: options
                .auto_reconnect
                .unwrap_or(self.inner.config.auto_reconnect),
            failed_attempts: 0,
            on_open: options.on_open,
            context: self.clone(),
            _output: PhantomData,
        }
    }

    pub fn in_stream<I: RpcInput, O: RpcOutput + Clone + Send + Sync + 'static>(
        &self,
        procedure: Procedure,
        options: CallOptions,
    ) -> InputStreamCall<I, O> {
        let timeout = self.timeout_for(options.timeout);
        let call = self.start_call(
            RpcKind::InStream,
            procedure,
            options.transport.as_deref(),
            options.headers,
            None,
            None,
        );
        let (mut responses, input) = call.into_parts();
        let timeout_error = Arc::new(Mutex::new(None));
        let context = self.clone();
        let cancel_input = input.clone();
        let recorded = timeout_error.clone();
        let result = async move {
            let result = with_timeout(
                read_result(&mut responses),
                timeout,
                &cancel_input,
                Some(&recorded),
            )
            .await
            .map(O::decode_output);
            if let Err(err) = &result {
                context.report(err);
            }
            result
        }
        .boxed()
        .shared();
        InputStreamCall {
            input,
            result,
            timeout_error,
            _input: PhantomData,
        }
    }

    pub fn duplex_stream<I: RpcInput, O: RpcOutput>(
        &self,
        procedure: Procedure,
        options: DuplexStreamOptions,
    ) -> DuplexStreamCall<I, O> {
        let call = self.start_call(
            RpcKind::DuplexStream,
            procedure,
            options.transport.as_deref(),
            options.headers,
            None,
            None,
        );
        let (responses, input) = call.into_parts();
        DuplexStreamCall {
            input,
            output: OutputStream {
                start: None,
                call: Some(responses),
                waiting: None,
                is_done: false,
                last_msg_id: None,
                auto_reconnect: false,
                failed_attempts: 0,
                on_open: None,
                context: self.clone(),
                _output: PhantomData,
            },
            _input: PhantomData,
        }
    }
}

/// Fails with `TIMEOUT` and cancels the call if `future` hasn't finished in time
async fn with_timeout<T>(
    future: impl Future<Output = Result<T, ArriClientError>>,
    timeout: Option<Duration>,
    input: &CallInput,
    record: Option<&Mutex<Option<ArriClientError>>>,
) -> Result<T, ArriClientError> {
    let Some(timeout) = timeout else {
        return future.await;
    };
    let future = std::pin::pin!(future);
    match futures::future::select(future, Delay::new(timeout)).await {
        Either::Left((result, _)) => result,
        Either::Right(_) => {
            let ms = timeout.as_millis();
            let error = ArriClientError::new(
                ErrorCode::Timeout,
                format!("the call did not finish within {ms}ms"),
            );
            if let Some(record) = record {
                *record.lock().unwrap_or_else(|e| e.into_inner()) = Some(error.clone());
            }
            input.cancel(Some(&format!("timed out after {ms}ms")));
            Err(error)
        }
    }
}

/// Reads the call's OK
async fn read_result(
    responses: &mut (impl Stream<Item = Result<CallResponse, ArriClientError>> + Unpin),
) -> Result<Option<Vec<u8>>, ArriClientError> {
    while let Some(response) = responses.next().await {
        if let CallResponse::Ok(msg) = response? {
            return Ok(msg.body);
        }
    }
    Err(ArriClientError::new(
        ErrorCode::InvalidResponse,
        "the call ended without a result",
    ))
}

#[inline]
fn encode_item(item: &impl RpcInput) -> Vec<u8> {
    item.encode_input().unwrap_or_default()
}

/// A stream of outputs: `Ok` items until the server ends the stream, or one `Err` if the call
/// fails. Cancelling the stream yourself ([`OutputStream::cancel`], or dropping it) ends it
/// quietly.
///
/// Output streams reconnect after `CONNECTION_ERROR` and `UNAVAILABLE` unless told not to (see
/// [`ArriClientConfig::auto_reconnect`]), resuming after the last item received.
pub struct OutputStream<O> {
    /// Dispatches the call. Called again for each reconnect. `None` for bidirectional streams,
    /// which never reconnect.
    start: Option<Box<dyn FnMut(Option<String>) -> ResponseStream + Send>>,
    call: Option<ResponseStream>,
    /// The wait before the next reconnect attempt
    waiting: Option<Delay>,
    is_done: bool,
    last_msg_id: Option<String>,
    auto_reconnect: bool,
    failed_attempts: u32,
    on_open: Option<Arc<dyn Fn() + Send + Sync>>,
    context: ArriClientContext,
    _output: PhantomData<fn() -> O>,
}

impl<O> OutputStream<O> {
    /// The id of the last item received. Pass it as [`OutStreamOptions::last_msg_id`] to resume.
    pub fn last_msg_id(&self) -> Option<&str> {
        self.last_msg_id.as_deref()
    }

    /// Cancel the call. The stream then ends without an error.
    pub fn cancel(&mut self) {
        self.is_done = true;
        self.waiting = None;
        if let Some(call) = self.call.take() {
            drop(call);
        }
    }
}

impl<O: RpcOutput> Stream for OutputStream<O> {
    type Item = Result<O, ArriClientError>;

    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        let this = &mut *self;
        loop {
            if this.is_done {
                return Poll::Ready(None);
            }
            if let Some(waiting) = &mut this.waiting {
                futures::ready!(waiting.poll_unpin(cx));
                this.waiting = None;
            }
            let call = match &mut this.call {
                Some(call) => call,
                None => match &mut this.start {
                    Some(start) => this.call.insert(start(this.last_msg_id.clone())),
                    None => {
                        this.is_done = true;
                        return Poll::Ready(None);
                    }
                },
            };
            match futures::ready!(call.poll_next_unpin(cx)) {
                Some(Ok(CallResponse::StreamStart(_))) => {
                    this.failed_attempts = 0;
                    if let Some(on_open) = &this.on_open {
                        on_open();
                    }
                }
                Some(Ok(CallResponse::StreamData(msg))) => {
                    if msg.msg_id.is_some() {
                        this.last_msg_id = msg.msg_id;
                    }
                    return Poll::Ready(Some(Ok(O::decode_output(msg.body))));
                }
                Some(Ok(CallResponse::Ok(_))) => {}
                None => {
                    this.is_done = true;
                    this.call = None;
                    return Poll::Ready(None);
                }
                Some(Err(err)) => {
                    this.call = None;
                    let can_reconnect = this.auto_reconnect
                        && this.start.is_some()
                        && matches!(err.code, ErrorCode::ConnectionError | ErrorCode::Unavailable);
                    if can_reconnect {
                        this.failed_attempts += 1;
                        this.waiting = Some(Delay::new(reconnect_delay(this.failed_attempts)));
                        continue;
                    }
                    this.is_done = true;
                    this.context.report(&err);
                    return Poll::Ready(Some(Err(err)));
                }
            }
        }
    }
}

/// A call with a stream of inputs and one output
pub struct InputStreamCall<I, O: Clone> {
    input: CallInput,
    result: Shared<BoxFuture<'static, Result<O, ArriClientError>>>,
    /// Set when the call timed out, since the dispatcher only knows it was cancelled
    timeout_error: Arc<Mutex<Option<ArriClientError>>>,
    _input: PhantomData<fn(I)>,
}

impl<I: RpcInput, O: Clone + Send + Sync + 'static> InputStreamCall<I, O> {
    /// Send one item. The item is handed to the transport right away, in the order `send` is
    /// called. The future resolves once the transport has accepted it.
    pub fn send(&self, item: I) -> impl Future<Output = Result<(), ArriClientError>> + Send + 'static {
        let sent = self.input.send(encode_item(&item));
        let timeout_error = self.timeout_error.clone();
        async move {
            sent.await.map_err(|err| {
                timeout_error
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .clone()
                    .unwrap_or(err)
            })
        }
    }

    /// Finish the input and wait for the output
    pub fn end(&self) -> impl Future<Output = Result<O, ArriClientError>> + Send + 'static {
        let ended = self.input.end();
        let result = self.result.clone();
        async move {
            if let Err(err) = ended.await {
                // If the server already responded (e.g. it stopped reading early), that response
                // is the answer
                return result.now_or_never().unwrap_or(Err(err));
            }
            result.await
        }
    }

    /// The output. The server may respond before the input is finished.
    pub fn result(&self) -> impl Future<Output = Result<O, ArriClientError>> + Send + 'static {
        self.result.clone()
    }

    /// Cancel the call. The result then fails with `CANCELLED`.
    pub fn cancel(&self) {
        self.input.cancel(None);
    }

    /// A handle for sending input from elsewhere, e.g. another task
    pub fn sender(&self) -> InputSender<I> {
        InputSender {
            input: self.input.clone(),
            _input: PhantomData,
        }
    }
}

/// A call with a stream of inputs and a stream of outputs. Read the outputs by using it as a
/// [`Stream`]. Dropping it cancels the call.
pub struct DuplexStreamCall<I, O> {
    input: CallInput,
    output: OutputStream<O>,
    _input: PhantomData<fn(I)>,
}

impl<I: RpcInput, O> DuplexStreamCall<I, O> {
    /// Send one item. The item is handed to the transport right away, in the order `send` is
    /// called. The future resolves once the transport has accepted it.
    pub fn send(&self, item: I) -> impl Future<Output = Result<(), ArriClientError>> + Send + 'static {
        self.input.send(encode_item(&item))
    }

    /// Finish the input. Outputs may keep arriving.
    pub fn end(&self) -> impl Future<Output = Result<(), ArriClientError>> + Send + 'static {
        self.input.end()
    }

    /// Cancel the call. The output stream then ends without an error.
    pub fn cancel(&mut self) {
        self.output.cancel();
        self.input.cancel(None);
    }

    /// The id of the last item received
    pub fn last_msg_id(&self) -> Option<&str> {
        self.output.last_msg_id()
    }

    /// A handle for sending input from elsewhere, e.g. another task
    pub fn sender(&self) -> InputSender<I> {
        InputSender {
            input: self.input.clone(),
            _input: PhantomData,
        }
    }
}

impl<I, O: RpcOutput> Stream for DuplexStreamCall<I, O> {
    type Item = Result<O, ArriClientError>;

    #[inline]
    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        self.output.poll_next_unpin(cx)
    }
}

/// Sends input for an input or bidirectional stream. Cheap to clone. Doesn't keep the call open:
/// dropping the call still cancels it.
pub struct InputSender<I> {
    input: CallInput,
    _input: PhantomData<fn(I)>,
}

impl<I> Clone for InputSender<I> {
    fn clone(&self) -> Self {
        Self {
            input: self.input.clone(),
            _input: PhantomData,
        }
    }
}

impl<I: RpcInput> InputSender<I> {
    pub fn send(&self, item: I) -> impl Future<Output = Result<(), ArriClientError>> + Send + 'static {
        self.input.send(encode_item(&item))
    }

    pub fn end(&self) -> impl Future<Output = Result<(), ArriClientError>> + Send + 'static {
        self.input.end()
    }
}

// -------------------------------------------------------------------------------------------------
// Calls that are dispatched once their headers are resolved
// -------------------------------------------------------------------------------------------------

type Dispatch = Box<dyn FnOnce() -> DispatchedCall + Send>;

enum QueuedInput {
    Send(Vec<u8>),
    End,
}

type Forwarded = BoxFuture<'static, Result<(), ArriClientError>>;

enum DeferredState {
    Pending {
        queued: Vec<(QueuedInput, oneshot::Sender<Forwarded>)>,
        cancelled: Option<Option<String>>,
    },
    Started(CallInput),
}

struct Deferred {
    state: Mutex<DeferredState>,
    responses: Mutex<Option<ResponseStream>>,
}

impl Deferred {
    fn lock(&self) -> std::sync::MutexGuard<'_, DeferredState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// A call whose dispatch waits on `prepare` (which resolves the headers). It's started by whichever
/// comes first: reading its responses or sending input. Input sent before then is queued and
/// handed to the real call in order. Cancelling before then means it's never dispatched.
fn deferred_call(prepare: impl Future<Output = Dispatch> + Send + 'static) -> DispatchedCall {
    let deferred = Arc::new(Deferred {
        state: Mutex::new(DeferredState::Pending {
            queued: Vec::new(),
            cancelled: None,
        }),
        responses: Mutex::new(None),
    });
    let shared = deferred.clone();
    let started: Shared<BoxFuture<'static, ()>> = async move {
        let dispatch = prepare.await;
        let mut state = shared.lock();
        let (queued, cancelled) = match &mut *state {
            DeferredState::Pending { queued, cancelled } => (std::mem::take(queued), cancelled.take()),
            DeferredState::Started(_) => return,
        };
        let call = match cancelled {
            Some(reason) => DispatchedCall::failed(ArriClientError::cancelled(reason.as_deref())),
            None => dispatch(),
        };
        let (responses, input) = call.into_parts();
        for (queued_input, forward) in queued {
            let forwarded = match queued_input {
                QueuedInput::Send(body) => input.send(body),
                QueuedInput::End => input.end(),
            };
            let _ = forward.send(forwarded);
        }
        *state = DeferredState::Started(input);
        drop(state);
        *shared.responses.lock().unwrap_or_else(|e| e.into_inner()) = Some(responses);
    }
    .boxed()
    .shared();
    let handle = Arc::new(DeferredHandle {
        deferred: deferred.clone(),
        started: started.clone(),
    });
    DispatchedCall::new(
        DeferredResponses {
            deferred,
            started: Some(started),
            responses: None,
        },
        handle,
    )
}

struct DeferredHandle {
    deferred: Arc<Deferred>,
    started: Shared<BoxFuture<'static, ()>>,
}

impl DeferredHandle {
    fn forward(&self, queued_input: QueuedInput) -> Forwarded {
        let mut state = self.deferred.lock();
        match &mut *state {
            DeferredState::Started(input) => match queued_input {
                QueuedInput::Send(body) => input.send(body),
                QueuedInput::End => input.end(),
            },
            DeferredState::Pending { queued, .. } => {
                let (forward, forwarded) = oneshot::channel();
                queued.push((queued_input, forward));
                drop(state);
                let started = self.started.clone();
                async move {
                    started.await;
                    match forwarded.await {
                        Ok(forwarded) => forwarded.await,
                        Err(_) => Err(ArriClientError::cancelled(None)),
                    }
                }
                .boxed()
            }
        }
    }
}

impl CallHandle for DeferredHandle {
    fn send(&self, body: Vec<u8>) -> Forwarded {
        self.forward(QueuedInput::Send(body))
    }

    fn end(&self) -> Forwarded {
        self.forward(QueuedInput::End)
    }

    fn cancel(&self, reason: Option<&str>) {
        let mut state = self.deferred.lock();
        match &mut *state {
            DeferredState::Started(input) => input.cancel(reason),
            DeferredState::Pending { cancelled, .. } => {
                cancelled.get_or_insert_with(|| reason.map(str::to_string));
            }
        }
    }
}

struct DeferredResponses {
    deferred: Arc<Deferred>,
    started: Option<Shared<BoxFuture<'static, ()>>>,
    responses: Option<ResponseStream>,
}

impl Stream for DeferredResponses {
    type Item = Result<CallResponse, ArriClientError>;

    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        if let Some(started) = &mut self.started {
            futures::ready!(started.poll_unpin(cx));
            self.started = None;
            let responses = self
                .deferred
                .responses
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .take();
            self.responses = responses;
        }
        match &mut self.responses {
            Some(responses) => responses.poll_next_unpin(cx),
            None => Poll::Ready(None),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::dispatcher::{response_queue, ResponseQueue};

    /// Records input, and answers with whatever the test pushes into its queue
    struct RecordingHandle {
        queue: ResponseQueue,
        sent: Arc<Mutex<Vec<String>>>,
    }

    impl CallHandle for RecordingHandle {
        fn send(&self, body: Vec<u8>) -> Forwarded {
            self.sent
                .lock()
                .unwrap()
                .push(String::from_utf8(body).unwrap());
            futures::future::ready(Ok(())).boxed()
        }
        fn end(&self) -> Forwarded {
            self.sent.lock().unwrap().push("END".to_string());
            futures::future::ready(Ok(())).boxed()
        }
        fn cancel(&self, reason: Option<&str>) {
            self.queue.fail(ArriClientError::cancelled(reason));
        }
    }

    fn recording_call() -> (DispatchedCall, ResponseQueue, Arc<Mutex<Vec<String>>>) {
        let (queue, receiver) = response_queue();
        let sent = Arc::new(Mutex::new(Vec::new()));
        let handle = Arc::new(RecordingHandle {
            queue: queue.clone(),
            sent: sent.clone(),
        });
        (DispatchedCall::new(receiver, handle), queue, sent)
    }

    fn new_context(
        config: ArriClientConfig,
        transports: &str,
    ) -> Result<ArriClientContext, DispatcherSetupError> {
        ArriClientContext::new(
            config,
            ArriClientContextOptions {
                client_version: None,
                transports: TransportDefinitions::from_json(transports).unwrap(),
            },
        )
    }

    const HTTP: &str = r#"{"http":{"supportedKinds":["unary","out_stream","in_stream","duplex_stream"]}}"#;

    #[test]
    fn a_client_that_cannot_use_any_transport_fails_when_it_is_created() {
        let cases = [
            (
                ArriClientConfig::new(),
                HTTP,
                r#"This client can't use any of the server's transports ("http"). Set a base url, or pass a dispatcher for one of them."#,
            ),
            (
                ArriClientConfig::new().base_url("http://localhost:1"),
                "{}",
                "The server's app definition lists no transports",
            ),
            (
                ArriClientConfig::new().transport("http"),
                HTTP,
                r#"The "http" transport needs a base url. Set one with ArriClientConfig::base_url(), or pass a dispatcher for it with ArriClientConfig::dispatcher()."#,
            ),
            (
                ArriClientConfig::new().base_url("http://localhost:1").transport("ws"),
                HTTP,
                r#"The server doesn't offer the "ws" transport. Its app definition lists "http"."#,
            ),
            (
                ArriClientConfig::new().base_url("http://localhost:1").transport("tcp"),
                HTTP,
                r#"No dispatcher for transport "tcp". Pass one with ArriClientConfig::dispatcher()."#,
            ),
        ];
        for (config, transports, message) in cases {
            let Err(err) = new_context(config, transports) else {
                panic!("expected {message:?}");
            };
            assert_eq!(err.message, message);
        }
    }

    #[test]
    fn a_call_on_a_transport_this_client_cannot_use_is_unimplemented() {
        let ctx = new_context(ArriClientConfig::new().base_url("http://localhost:1"), HTTP).unwrap();
        let Err(err) = ctx.dispatcher(Some("tcp")) else {
            panic!("expected an error");
        };
        assert_eq!(err.code, ErrorCode::Unimplemented);
        assert_eq!(
            err.message,
            r#"No dispatcher for transport "tcp". Pass one with ArriClientConfig::dispatcher()."#
        );
    }

    #[tokio::test]
    async fn deferred_calls_forward_input_in_order() {
        let (call, queue, sent) = recording_call();
        let (ready_tx, ready_rx) = oneshot::channel::<()>();
        let deferred = deferred_call(async move {
            let _ = ready_rx.await;
            Box::new(move || call) as Dispatch
        });
        let first = deferred.send(b"1".to_vec());
        let second = deferred.send(b"2".to_vec());
        let end = deferred.end();
        let _ = ready_tx.send(());
        // polled out of order on purpose
        end.await.unwrap();
        second.await.unwrap();
        first.await.unwrap();
        assert_eq!(*sent.lock().unwrap(), vec!["1", "2", "END"]);
        queue.end();
    }

    #[tokio::test]
    async fn deferred_calls_cancelled_early_are_never_dispatched() {
        let dispatched = Arc::new(Mutex::new(false));
        let flag = dispatched.clone();
        let mut deferred = deferred_call(async move {
            Box::new(move || {
                *flag.lock().unwrap() = true;
                DispatchedCall::failed(ArriClientError::new(ErrorCode::Internal, "unreachable"))
            }) as Dispatch
        });
        deferred.cancel(Some("never mind"));
        let err = deferred.next().await.unwrap().unwrap_err();
        assert_eq!(err.code, ErrorCode::Cancelled);
        assert_eq!(err.message, "never mind");
        assert!(!*dispatched.lock().unwrap());
    }

    #[tokio::test]
    async fn dropping_a_deferred_call_cancels_it() {
        let (call, queue, _) = recording_call();
        let mut deferred = deferred_call(async move { Box::new(move || call) as Dispatch });
        queue.push(CallResponse::StreamStart(Default::default()));
        assert!(matches!(
            deferred.next().await,
            Some(Ok(CallResponse::StreamStart(_)))
        ));
        drop(deferred);
        assert_eq!(queue.failure().unwrap().code, ErrorCode::Cancelled);
    }
}
