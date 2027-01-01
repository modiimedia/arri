import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'dispatcher.dart';
import 'dispatcher_http.dart';
import 'dispatcher_ws.dart';
import 'errors.dart';
import 'headers.dart';
import 'kinds.dart';
import 'messages.dart';

/// Computes the headers sent with every call. Called again for each call (and each reconnect of an
/// output stream), so it can return fresh credentials.
typedef ArriHeadersFn = FutureOr<Map<String, String>> Function();

/// How a generated client encodes one procedure's input and decodes its output
class ProcedureCodec<TIn, TOut> {
  final String rpcName;

  /// HTTP: the procedure's path from the app definition
  final String? httpPath;

  /// Null means `application/json`
  final String? contentType;

  /// Returns null for procedures without an input
  final Uint8List? Function(TIn input) encodeInput;

  /// [body] is null for procedures without an output
  final TOut Function(Uint8List? body) decodeOutput;

  const ProcedureCodec({
    required this.rpcName,
    this.httpPath,
    this.contentType,
    required this.encodeInput,
    required this.decodeOutput,
  });

  /// A codec for JSON, built from a generated model's `toJsonString` and `fromJsonString`. Leave
  /// [inputToJsonString] out if the procedure has no input, and [outputFromJsonString] if it has
  /// no output.
  factory ProcedureCodec.json({
    required String rpcName,
    String? httpPath,
    String Function(TIn input)? inputToJsonString,
    TOut Function(String json)? outputFromJsonString,
  }) {
    return ProcedureCodec(
      rpcName: rpcName,
      httpPath: httpPath,
      encodeInput: inputToJsonString == null
          ? (_) => null
          : (input) => utf8.encode(inputToJsonString(input)),
      decodeOutput: outputFromJsonString == null
          ? (_) => null as TOut
          : (body) =>
              outputFromJsonString(body == null ? '' : utf8.decode(body)),
    );
  }
}

/// Holds what a generated client and its services share: configuration and connections. Calls are
/// made through it.
class ArriClientContext {
  final String? _baseUrl;
  final String? _transport;
  final ArriHeadersFn? _headers;
  final void Function(ArriError error)? _onError;
  final bool _autoReconnect;
  final Duration? _timeout;
  final _dispatchers = <String, RpcDispatcher>{};

  /// The default of a call's `timeout`: use the client's timeout. Leave `timeout` out rather
  /// than passing this. `null` turns the client's timeout off for one call.
  ///
  /// Dart can't tell an argument left out from one passed as `null`, so the default is this
  /// stand-in instead. It's never used as a timeout.
  static const useClientTimeout = Duration(microseconds: -1);

  /// Sent as `client-version`
  final String? clientVersion;

  /// The app definition's `transports`. It decides which transport each call uses by default, and
  /// dispatchers read their entries in [RpcDispatcher.setup]. Only the built-in transports listed
  /// here are used: a call on one the server doesn't list fails without connecting. Dispatchers
  /// passed in `dispatchers` are always used.
  final TransportDefinitions transports;

  /// - [baseUrl]: the server's origin (e.g. `https://api.example.com`), plus any path a proxy in
  ///   front of it adds. Paths from the app definition are relative to it.
  /// - [transport]: the transport every call uses unless it says otherwise: `http`, `ws`, or the
  ///   name of one of [dispatchers]. Calls fail rather than switch to another transport if this
  ///   one can't carry them. Leave it null to let the app definition decide: each call uses the
  ///   first of the server's transports, in the order it lists them, that this client can use and
  ///   that carries the call's kind.
  /// - [headers]: headers sent with every call. Called for each call, so it can return a fresh
  ///   access token.
  /// - [dispatchers]: dispatchers for transports other than the built-in ones, or built-in ones
  ///   configured your way (e.g. `HttpDispatcher(httpClient: ...)`, `WsDispatcher(idleTimeout:
  ///   null)`). One with the same `transport` name as a built-in one replaces it. The built-in
  ///   `http` and `ws` dispatchers are otherwise created when first needed, if the app definition
  ///   lists them. Each is set up with its entry from the app definition and [baseUrl] when the
  ///   context is created.
  /// - [onError]: called with every error a call fails with, before the call reports it. Not
  ///   called for `CANCELLED`, which only comes from this client (you cancelled the call, or
  ///   closed the client), or for a lost connection an output stream reconnects after.
  /// - [autoReconnect]: reconnect output streams that lose their connection (`CONNECTION_ERROR`)
  ///   or that the server can't continue for now (`UNAVAILABLE`). The stream is called again with
  ///   the id of the last item received, and [headers] is called again. Input and bidirectional
  ///   streams never reconnect, since the input already sent can't be replayed.
  /// - [timeout]: fail unary calls and input streams that haven't finished in time with `TIMEOUT`.
  ///   The call is cancelled, so the server stops working on it. A call's own `timeout` overrides
  ///   this. Output and bidirectional streams have no timeout: heartbeats detect lost connections.
  ///   Null means no timeout.
  /// - [clientVersion] and [transports]: from the app definition. Generated clients pass them.
  ArriClientContext({
    String? baseUrl,
    String? transport,
    ArriHeadersFn? headers,
    List<RpcDispatcher> dispatchers = const [],
    void Function(ArriError error)? onError,
    bool autoReconnect = true,
    Duration? timeout,
    this.clientVersion,
    required this.transports,
  })  : _baseUrl = baseUrl,
        _transport = transport,
        _headers = headers,
        _onError = onError,
        _autoReconnect = autoReconnect,
        _timeout = timeout {
    for (final dispatcher in dispatchers) {
      _dispatchers[dispatcher.transport] = dispatcher;
    }
    for (final dispatcher in _dispatchers.values) {
      dispatcher.setup(_dispatcherSetup(dispatcher.transport));
    }
    // Calls that don't name a transport need one. Without it no call could work, so fail here
    // rather than on every call
    final defaultTransport = _transport ?? _firstUsableTransport();
    if (defaultTransport == null) throw ArgumentError(_noUsableTransport());
    final missing = _missingDispatcher(defaultTransport);
    if (missing != null) throw ArgumentError(missing);
  }

  DispatcherSetup _dispatcherSetup(String transport) =>
      DispatcherSetup(entry: transports[transport], baseUrl: _baseUrl);

  /// The transport a call of [kind] uses: the one asked for ([requested], or else the client's
  /// `transport`), or else the first of the app definition's transports that this client can use
  /// and that carries [kind]. Throws an [ArriError] if no transport can carry it.
  String chooseTransport(RpcKind kind, String rpcName, [String? requested]) {
    final explicit = requested ?? _transport;
    if (explicit != null) {
      if (!_carries(explicit, kind)) {
        throw _unsupportedKind(rpcName, explicit, kind);
      }
      return explicit;
    }
    final usable = transports.keys.where(_canUse).toList();
    for (final transport in usable) {
      if (_carries(transport, kind)) return transport;
    }
    if (usable.isEmpty) {
      throw ArriError(ArriErrorCode.unimplemented, message: _noUsableTransport());
    }
    throw _unsupportedKind(rpcName, usable.first, kind);
  }

  /// The dispatcher for a transport, created when first needed. Defaults to the transport calls
  /// use when they don't say: the client's `transport`, or else the first of the app
  /// definition's transports that this client can use.
  RpcDispatcher getDispatcher([String? transport]) {
    transport ??= _transport ?? _firstUsableTransport();
    if (transport == null) {
      throw ArriError(ArriErrorCode.unimplemented, message: _noUsableTransport());
    }
    final existing = _dispatchers[transport];
    if (existing != null) return existing;
    final missing = _missingDispatcher(transport);
    if (missing != null) {
      throw ArriError(ArriErrorCode.unimplemented, message: missing);
    }
    final dispatcher = transport == 'http' ? HttpDispatcher() : WsDispatcher();
    dispatcher.setup(_dispatcherSetup(transport));
    _dispatchers[transport] = dispatcher;
    return dispatcher;
  }

  /// Why this client has no dispatcher for [transport] and can't create one, if it can't
  String? _missingDispatcher(String transport) {
    if (_dispatchers.containsKey(transport)) return null;
    if (transport != 'http' && transport != 'ws') {
      return 'No dispatcher for transport "$transport". Pass one in the dispatchers option.';
    }
    if (!transports.containsKey(transport)) {
      final offered = transports.keys.map((t) => '"$t"').join(', ');
      return 'The server doesn\'t offer the "$transport" transport. Its app definition lists ${offered.isEmpty ? 'none' : offered}.';
    }
    if (_baseUrl == null) {
      return 'The "$transport" transport needs a baseUrl. Set baseUrl, or pass a dispatcher for it in the dispatchers option.';
    }
    return null;
  }

  /// Whether the server serves [kind] over [transport], as far as the definition says. Transports
  /// it doesn't list aren't restricted here: [getDispatcher] decides whether they can be used.
  bool _carries(String transport, RpcKind kind) {
    final entry = transports[transport];
    if (entry == null) return true;
    // an entry without supportedKinds isn't valid. Assume nothing rather than everything
    final supported = entry['supportedKinds'];
    return supported is List && supported.contains(kind.serialValue);
  }

  /// Whether this client has, or can create, a dispatcher for [transport]
  bool _canUse(String transport) {
    if (_dispatchers.containsKey(transport)) return true;
    if (transport == 'http' || transport == 'ws') return _baseUrl != null;
    return false;
  }

  String? _firstUsableTransport() {
    for (final transport in transports.keys) {
      if (_canUse(transport)) return transport;
    }
    return null;
  }

  ArriError _unsupportedKind(String rpcName, String transport, RpcKind kind) =>
      unsupportedKindError(
        rpcName,
        transport: transport,
        kind: kind,
        availableTransports:
            transports.keys.where((t) => _carries(t, kind)).toList(),
      );

  String _noUsableTransport() {
    final offered = transports.keys.map((t) => '"$t"').join(', ');
    return offered.isEmpty
        ? "The server's app definition lists no transports"
        : "This client can't use any of the server's transports ($offered). Set baseUrl, or pass a dispatcher for one of them in the dispatchers option.";
  }

  /// Passes [error] to `onError`, unless it's `CANCELLED`
  void _report(ArriError error) {
    if (error.code != ArriErrorCode.cancelled) _onError?.call(error);
  }

  /// Cancel every call in progress and close connections. The client can still be used
  /// afterwards.
  Future<void> close() async {
    await Future.wait(_dispatchers.values.map((d) => d.close()));
  }

  /// A call with one input and one output.
  ///
  /// - [headers] are merged over the client's headers.
  /// - Completing [abortTrigger] cancels the call, which then fails with `CANCELLED`.
  /// - [timeout] overrides the client's. `null` turns the client's timeout off for this call.
  /// - [transport] overrides the client's transport for this call.
  Future<TOut> unary<TIn, TOut>(
    ProcedureCodec<TIn, TOut> codec,
    TIn input, {
    Map<String, String>? headers,
    Duration? timeout = useClientTimeout,
    Future<void>? abortTrigger,
    String? transport,
  }) async {
    final TOut output;
    try {
      final call = _dispatch(
        RpcKind.unary,
        codec,
        headers: headers,
        transport: transport,
        body: codec.encodeInput(input),
      );
      _onAbort(abortTrigger, () => call.cancel('abortTrigger completed'));
      final body = await _withTimeout(_result(call), _timeoutFor(timeout), call);
      output = _decode(codec, body);
    } catch (err) {
      final error = ArriError.from(err);
      _report(error);
      throw error;
    }
    return output;
  }

  /// A call with one input and a stream of outputs. See [ArriOutputStream].
  ///
  /// - [lastMsgId] resumes a stream after this item.
  /// - [autoReconnect] overrides the client's for this stream.
  /// - [onOpen] is called each time the server starts the stream, including after reconnecting.
  ArriOutputStream<TOut> outStream<TIn, TOut>(
    ProcedureCodec<TIn, TOut> codec,
    TIn input, {
    Map<String, String>? headers,
    Future<void>? abortTrigger,
    String? transport,
    String? lastMsgId,
    bool? autoReconnect,
    void Function()? onOpen,
  }) {
    final body = codec.encodeInput(input);
    return ArriOutputStream._(
      start: (resumeAfter) => _dispatch(
        RpcKind.outStream,
        codec,
        headers: headers,
        transport: transport,
        lastMsgId: resumeAfter ?? lastMsgId,
        body: body,
      ),
      decode: (body) => _decode(codec, body),
      abortTrigger: abortTrigger,
      onOpen: onOpen,
      onClientError: _onError,
      autoReconnect: autoReconnect ?? _autoReconnect,
    );
  }

  /// A call with a stream of inputs and one output. See [ArriInputStreamCall].
  ///
  /// [timeout] runs until the result arrives. It overrides the client's, and `null` turns the
  /// client's off for this call.
  ArriInputStreamCall<TIn, TOut> inStream<TIn, TOut>(
    ProcedureCodec<TIn, TOut> codec, {
    Map<String, String>? headers,
    Duration? timeout = useClientTimeout,
    Future<void>? abortTrigger,
    String? transport,
  }) {
    final call = _dispatch(
      RpcKind.inStream,
      codec,
      headers: headers,
      transport: transport,
    );
    _onAbort(abortTrigger, () => call.cancel('abortTrigger completed'));
    // The dispatcher only knows the call was cancelled. send() fails with TIMEOUT, like result
    ArriError? timeoutError;
    final result = _withTimeout(
      _result(call),
      _timeoutFor(timeout),
      call,
      onTimeout: (error) => timeoutError = error,
    ).then((body) => _decode(codec, body)).catchError((Object err) {
      final error = ArriError.from(err);
      _report(error);
      throw error;
    });
    // callers may only look at end(); don't report the failure as unhandled too
    result.ignore();
    return ArriInputStreamCall._(
      send: (item) async {
        try {
          await call.send(_encodeItem(codec, item));
        } catch (err) {
          throw timeoutError ?? ArriError.from(err);
        }
      },
      end: () async {
        try {
          await call.end();
        } catch (err) {
          // If the server already responded (e.g. it stopped reading early), that response is
          // the answer
          return Future.any([result, Future<TOut>.error(err)]);
        }
        return result;
      },
      result: result,
      cancel: call.cancel,
    );
  }

  /// A call with a stream of inputs and a stream of outputs. See [ArriDuplexStreamCall].
  ArriDuplexStreamCall<TIn, TOut> duplexStream<TIn, TOut>(
    ProcedureCodec<TIn, TOut> codec, {
    Map<String, String>? headers,
    Future<void>? abortTrigger,
    String? transport,
    void Function()? onOpen,
  }) {
    final call = _dispatch(
      RpcKind.duplexStream,
      codec,
      headers: headers,
      transport: transport,
    );
    return ArriDuplexStreamCall._(
      call: call,
      encode: (item) => _encodeItem(codec, item),
      decode: (body) => _decode(codec, body),
      abortTrigger: abortTrigger,
      onOpen: onOpen,
      onClientError: _onError,
    );
  }

  Duration? _timeoutFor(Duration? callTimeout) =>
      identical(callTimeout, useClientTimeout) ? _timeout : callTimeout;

  /// Resolves the headers (which may be async), then dispatches the call. Never throws: a call
  /// that can't start fails with its reason.
  DispatchedCall _dispatch(
    RpcKind kind,
    ProcedureCodec<dynamic, dynamic> codec, {
    Map<String, String>? headers,
    String? transport,
    String? lastMsgId,
    Uint8List? body,
  }) {
    final RpcDispatcher dispatcher;
    try {
      dispatcher =
          getDispatcher(chooseTransport(kind, codec.rpcName, transport));
    } catch (err) {
      // fails like any other call, whichever kind it is
      return FailedCall(ArriError.from(err));
    }
    DispatchedCall start(Map<String, String> clientHeaders) {
      final merged = ArriHeaders.from(clientHeaders);
      if (headers != null) {
        for (final entry in headers.entries) {
          merged[entry.key] = entry.value;
        }
      }
      return dispatcher.dispatch(
        CallRequest(
          rpcName: codec.rpcName,
          httpPath: codec.httpPath,
          kind: kind,
          body: body,
          contentType: codec.contentType,
          headers: merged,
          clientVersion: clientVersion == null || clientVersion!.isEmpty
              ? null
              : clientVersion,
          lastMsgId: lastMsgId,
        ),
      );
    }

    try {
      final resolved = _headers?.call() ?? const <String, String>{};
      if (resolved is Future<Map<String, String>>) {
        return _DeferredCall(
          resolved.then(start).catchError(
                (Object err) => FailedCall(ArriError.from(err)),
              ),
        );
      }
      return start(resolved);
    } catch (err) {
      return FailedCall(ArriError.from(err));
    }
  }
}

void _onAbort(Future<void>? abortTrigger, void Function() onAbort) {
  abortTrigger?.then((_) => onAbort(), onError: (_) => onAbort());
}

/// Fails with `TIMEOUT` and cancels [call] if [future] hasn't completed within [timeout]
Future<T> _withTimeout<T>(
  Future<T> future,
  Duration? timeout,
  DispatchedCall call, {
  void Function(ArriError error)? onTimeout,
}) {
  if (timeout == null) return future;
  return future.timeout(
    timeout,
    onTimeout: () {
      final error = ArriError(
        ArriErrorCode.timeout,
        message: 'the call did not finish within ${timeout.inMilliseconds}ms',
      );
      onTimeout?.call(error);
      call.cancel('timed out after ${timeout.inMilliseconds}ms');
      throw error;
    },
  );
}

Future<Uint8List?> _result(DispatchedCall call) async {
  await for (final msg in call.responses) {
    if (msg is OkMessage) return msg.body;
  }
  throw const ArriError(
    ArriErrorCode.invalidResponse,
    message: 'the call ended without a result',
  );
}

TOut _decode<TOut>(ProcedureCodec<dynamic, TOut> codec, Uint8List? body) {
  try {
    return codec.decodeOutput(body);
  } catch (err) {
    throw ArriError(
      ArriErrorCode.invalidResponse,
      message: 'could not decode the output of "${codec.rpcName}": $err',
      cause: err,
    );
  }
}

Uint8List _encodeItem<TIn>(ProcedureCodec<TIn, dynamic> codec, TIn item) =>
    codec.encodeInput(item) ?? Uint8List(0);

/// A call that may still be waiting on async headers before it's dispatched
class _DeferredCall implements DispatchedCall {
  late final Future<DispatchedCall> _ready;
  bool _isCancelled = false;
  String? _cancelReason;

  _DeferredCall(Future<DispatchedCall> call) {
    _ready = call.then((started) {
      if (_isCancelled) started.cancel(_cancelReason);
      return started;
    });
  }

  @override
  Stream<CallResponse> get responses {
    late final StreamController<CallResponse> controller;
    StreamSubscription<CallResponse>? inner;
    controller = StreamController<CallResponse>(
      onListen: () {
        _ready.then((started) {
          if (controller.isClosed) return;
          inner = started.responses.listen(
            controller.add,
            onError: controller.addError,
            onDone: controller.close,
          );
          if (controller.isPaused) inner!.pause();
        });
      },
      onPause: () => inner?.pause(),
      onResume: () => inner?.resume(),
      onCancel: () {
        final subscription = inner;
        if (subscription != null) return subscription.cancel();
        cancel('stopped reading the response');
        return null;
      },
    );
    return controller.stream;
  }

  @override
  Future<void> send(Uint8List body) =>
      _ready.then((started) => started.send(body));

  @override
  Future<void> end() => _ready.then((started) => started.end());

  @override
  void cancel([String? reason]) {
    if (!_isCancelled) {
      _isCancelled = true;
      _cancelReason = reason;
    }
    _ready.then((started) => started.cancel(reason));
  }
}

/// Errors an output stream reconnects after
const _reconnectErrorCodes = {
  ArriErrorCode.connectionError,
  ArriErrorCode.unavailable,
};
const _reconnectInitialDelayMs = 100;
const _reconnectMaxDelayMs = 5000;
final _random = Random();

/// How long to wait before reconnect attempt [attempt] (1 for the first). Doubles each time, with
/// jitter so clients that lost the same server don't all come back at once.
Duration _reconnectDelay(int attempt) {
  final delay = min(
    _reconnectInitialDelayMs * pow(2, attempt - 1),
    _reconnectMaxDelayMs,
  ).toDouble();
  return Duration(
    milliseconds: (delay / 2 + _random.nextDouble() * delay / 2).round(),
  );
}

/// A stream of outputs. The call starts right away; items wait until you listen.
///
/// - Listen (or `await for`) to receive items. The stream can be listened to once. Cancelling the
///   subscription (or `break`ing out of the loop) cancels the call.
/// - [cancel] cancels the call and ends the stream quietly: listeners get `onDone`, not an error.
/// - If the call fails the stream emits an [ArriError] and is done. Output streams reconnect
///   after `CONNECTION_ERROR` and `UNAVAILABLE` unless `autoReconnect` is false.
class ArriOutputStream<T> extends Stream<T> {
  final DispatchedCall Function(String? resumeAfter) _start;
  final T Function(Uint8List? body) _decode;
  final void Function()? _onOpen;
  final void Function(ArriError error)? _onClientError;
  final bool _autoReconnect;
  late final StreamController<T> _controller;
  late DispatchedCall _call;
  StreamSubscription<CallResponse>? _subscription;
  Timer? _reconnectTimer;
  String? _lastMsgId;
  int _failedAttempts = 0;
  bool _isCancelledLocally = false;
  bool _isFinished = false;

  ArriOutputStream._({
    required DispatchedCall Function(String? resumeAfter) start,
    required T Function(Uint8List? body) decode,
    required Future<void>? abortTrigger,
    required void Function()? onOpen,
    required void Function(ArriError error)? onClientError,
    required bool autoReconnect,
  })  : _start = start,
        _decode = decode,
        _onOpen = onOpen,
        _onClientError = onClientError,
        _autoReconnect = autoReconnect {
    _controller = StreamController<T>(
      onListen: () {
        if (!_isFinished) _listenToCall();
      },
      onPause: () => _subscription?.pause(),
      onResume: () => _subscription?.resume(),
      onCancel: () {
        if (_isFinished) return;
        _isCancelledLocally = true;
        _call.cancel('stopped reading the stream');
        _finish();
      },
    );
    _call = start(null);
    _onAbort(abortTrigger, () => cancel('abortTrigger completed'));
  }

  /// The id of the last item received. Pass it as `lastMsgId` to resume.
  String? get lastMsgId => _lastMsgId;

  /// Cancel the call. The stream ends quietly.
  void cancel([String? reason]) {
    if (_isFinished) return;
    _isCancelledLocally = true;
    _call.cancel(reason);
    _finish();
  }

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _controller.stream.listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  void _listenToCall() {
    final subscription = _call.responses.listen(
      (msg) {
        switch (msg) {
          case StreamStartMessage():
            _failedAttempts = 0;
            _onOpen?.call();
          case StreamDataMessage(:final msgId, :final body):
            if (msgId != null) _lastMsgId = msgId;
            final T item;
            try {
              item = _decode(body);
            } catch (err) {
              // a decode failure ends the stream
              _fail(ArriError.from(err));
              return;
            }
            _controller.add(item);
          case OkMessage():
            break;
        }
      },
      onError: (Object err) {
        _subscription = null;
        _handleError(ArriError.from(err));
      },
      onDone: () {
        _subscription = null;
        _finish();
      },
      cancelOnError: true,
    );
    _subscription = subscription;
    if (_controller.isPaused) subscription.pause();
  }

  void _handleError(ArriError error) {
    if (_isFinished) return;
    if (_isCancelledLocally) return _finish();
    if (!_autoReconnect || !_reconnectErrorCodes.contains(error.code)) {
      return _fail(error);
    }
    _failedAttempts++;
    _reconnectTimer = Timer(_reconnectDelay(_failedAttempts), () {
      _reconnectTimer = null;
      if (_isFinished) return;
      _call = _start(_lastMsgId);
      _listenToCall();
    });
  }

  void _fail(ArriError error) {
    if (_isFinished) return;
    _call.cancel(error.message);
    if (error.code != ArriErrorCode.cancelled) _onClientError?.call(error);
    _controller.addError(error);
    _finish();
  }

  void _finish() {
    if (_isFinished) return;
    _isFinished = true;
    _reconnectTimer?.cancel();
    _subscription?.cancel();
    _subscription = null;
    _controller.close();
  }
}

/// A call with a stream of inputs and one output
class ArriInputStreamCall<TIn, TOut> {
  final Future<void> Function(TIn item) _send;
  final Future<TOut> Function() _end;
  final void Function([String? reason]) _cancel;

  /// The output. The server may respond before the input is finished.
  final Future<TOut> result;

  ArriInputStreamCall._({
    required Future<void> Function(TIn item) send,
    required Future<TOut> Function() end,
    required this.result,
    required void Function([String? reason]) cancel,
  })  : _send = send,
        _end = end,
        _cancel = cancel;

  /// Completes once the item has been handed to the transport. Fails with `STREAM_CLOSED` after
  /// [end], or with the call's error once the call has failed.
  Future<void> send(TIn item) => _send(item);

  /// Finish the input and wait for the output
  Future<TOut> end() => _end();

  /// Abandon the call. [result] fails with `CANCELLED`.
  void cancel([String? reason]) => _cancel(reason);
}

/// A call with a stream of inputs and a stream of outputs. Listen to it like an [ArriOutputStream].
/// It never reconnects.
class ArriDuplexStreamCall<TIn, TOut> extends ArriOutputStream<TOut> {
  final DispatchedCall _dispatched;
  final Uint8List Function(TIn item) _encode;

  ArriDuplexStreamCall._({
    required DispatchedCall call,
    required Uint8List Function(TIn item) encode,
    required super.decode,
    required super.abortTrigger,
    required super.onOpen,
    required super.onClientError,
  })  : _dispatched = call,
        _encode = encode,
        super._(start: (_) => call, autoReconnect: false);

  /// Completes once the item has been handed to the transport
  Future<void> send(TIn item) => _dispatched.send(_encode(item));

  /// Finish the input. Outputs may keep arriving.
  Future<void> end() => _dispatched.end();
}
