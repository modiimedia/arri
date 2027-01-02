import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'dispatcher.dart';
import 'errors.dart';
import 'headers.dart';
import 'messages.dart';
import 'sse.dart';
import 'utils.dart';

const _connectionIdHeader = 'arri-connection-id';
const _sequenceHeader = 'arri-seq';

/// Headers HTTP manages itself. Never copied from response headers into Arri headers.
const _protectedHttpHeaders = {
  'connection',
  'content-encoding',
  'content-length',
  'content-type',
  'expect',
  'host',
  'keep-alive',
  'last-event-id',
  'proxy-authenticate',
  'proxy-authorization',
  'proxy-connection',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'cache-control',
  'x-accel-buffering',
  'date',
  'vary',
};

/// The HTTP binding's default rpc path: `users.getUser` → `/users/get-user`
String defaultRpcPath(String rpcName) {
  final disallowed = RegExp(r'[^A-Za-z0-9\-_~]');
  return '/${rpcName.split('.').map((part) => _kebabCase(part).replaceAll(disallowed, '')).join('/')}';
}

String _kebabCase(String input) {
  final words = input
      .replaceAllMapped(
        RegExp(r'([a-z0-9])([A-Z])'),
        (m) => '${m[1]} ${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'([A-Z]+)([A-Z][a-z])'),
        (m) => '${m[1]} ${m[2]}',
      )
      .split(RegExp(r'[\s_\-]+'))
      .where((word) => word.isNotEmpty);
  return words.map((word) => word.toLowerCase()).join('-');
}

class _ActiveCall {
  final void Function(String reason) cancel;
  _ActiveCall(this.cancel);
}

/// Sends calls over HTTP as described in the HTTP binding spec.
///
/// - Unary calls and output streams are a single `POST`. Output streams arrive as Server-Sent
///   Events.
/// - Input and bidirectional streams are split calls on a logical connection, which this
///   dispatcher opens when it first needs one, closes once it has had no split calls for
///   `idleTimeout`, and reopens if it expires.
class HttpDispatcher extends RpcDispatcher {
  @override
  final String transport;
  final String? _baseUrlOption;
  final String? _prefixOption;
  final http.Client? _httpClientOption;
  final String Function(String rpcName) _getRpcPath;
  late final IdleTimer _idleTimer;

  String? _baseUrl;
  String _prefix;
  bool _isSetUp = false;
  http.Client? _ownHttpClient;
  final _activeCalls = <_ActiveCall>{};
  Future<String>? _logicalConnection;

  /// The custom headers of the request that opened [_logicalConnection]. Sent again when
  /// disconnecting, since servers may bind a logical connection to whoever opened it.
  Map<String, String> _logicalConnectionHeaders = {};

  /// Never reused, as split calls require
  int _nextReqId = 1;
  int _splitCallsInProgress = 0;

  /// - [baseUrl]: the server's origin, plus any path a proxy in front of it adds (e.g.
  ///   `https://api.example.com`). Procedure paths from the app definition are relative to it.
  ///   Defaults to the client's `baseUrl`; required when the dispatcher is used on its own.
  /// - [prefix]: the server's HTTP adapter prefix. The binding's endpoints live under it
  ///   (`{prefix}/arri/connect`, ...), and so do procedure paths derived from the name when a
  ///   call has no `httpPath`. Defaults to the app definition's `transports.http.prefix`, or `""`.
  /// - [httpClient]: the client requests are sent with. Defaults to `http.Client()`, which this
  ///   dispatcher closes in [close]. A client you pass is never closed by the dispatcher.
  /// - [getRpcPath]: maps an rpc name to its path when a call has no `httpPath`. Must match the
  ///   server's. Defaults to [defaultRpcPath].
  /// - [name]: the transport name, matching the server's HTTP adapter.
  /// - [idleTimeout]: how long the logical connection that split calls use stays open with no split
  ///   calls in progress. The dispatcher then disconnects, and the next split call opens a new one.
  ///   `null` keeps it until [close], or until the server forgets it.
  HttpDispatcher({
    String? baseUrl,
    String? prefix,
    http.Client? httpClient,
    String Function(String rpcName)? getRpcPath,
    String name = 'http',
    Duration? idleTimeout = defaultIdleTimeout,
  })  : transport = name,
        _baseUrlOption = baseUrl,
        _prefixOption = prefix,
        _httpClientOption = httpClient,
        _getRpcPath = getRpcPath ?? defaultRpcPath,
        _baseUrl = baseUrl == null ? null : trimTrailingSlashes(baseUrl),
        _prefix = trimTrailingSlashes(prefix ?? '') {
    _idleTimer = IdleTimer(idleTimeout, (_) => _disconnect());
  }

  http.Client get _client =>
      _httpClientOption ?? (_ownHttpClient ??= http.Client());

  @override
  void setup(DispatcherSetup setup) {
    final base = _baseUrlOption ?? setup.baseUrl;
    if (base == null) {
      throw ArgumentError('The $transport transport needs a baseUrl');
    }
    final entryPrefix = setup.entry?['prefix'];
    final resolvedBase = trimTrailingSlashes(base);
    final prefix = trimTrailingSlashes(
      _prefixOption ?? (entryPrefix is String ? entryPrefix : ''),
    );
    if (_isSetUp) {
      if (resolvedBase != _baseUrl || prefix != _prefix) {
        throw StateError(
          "This $transport dispatcher is already set up for $_baseUrl$_prefix, so it can't also be used for $resolvedBase$prefix. Give each client its own dispatcher.",
        );
      }
      return;
    }
    _isSetUp = true;
    _baseUrl = resolvedBase;
    _prefix = prefix;
  }

  @override
  DispatchedCall dispatch(CallRequest request) {
    if (_baseUrl == null) {
      throw StateError(
        'The $transport transport needs a baseUrl. Pass one, or pass the dispatcher to a client that has one.',
      );
    }
    return request.kind.hasInputStream
        ? _dispatchSplitCall(request)
        : _dispatchSingleCall(request);
  }

  @override
  Future<void> close() async {
    for (final call in [..._activeCalls]) {
      call.cancel('dispatcher closed');
    }
    _idleTimer.stop();
    await _disconnect();
    _ownHttpClient?.close();
    _ownHttpClient = null;
  }

  /// Ends the logical connection, if there is one. The next split call opens a new one.
  Future<void> _disconnect() async {
    final connection = _logicalConnection;
    final openedWith = _logicalConnectionHeaders;
    _logicalConnection = null;
    if (connection == null) return;
    try {
      final connectionId = await connection;
      final request = http.Request('POST', _bindingUrl('/arri/disconnect'))
        ..headers.addAll(openedWith)
        ..headers[_connectionIdHeader] = connectionId;
      final response = await _client.send(request);
      await response.stream.drain<void>();
    } catch (_) {
      // the server forgets idle connections anyway
    }
  }

  /// Unary calls and output streams: one request carries the call
  DispatchedCall _dispatchSingleCall(CallRequest request) {
    final abort = Completer<void>();
    late final _ActiveCall call;
    late final ResponseQueue queue;
    void cancel([String? reason]) {
      if (!queue.isOpen) return;
      queue.fail(cancelledError(reason));
      if (!abort.isCompleted) abort.complete();
      _activeCalls.remove(call);
    }

    call = _ActiveCall(cancel);
    queue = ResponseQueue(onCancel: () => cancel('stopped reading the response'));
    _activeCalls.add(call);
    final httpRequest = http.AbortableRequest(
      'POST',
      _rpcUrl(request),
      abortTrigger: abort.future,
    )..headers.addAll(_callHeaders(request));
    final body = request.body;
    if (body != null && body.isNotEmpty) {
      httpRequest.headers['content-type'] =
          request.contentType ?? defaultContentType;
      httpRequest.bodyBytes = body;
    }
    void abortRequest() {
      if (!abort.isCompleted) abort.complete();
    }

    _client
        .send(httpRequest)
        .then((response) => _readResponse(request, response, queue, abortRequest))
        .catchError((Object err) => queue.fail(ArriError.from(err)))
        .whenComplete(() => _activeCalls.remove(call));
    return CallHandle(
      responses: queue.stream,
      send: (_) => Future.error(_notAnInputStream(request.rpcName)),
      end: () => Future.error(_notAnInputStream(request.rpcName)),
      cancel: cancel,
    );
  }

  /// Input and bidirectional streams: the call is started by one request, which receives the
  /// output, and its input is sent as separate requests on a logical connection.
  DispatchedCall _dispatchSplitCall(CallRequest request) {
    final abort = Completer<void>();
    final reqId = '${_nextReqId++}';
    final contentType = request.contentType ?? defaultContentType;
    // STREAM_START is always 0
    var nextSeq = 1;
    var isEnded = false;
    String? connectionId;
    late final _ActiveCall call;
    late final ResponseQueue queue;

    Future<void> sendMessage(ClientMessage msg, int? seq) async {
      final httpRequest = http.Request('POST', _bindingUrl('/arri/messages'))
        ..headers.addAll(_callHeaders(request))
        ..headers[_connectionIdHeader] = connectionId!;
      if (seq != null) httpRequest.headers[_sequenceHeader] = '$seq';
      httpRequest.bodyBytes = encodeMessage(msg);
      final response = await _client.send(httpRequest);
      if (response.statusCode != 204) throw await _readError(response);
      await response.stream.drain<void>();
    }

    var isDone = false;
    // the call is over, however it ended
    void done() {
      if (isDone) return;
      isDone = true;
      _activeCalls.remove(call);
      _splitCallsInProgress--;
      if (_splitCallsInProgress == 0) _idleTimer.start();
    }

    void cancel([String? reason]) {
      if (!queue.isOpen) return;
      queue.fail(cancelledError(reason));
      if (!abort.isCompleted) abort.complete();
      done();
      if (connectionId != null) {
        sendMessage(CancelMessage(reqId: reqId, reason: reason), null)
            .catchError((_) {});
      }
    }

    call = _ActiveCall(cancel);
    queue = ResponseQueue(onCancel: () => cancel('stopped reading the response'));
    _activeCalls.add(call);
    _splitCallsInProgress++;
    _idleTimer.stop();

    // Starts the call and sends STREAM_START. Completes once the server has accepted STREAM_START,
    // which also proves the logical connection is alive. If it expired nothing has run yet, so the
    // call is started again on a new connection.
    Future<void> start({bool isRetry = false}) async {
      final connection = _connect(request);
      connectionId = await connection;
      final attempt = Completer<void>();
      void abortAttempt() {
        if (!attempt.isCompleted) attempt.complete();
      }

      abort.future.then((_) => abortAttempt());
      final outputRequest = http.AbortableRequest(
        'POST',
        _rpcUrl(request),
        abortTrigger: attempt.future,
      )
        ..headers.addAll(_callHeaders(request))
        ..headers[_connectionIdHeader] = connectionId!
        ..headers['req-id'] = reqId;
      // don't wait for the output request: its response may not come until the call ends
      final output = _client.send(outputRequest);
      output.ignore();
      try {
        await sendMessage(
          StreamStartMessage(reqId: reqId, contentType: contentType),
          0,
        );
      } catch (err) {
        if (!isRetry && err is ArriError && err.type == 'UNKNOWN_CONNECTION') {
          abortAttempt();
          if (identical(_logicalConnection, connection)) {
            _logicalConnection = null;
          }
          return start(isRetry: true);
        }
        if (err is ArriError && err.code == ArriErrorCode.notFound) {
          // The call ended before it got its input, e.g. middleware rejected it. The output
          // request has the reason, and it is already complete.
          try {
            await _readResponse(request, await output, queue, abortAttempt);
          } catch (outputErr) {
            queue.fail(ArriError.from(outputErr));
          }
        }
        abortAttempt();
        rethrow;
      }
      output
          .then((response) =>
              _readResponse(request, response, queue, abortAttempt))
          .catchError((Object err) => queue.fail(ArriError.from(err)))
          .whenComplete(done);
    }

    final started = start();
    started.catchError((Object err) {
      queue.fail(ArriError.from(err));
      done();
    });

    // Sequence numbers are assigned in the order send() is called. The requests themselves go out
    // concurrently once the call has started, and the server puts them back in order.
    Future<void> enqueue(ClientMessage msg) async {
      final seq = nextSeq++;
      try {
        await started;
      } catch (_) {
        // the call failed to start, so the queue has the reason
        throw callOverError(queue.failure);
      }
      if (!queue.isOpen) throw callOverError(queue.failure);
      try {
        await sendMessage(msg, seq);
      } catch (err) {
        throw ArriError.from(err);
      }
    }

    return CallHandle(
      responses: queue.stream,
      send: (body) {
        if (isEnded) return Future.error(sendAfterEndError());
        return enqueue(StreamDataMessage(reqId: reqId, body: body));
      },
      end: () {
        if (isEnded) return Future.value();
        isEnded = true;
        return enqueue(StreamEndMessage(reqId: reqId));
      },
      cancel: cancel,
    );
  }

  Future<String> _connect(CallRequest request) {
    final existing = _logicalConnection;
    if (existing != null) return existing;
    _logicalConnectionHeaders = request.headers.toMap();
    final headers = _callHeaders(request);
    final connection = () async {
      final response = await _client.send(
        http.Request('POST', _bindingUrl('/arri/connect'))
          ..headers.addAll(headers),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw await _readError(response);
      }
      final Object? body;
      try {
        body = json.decode(await response.stream.bytesToString());
      } catch (err) {
        throw ArriError(
          ArriErrorCode.invalidResponse,
          message: 'connect response is not JSON',
          cause: err,
        );
      }
      final connectionId = body is Map ? body['connectionId'] : null;
      if (connectionId is! String) {
        throw const ArriError(
          ArriErrorCode.invalidResponse,
          message: 'connect response has no connectionId',
        );
      }
      return connectionId;
    }();
    _logicalConnection = connection;
    connection.then((_) {}, onError: (_) {
      if (identical(_logicalConnection, connection)) _logicalConnection = null;
    });
    return connection;
  }

  /// Turns the response that carries a call's output into messages
  Future<void> _readResponse(
    CallRequest request,
    http.StreamedResponse response,
    ResponseQueue queue,
    // abort the request, e.g. because it has gone silent
    void Function() abort,
  ) async {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return queue.fail(await _readError(response));
    }
    final contentType = response.headers['content-type'] ?? '';
    final isEventStream = _mediaType(contentType) == 'text/event-stream';
    if (!request.kind.hasOutputStream) {
      if (isEventStream) {
        abort();
        return queue.fail(
          ArriError(
            ArriErrorCode.invalidResponse,
            message:
                'expected a single response for "${request.rpcName}" but got an event stream',
          ),
        );
      }
      final body = await response.stream.toBytes();
      queue.add(
        OkMessage(
          reqId: '',
          contentType: contentType.isEmpty ? null : contentType,
          headers: _toArriHeaders(response.headers),
          body: body.isEmpty ? null : body,
        ),
      );
      return queue.close();
    }
    if (!isEventStream) {
      abort();
      return queue.fail(
        ArriError(
          ArriErrorCode.invalidResponse,
          message:
              'expected an event stream for "${request.rpcName}" but got "$contentType"',
          httpStatus: response.statusCode,
        ),
      );
    }
    queue.add(
      StreamStartMessage(reqId: '', headers: _toArriHeaders(response.headers)),
    );
    final watchdog = HeartbeatWatchdog((silentFor) {
      queue.fail(
        ArriError(
          ArriErrorCode.connectionError,
          message:
              'nothing received for ${silentFor.inMilliseconds}ms, more than $missedHeartbeatsBeforeDead heartbeat intervals',
        ),
      );
      abort();
    });
    watchdog.start(int.tryParse(response.headers['heartbeat-interval'] ?? ''));
    try {
      await _readEvents(response.stream, queue, watchdog);
    } finally {
      watchdog.stop();
    }
  }

  Future<void> _readEvents(
    Stream<List<int>> body,
    ResponseQueue queue,
    HeartbeatWatchdog watchdog,
  ) async {
    await for (final event in readSse(body)) {
      if (!queue.isOpen) return;
      watchdog.touch();
      switch (event.event) {
        case null || '' || 'message':
          queue.add(
            StreamDataMessage(reqId: '', msgId: event.id, body: event.data),
          );
        case 'STREAM_END':
          return queue.close();
        case 'ERROR':
          return queue.fail(
            ArriError.fromBody(event.data) ??
                ArriError(
                  ArriErrorCode.invalidResponse,
                  message: 'received an invalid ERROR event',
                  responseBody: event.dataString,
                ),
          );
        case 'HEARTBEAT':
          break;
      }
    }
    queue.fail(
      const ArriError(
        ArriErrorCode.connectionError,
        message: 'the stream ended before STREAM_END',
      ),
    );
  }

  Map<String, String> _callHeaders(CallRequest request) {
    final headers = <String, String>{};
    for (final entry in request.headers) {
      headers[entry.key] = entry.value;
    }
    final clientVersion = request.clientVersion;
    if (clientVersion != null && clientVersion.isNotEmpty) {
      headers['client-version'] = clientVersion;
    }
    final lastMsgId = request.lastMsgId;
    if (lastMsgId != null && lastMsgId.isNotEmpty) {
      headers['last-event-id'] = lastMsgId;
    }
    final accept = request.accept ?? request.contentType;
    if (request.kind.hasOutputStream) {
      headers['accept'] =
          accept != null ? 'text/event-stream, $accept' : 'text/event-stream';
    } else if (accept != null) {
      headers['accept'] = accept;
    }
    return headers;
  }

  Uri _rpcUrl(CallRequest request) =>
      _url(request.httpPath ?? '$_prefix${_getRpcPath(request.rpcName)}');

  /// One of the binding's own endpoints, e.g. `/arri/connect`
  Uri _bindingUrl(String path) => _url('$_prefix$path');

  Uri _url(String path) => Uri.parse('$_baseUrl$path');
}


Future<ArriError> _readError(http.StreamedResponse response) async {
  String text;
  try {
    text = await response.stream.bytesToString();
  } catch (_) {
    text = '';
  }
  return ArriError.fromBodyString(text, httpStatus: response.statusCode) ??
      ArriError(
        errorCodeFromHttpStatus(response.statusCode),
        message: '${response.statusCode} ${response.reasonPhrase ?? ''}'.trim(),
        httpStatus: response.statusCode,
        responseBody: text,
      );
}

ArriHeaders _toArriHeaders(Map<String, String> headers) {
  final result = ArriHeaders();
  for (final entry in headers.entries) {
    final key = entry.key.toLowerCase();
    if (_protectedHttpHeaders.contains(key) ||
        isReservedHeader(key) ||
        isBindingHeader(key)) {
      continue;
    }
    try {
      result.append(key, entry.value);
    } on ArgumentError {
      // not representable as an Arri header
    }
  }
  return result;
}

String _mediaType(String contentType) =>
    contentType.split(';').first.trim().toLowerCase();

StateError _notAnInputStream(String rpcName) =>
    StateError('"$rpcName" does not take a stream of inputs');
