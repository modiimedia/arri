import 'dart:async';
import 'dart:typed_data';

import 'errors.dart';
import 'headers.dart';
import 'kinds.dart';
import 'messages.dart';

/// One transport's entry in the app definition's `transports`: its `supportedKinds`, plus any
/// settings the server's adapter published (e.g. the WebSocket `path`). Kept as plain JSON so a
/// custom transport's settings reach its dispatcher without generator support.
typedef TransportDefinition = Map<String, Object?>;

/// The app definition's `transports`: the server's transports in its order of preference.
/// Generated clients include it.
typedef TransportDefinitions = Map<String, TransportDefinition>;

/// Everything a dispatcher needs to start a call. Bodies are bytes: dispatchers never encode or
/// decode, so the same dispatcher serves generated clients and raw callers alike.
class CallRequest {
  final String rpcName;
  final RpcKind kind;

  /// HTTP: the procedure's path from the app definition, prefix included, relative to the base
  /// URL. When null the HTTP dispatcher derives one from [rpcName].
  final String? httpPath;

  /// The INVOCATION body: the encoded input of a unary or output stream call. Calls with a stream
  /// input send their items with [DispatchedCall.send] instead.
  final Uint8List? body;

  /// The content type of [body], and of every input stream item. Null means `application/json`.
  final String? contentType;

  /// The content type to receive. Null means [contentType].
  final String? accept;

  /// Custom headers. These are Arri headers, so they mean the same thing on every transport.
  final ArriHeaders headers;
  final String? clientVersion;

  /// The id of the last stream item received, to resume an output stream
  final String? lastMsgId;

  CallRequest({
    required this.rpcName,
    required this.kind,
    this.httpPath,
    this.body,
    this.contentType,
    this.accept,
    ArriHeaders? headers,
    this.clientVersion,
    this.lastMsgId,
  }) : headers = headers ?? ArriHeaders();
}

/// A call a dispatcher has started
abstract interface class DispatchedCall {
  /// The messages the server sends for the call, in order (see [CallResponse]). The stream is done
  /// after `OK` or the server's `STREAM_END`. If the call fails (an `ERROR` from the server, a lost
  /// connection, a cancel) it emits an [ArriError] and is done.
  ///
  /// Single subscription. Cancelling the subscription before the stream is done cancels the call.
  Stream<CallResponse> get responses;

  /// Send one input stream item (input and bidirectional streams). Completes once the transport has
  /// accepted it. Items are delivered in the order `send` is called.
  ///
  /// Fails with an [ArriError]. Once the call is over it fails with the error the call failed
  /// with, or `STREAM_CLOSED` if the server finished it. After [end] it fails with
  /// `STREAM_CLOSED`.
  Future<void> send(Uint8List body);

  /// Finish the input stream. Does nothing if it was already ended. Once the call is over it fails
  /// like [send].
  Future<void> end();

  /// Abandon the call. [responses] then emits `CANCELLED`. Does nothing once the call has ended.
  void cancel([String? reason]);
}

/// What an `ArriClientContext` hands each of its dispatchers in [RpcDispatcher.setup]
class DispatcherSetup {
  /// This transport's entry in the app definition's `transports`, with the settings the server's
  /// adapter published (e.g. the WebSocket path). Null when the definition doesn't list it.
  final TransportDefinition? entry;

  /// The client's `baseUrl`: where the server is. Null when the client doesn't set one.
  final String? baseUrl;

  const DispatcherSetup({this.entry, this.baseUrl});
}

/// Carries calls over one transport. The client side of a server's transport adapter.
///
/// Extend it, or implement it, to add a transport of your own.
abstract class RpcDispatcher {
  /// Matches the server's transport adapter name (e.g. `http`, `ws`)
  String get transport;

  /// Called by each `ArriClientContext` the dispatcher is passed to, when the context is created
  /// and before any call, with the app definition's entry for this transport and the client's
  /// `baseUrl`. Options passed to the dispatcher itself should win over these.
  ///
  /// Throw if the dispatcher can't work with what it's given (e.g. no address), so the mistake
  /// shows when the client is created rather than on the first call.
  ///
  /// Does nothing unless overridden.
  void setup(DispatcherSetup setup) {}

  DispatchedCall dispatch(CallRequest request);

  /// Cancel every call in progress and release connections. The dispatcher can still be used
  /// afterwards; it reconnects on the next call.
  Future<void> close();
}

/// A call that failed before anything was sent, e.g. because the transport can't carry it
class FailedCall implements DispatchedCall {
  final ArriError error;

  FailedCall(this.error);

  @override
  Stream<CallResponse> get responses => Stream.error(error);

  @override
  Future<void> send(Uint8List body) => Future.error(error);

  @override
  Future<void> end() => Future.value();

  @override
  void cancel([String? reason]) {}
}
