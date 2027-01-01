//! What transports implement: [`RpcDispatcher`] carries calls over one transport.
//!
//! Dispatchers never encode or decode: bodies are bytes, so the same dispatcher serves generated
//! clients and raw callers alike.

use std::{
    collections::VecDeque,
    fmt,
    pin::Pin,
    sync::{Arc, Mutex},
    task::{Context, Poll, Waker},
    time::Duration,
};

use arri::rpc::{ErrorCode, Headers, OkMessage, RpcKind, StreamDataMessage, StreamStartMessage};
use futures::{future::BoxFuture, stream::BoxStream, FutureExt, Stream, StreamExt};
use serde::de::{Deserializer, MapAccess, Visitor};

use crate::errors::{ArriClientError, DispatcherSetupError};

/// Everything a dispatcher needs to start a call
#[derive(Debug, Clone)]
pub struct CallRequest {
    pub rpc_name: String,
    pub kind: RpcKind,
    /// HTTP: the procedure's path from the app definition, prefix included, relative to the base
    /// URL. When `None` the HTTP dispatcher derives one from `rpc_name`.
    pub http_path: Option<String>,
    /// The INVOCATION body: the encoded input of a unary or output stream call. Calls with a stream
    /// input send their items with [`DispatchedCall::send`] instead.
    pub body: Option<Vec<u8>>,
    /// The content type of `body`, and of every input stream item. `None` means
    /// `application/json`.
    pub content_type: Option<String>,
    /// The content type to receive. `None` means `content_type`.
    pub accept: Option<String>,
    /// Custom headers. These are Arri headers, so they mean the same thing on every transport.
    pub headers: Headers,
    pub client_version: Option<String>,
    /// The id of the last stream item received, to resume an output stream
    pub last_msg_id: Option<String>,
}

/// The messages the server sends for one call, in order:
///
/// - unary and input stream calls: one `Ok`
/// - output and bidirectional streams: `StreamStart`, then any number of `StreamData`
///
/// The stream of responses ends after `Ok` or the server's STREAM_END. If the call fails (an
/// ERROR from the server, a lost connection, a cancel) it yields the error and then ends.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CallResponse {
    Ok(OkMessage),
    StreamStart(StreamStartMessage),
    StreamData(StreamDataMessage),
}

/// Sends input for a call and cancels it. Implemented by each dispatcher.
pub trait CallHandle: Send + Sync {
    /// Send one input stream item. Items are delivered in the order `send` is called, whether or
    /// not the returned futures are polled. The future resolves once the transport has accepted
    /// the item.
    ///
    /// Once the call is over it fails with the error the call failed with, or `STREAM_CLOSED` if
    /// the server finished it. After [`CallHandle::end`] it fails with `STREAM_CLOSED`.
    fn send(&self, body: Vec<u8>) -> BoxFuture<'static, Result<(), ArriClientError>>;
    /// Finish the input stream. Does nothing if it was already ended. Once the call is over it
    /// fails like [`CallHandle::send`].
    fn end(&self) -> BoxFuture<'static, Result<(), ArriClientError>>;
    /// Abandon the call. Its responses then yield `CANCELLED`. Does nothing once the call has
    /// ended.
    fn cancel(&self, reason: Option<&str>);
}

/// A call a dispatcher has started: its responses, and a [`CallInput`] to send input and cancel.
///
/// Dropping it before its responses have ended cancels the call.
pub struct DispatchedCall {
    responses: ResponseStream,
    input: CallInput,
}

impl DispatchedCall {
    pub fn new(
        responses: impl Stream<Item = Result<CallResponse, ArriClientError>> + Send + 'static,
        handle: Arc<dyn CallHandle>,
    ) -> Self {
        let input = CallInput { handle };
        Self {
            responses: ResponseStream {
                inner: responses.boxed(),
                input: Some(input.clone()),
            },
            input,
        }
    }

    /// A call that failed before anything was sent, e.g. because the transport can't carry it
    pub fn failed(error: ArriClientError) -> Self {
        let handle = Arc::new(FailedCall(error.clone()));
        Self::new(futures::stream::once(async move { Err(error) }), handle)
    }

    #[inline]
    pub fn input(&self) -> &CallInput {
        &self.input
    }

    /// Separates the responses from the input, e.g. to read and send on different tasks
    pub fn into_parts(self) -> (ResponseStream, CallInput) {
        (self.responses, self.input)
    }

    pub fn send(&self, body: Vec<u8>) -> BoxFuture<'static, Result<(), ArriClientError>> {
        self.input.send(body)
    }

    pub fn end(&self) -> BoxFuture<'static, Result<(), ArriClientError>> {
        self.input.end()
    }

    pub fn cancel(&self, reason: Option<&str>) {
        self.input.cancel(reason)
    }
}

impl Stream for DispatchedCall {
    type Item = Result<CallResponse, ArriClientError>;

    #[inline]
    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        Pin::new(&mut self.responses).poll_next(cx)
    }
}

/// The responses of a [`DispatchedCall`]. Dropping it before the responses have ended cancels
/// the call.
pub struct ResponseStream {
    inner: BoxStream<'static, Result<CallResponse, ArriClientError>>,
    /// Cancels the call on drop. `None` once the responses have ended.
    input: Option<CallInput>,
}

impl Stream for ResponseStream {
    type Item = Result<CallResponse, ArriClientError>;

    fn poll_next(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        if self.input.is_none() {
            return Poll::Ready(None);
        }
        let result = self.inner.poll_next_unpin(cx);
        match &result {
            // the call is over (an OK is always its last message), so there is nothing left to
            // cancel
            Poll::Ready(None)
            | Poll::Ready(Some(Err(_)))
            | Poll::Ready(Some(Ok(CallResponse::Ok(_)))) => self.input = None,
            _ => {}
        }
        result
    }
}

impl Drop for ResponseStream {
    fn drop(&mut self) {
        if let Some(input) = self.input.take() {
            input.cancel(Some("stopped reading the response"));
        }
    }
}

/// Sends input for a call and cancels it. Cheap to clone.
#[derive(Clone)]
pub struct CallInput {
    handle: Arc<dyn CallHandle>,
}

impl CallInput {
    #[inline]
    pub fn send(&self, body: Vec<u8>) -> BoxFuture<'static, Result<(), ArriClientError>> {
        self.handle.send(body)
    }

    #[inline]
    pub fn end(&self) -> BoxFuture<'static, Result<(), ArriClientError>> {
        self.handle.end()
    }

    #[inline]
    pub fn cancel(&self, reason: Option<&str>) {
        self.handle.cancel(reason)
    }
}

struct FailedCall(ArriClientError);

impl CallHandle for FailedCall {
    fn send(&self, _: Vec<u8>) -> BoxFuture<'static, Result<(), ArriClientError>> {
        futures::future::ready(Err(self.0.clone())).boxed()
    }
    fn end(&self) -> BoxFuture<'static, Result<(), ArriClientError>> {
        futures::future::ready(Ok(())).boxed()
    }
    fn cancel(&self, _: Option<&str>) {}
}

/// Creates a queue that a dispatcher pushes a call's responses into, and the stream that reads
/// them. The queue is meant for dispatchers: push responses, then [`ResponseQueue::end`] or
/// [`ResponseQueue::fail`] it.
pub fn response_queue() -> (ResponseQueue, ResponseReceiver) {
    let shared = Arc::new(Mutex::new(QueueState {
        items: VecDeque::new(),
        status: QueueStatus::Open,
        failure_read: false,
        waker: None,
    }));
    (
        ResponseQueue {
            shared: shared.clone(),
        },
        ResponseReceiver { shared },
    )
}

struct QueueState {
    items: VecDeque<CallResponse>,
    status: QueueStatus,
    /// The receiver has yielded the failure, so the stream is over
    failure_read: bool,
    waker: Option<Waker>,
}

enum QueueStatus {
    Open,
    Ended,
    Failed(ArriClientError),
}

/// The producer half of [`response_queue`]. Cheap to clone.
#[derive(Clone)]
pub struct ResponseQueue {
    shared: Arc<Mutex<QueueState>>,
}

impl ResponseQueue {
    /// Whether the call is still going: the queue was neither ended nor failed
    pub fn is_open(&self) -> bool {
        matches!(self.lock().status, QueueStatus::Open)
    }

    /// The error the queue failed with, if it did
    pub fn failure(&self) -> Option<ArriClientError> {
        match &self.lock().status {
            QueueStatus::Failed(err) => Some(err.clone()),
            _ => None,
        }
    }

    /// Does nothing once the queue was ended or failed
    pub fn push(&self, item: CallResponse) {
        let mut state = self.lock();
        if !matches!(state.status, QueueStatus::Open) {
            return;
        }
        state.items.push_back(item);
        wake(&mut state);
    }

    /// Does nothing once the queue was ended or failed
    pub fn end(&self) {
        let mut state = self.lock();
        if !matches!(state.status, QueueStatus::Open) {
            return;
        }
        state.status = QueueStatus::Ended;
        wake(&mut state);
    }

    /// Does nothing once the queue was ended or failed. Items already pushed are still read
    /// before the error.
    pub fn fail(&self, error: ArriClientError) {
        let mut state = self.lock();
        if !matches!(state.status, QueueStatus::Open) {
            return;
        }
        state.status = QueueStatus::Failed(error);
        wake(&mut state);
    }

    /// What sending input fails with once the call is over: the error it failed with, or
    /// `STREAM_CLOSED` if the server finished it
    pub fn call_over_error(&self) -> ArriClientError {
        self.failure().unwrap_or_else(|| {
            ArriClientError::new(
                ErrorCode::StreamClosed,
                "the server already finished the call",
            )
        })
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, QueueState> {
        self.shared.lock().unwrap_or_else(|e| e.into_inner())
    }
}

#[inline]
fn wake(state: &mut QueueState) {
    if let Some(waker) = state.waker.take() {
        waker.wake();
    }
}

/// The consumer half of [`response_queue`]
pub struct ResponseReceiver {
    shared: Arc<Mutex<QueueState>>,
}

impl Stream for ResponseReceiver {
    type Item = Result<CallResponse, ArriClientError>;

    fn poll_next(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        let mut state = self.shared.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(item) = state.items.pop_front() {
            return Poll::Ready(Some(Ok(item)));
        }
        match &state.status {
            QueueStatus::Open => {
                state.waker = Some(cx.waker().clone());
                Poll::Pending
            }
            QueueStatus::Ended => Poll::Ready(None),
            QueueStatus::Failed(_) if state.failure_read => Poll::Ready(None),
            QueueStatus::Failed(err) => {
                let err = err.clone();
                state.failure_read = true;
                Poll::Ready(Some(Err(err)))
            }
        }
    }
}

/// The app definition's `transports`: the server's transports in its order of preference, with
/// settings for each one's dispatcher
#[derive(Debug, Clone, Default, PartialEq)]
pub struct TransportDefinitions {
    entries: Vec<(String, TransportDefinition)>,
}

/// One transport's entry in the app definition
#[derive(Debug, Clone, Default, PartialEq)]
pub struct TransportDefinition {
    /// The kinds the server serves over this transport. Empty when the entry has none, which
    /// means it carries nothing.
    pub supported_kinds: Vec<RpcKind>,
    /// Every field of the entry, as the server's adapter wrote it (e.g. `prefix`, `path`)
    pub settings: serde_json::Map<String, serde_json::Value>,
}

impl TransportDefinition {
    /// A string setting of the entry, e.g. `prefix` or `path`
    pub fn setting_str(&self, key: &str) -> Option<&str> {
        self.settings.get(key).and_then(serde_json::Value::as_str)
    }
}

impl TransportDefinitions {
    pub fn new() -> Self {
        Self::default()
    }

    /// Reads the app definition's `transports` object, keeping its key order
    pub fn from_json(json: &str) -> Result<Self, serde_json::Error> {
        let mut deserializer = serde_json::Deserializer::from_str(json);
        let result = (&mut deserializer).deserialize_map(TransportsVisitor)?;
        deserializer.end()?;
        Ok(result)
    }

    /// Adds a transport after the ones already listed, or replaces its entry
    pub fn insert(&mut self, name: impl Into<String>, entry: TransportDefinition) {
        let name = name.into();
        match self.entries.iter_mut().find(|(n, _)| *n == name) {
            Some(existing) => existing.1 = entry,
            None => self.entries.push((name, entry)),
        }
    }

    pub fn get(&self, name: &str) -> Option<&TransportDefinition> {
        self.entries.iter().find(|(n, _)| n == name).map(|(_, e)| e)
    }

    pub fn contains(&self, name: &str) -> bool {
        self.get(name).is_some()
    }

    /// The transport names, in the server's order of preference
    pub fn names(&self) -> impl Iterator<Item = &str> {
        self.entries.iter().map(|(n, _)| n.as_str())
    }

    pub fn iter(&self) -> impl Iterator<Item = (&str, &TransportDefinition)> {
        self.entries.iter().map(|(n, e)| (n.as_str(), e))
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

struct TransportsVisitor;

impl<'de> Visitor<'de> for TransportsVisitor {
    type Value = TransportDefinitions;

    fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
        f.write_str("an object of transport entries")
    }

    fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<Self::Value, A::Error> {
        let mut result = TransportDefinitions::new();
        while let Some((name, value)) = map.next_entry::<String, serde_json::Value>()? {
            let serde_json::Value::Object(settings) = value else {
                continue;
            };
            let supported_kinds = settings
                .get("supportedKinds")
                .and_then(serde_json::Value::as_array)
                .map(|kinds| {
                    kinds
                        .iter()
                        .filter_map(|k| k.as_str().and_then(RpcKind::parse))
                        .collect()
                })
                .unwrap_or_default();
            result.insert(
                name,
                TransportDefinition {
                    supported_kinds,
                    settings,
                },
            );
        }
        Ok(result)
    }
}

/// What an [`ArriClientContext`](crate::ArriClientContext) hands each of its dispatchers in
/// [`RpcDispatcher::setup`]
#[derive(Debug, Clone, Copy)]
pub struct DispatcherSetup<'a> {
    /// This transport's entry in the app definition's `transports`, with the settings the server's
    /// adapter published (e.g. the WebSocket path). `None` when the definition doesn't list it.
    pub entry: Option<&'a TransportDefinition>,
    /// The client's base URL: where the server is
    pub base_url: Option<&'a str>,
    /// The client's idle timeout, for dispatchers that keep connections open. `None` keeps them
    /// open. Use it when the dispatcher's own option isn't set.
    pub idle_timeout: Option<Duration>,
}

/// Carries calls over one transport. The client side of a server's transport adapter.
///
/// Implement it to add a transport. Dispatchers are shared (`Arc<dyn RpcDispatcher>`), so they use
/// interior mutability for their connections.
pub trait RpcDispatcher: Send + Sync + 'static {
    /// Matches the server's transport adapter name (e.g. `http`, `ws`)
    fn transport(&self) -> &str;

    /// Called by each client context the dispatcher is given to, when the context is created and
    /// before any call, with the app definition's entry for this transport and the client's
    /// shared settings. Options passed to the dispatcher itself should win over these.
    ///
    /// Fail if the dispatcher can't work with what it's given (e.g. no address), so the mistake
    /// shows when the client is created rather than on the first call.
    fn setup(&self, setup: &DispatcherSetup<'_>) -> Result<(), DispatcherSetupError> {
        let _ = setup;
        Ok(())
    }

    /// Starts a call. Must not block: network I/O happens in the background, and the call's
    /// responses arrive on the returned [`DispatchedCall`].
    fn dispatch(&self, request: CallRequest) -> DispatchedCall;

    /// Cancel every call in progress and release connections. The dispatcher can still be used
    /// afterwards; it reconnects on the next call.
    fn close(&self) -> BoxFuture<'static, ()>;
}

/// Runs a future in the background. Dispatchers do their I/O on background tasks, so calls make
/// progress whether or not their futures are polled.
#[inline]
pub(crate) fn spawn(future: impl std::future::Future<Output = ()> + Send + 'static) {
    tokio::spawn(future);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn transports_keep_their_order() {
        let transports = TransportDefinitions::from_json(
            r#"{"ws":{"path":"/rpcs/arri/ws","supportedKinds":["unary","nope"]},"http":{"prefix":"/rpcs","supportedKinds":["unary","out_stream"]},"custom":{}}"#,
        )
        .unwrap();
        assert_eq!(
            transports.names().collect::<Vec<_>>(),
            vec!["ws", "http", "custom"]
        );
        assert_eq!(
            transports.get("ws").unwrap().supported_kinds,
            vec![RpcKind::Unary]
        );
        assert_eq!(
            transports.get("http").unwrap().setting_str("prefix"),
            Some("/rpcs")
        );
        assert!(transports.get("custom").unwrap().supported_kinds.is_empty());
    }

    #[tokio::test]
    async fn queue_reads_items_then_the_failure() {
        let (queue, mut receiver) = response_queue();
        queue.push(CallResponse::StreamStart(Default::default()));
        queue.fail(ArriClientError::cancelled(None));
        queue.push(CallResponse::StreamStart(Default::default()));
        assert!(matches!(
            receiver.next().await,
            Some(Ok(CallResponse::StreamStart(_)))
        ));
        assert_eq!(
            receiver.next().await.unwrap().unwrap_err().code,
            ErrorCode::Cancelled
        );
        assert!(!queue.is_open());
        assert_eq!(queue.call_over_error().code, ErrorCode::Cancelled);
    }
}
