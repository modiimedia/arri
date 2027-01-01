import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'dispatcher.dart';
import 'errors.dart';
import 'messages.dart';
import 'utils.dart';

/// The WebSocket subprotocol for this protocol version. See the WebSocket binding spec.
const websocketSubprotocol = 'arrirpc.$protocolVersion';

/// Where servers accept WebSocket upgrades unless the app definition says otherwise
const defaultWebsocketPath = '/arri/ws';

/// Opens a WebSocket. [WebSocketChannel.connect] by default.
typedef WebSocketConnector = WebSocketChannel Function(
  Uri url,
  Iterable<String> protocols,
);

WebSocketChannel _defaultConnect(Uri url, Iterable<String> protocols) =>
    WebSocketChannel.connect(url, protocols: protocols);

class _WsCall {
  final ResponseQueue queue;
  final void Function(String reason) cancel;
  _WsCall(this.queue, this.cancel);
}

/// One WebSocket and the calls on it
class _Socket {
  final calls = <String, _WsCall>{};
  late final Future<void> opened;
  bool isGoingAway = false;
  bool isClosed = false;
  int _nextReqId = 1;

  /// A connection-level ERROR that was the last message received. If the socket closes right after
  /// one, the server rejected the connection, and its calls fail with that error.
  ArriError? _rejection;
  late final WebSocketChannel _channel;
  late final HeartbeatWatchdog _watchdog;
  late final IdleTimer _idleTimer;
  final void Function(_Socket socket) _onClosed;

  _Socket(
    Uri url,
    WebSocketConnector connect,
    Duration? idleTimeout,
    this._onClosed,
  ) {
    _watchdog = HeartbeatWatchdog(
      (silentFor) => close(
        1000,
        'nothing received for ${silentFor.inMilliseconds}ms, more than $missedHeartbeatsBeforeDead heartbeat intervals',
      ),
    );
    _idleTimer = IdleTimer(
      idleTimeout,
      (idleFor) => close(1000, 'no calls for ${idleFor.inMilliseconds}ms'),
    );
    _channel = connect(url, const [websocketSubprotocol]);
    opened = _channel.ready.then(
      (_) {},
      onError: (Object err) {
        final error = ArriError(
          ArriErrorCode.connectionError,
          message: 'WebSocket failed to open: $err',
          cause: err,
        );
        _handleClosed(error);
        throw error;
      },
    );
    opened.ignore();
    _channel.stream.listen(
      _handleMessage,
      onError: (Object err) {},
      onDone: () {
        final code = _channel.closeCode;
        final reason = _channel.closeReason;
        final reasonSuffix =
            reason != null && reason.isNotEmpty ? ': $reason' : '';
        _handleClosed(
          _rejection ??
              ArriError(
                ArriErrorCode.connectionError,
                message: 'WebSocket closed (code $code)$reasonSuffix',
                data: {'closeCode': code, 'closeReason': reason},
              ),
        );
      },
    );
  }

  bool get isUsable => !isClosed && !isGoingAway;

  String allocateReqId() => '${_nextReqId++}';

  /// A call has started on this socket
  void track(String reqId, _WsCall call) {
    calls[reqId] = call;
    _idleTimer.stop();
  }

  /// Sends once the socket is open. Messages are sent in the order this is called.
  Future<void> send(ClientMessage msg) async {
    await opened;
    if (isClosed) {
      throw const ArriError(
        ArriErrorCode.connectionError,
        message: 'WebSocket is closed',
      );
    }
    _channel.sink.add(encodeMessage(msg));
  }

  /// The call is over. Closes the socket if it's draining after a GOAWAY, and otherwise starts
  /// the idle timeout once no calls are left.
  void release(String reqId) {
    if (calls.remove(reqId) == null || calls.isNotEmpty) return;
    if (isGoingAway) {
      close();
    } else {
      _idleTimer.start();
    }
  }

  void close([int code = 1000, String reason = 'client closed the connection']) {
    if (isClosed) return;
    _channel.sink.close(code, reason).ignore();
    _handleClosed(ArriError(ArriErrorCode.connectionError, message: reason));
  }

  void _handleClosed(ArriError error) {
    if (isClosed) return;
    isClosed = true;
    _watchdog.stop();
    _idleTimer.stop();
    for (final call in calls.values) {
      call.queue.fail(error);
    }
    calls.clear();
    _onClosed(this);
  }

  void _handleMessage(dynamic data) {
    _watchdog.touch();
    final Uint8List bytes;
    if (data is String) {
      bytes = utf8.encode(data);
    } else if (data is Uint8List) {
      bytes = data;
    } else if (data is List<int>) {
      bytes = Uint8List.fromList(data);
    } else {
      return;
    }
    final ServerMessage msg;
    try {
      msg = parseServerMessage(bytes);
    } on MessageParseException catch (err) {
      // The server sent something unreadable. Its call (if we can tell) can't continue.
      final reqId = err.reqId;
      if (reqId != null) {
        _finish(
          reqId,
          ArriError(ArriErrorCode.invalidResponse, message: err.message),
        );
      }
      return;
    }
    _rejection = msg is ErrorMessage && msg.reqId == null
        ? (ArriError.fromBody(msg.body) ??
            const ArriError(
              ArriErrorCode.invalidResponse,
              message: 'received an invalid ERROR message',
            ))
        : null;
    _route(msg);
  }

  void _route(ServerMessage msg) {
    switch (msg) {
      case GoAwayMessage():
        isGoingAway = true;
        if (calls.isEmpty) close();
      case ConnectionStartMessage(:final heartbeatInterval):
        _watchdog.start(heartbeatInterval);
      case HeartbeatMessage():
        break;
      case ErrorMessage(:final reqId):
        // Without a req-id it's about the connection, not a call. If the socket closes next, it's
        // why (see _rejection)
        if (reqId == null) return;
        _finish(
          reqId,
          ArriError.fromBody(msg.body) ??
              const ArriError(
                ArriErrorCode.invalidResponse,
                message: 'received an invalid ERROR message',
              ),
        );
      case OkMessage(:final reqId):
        calls[reqId]?.queue.add(msg);
        _finish(reqId);
      case StreamStartMessage(:final reqId):
        calls[reqId]?.queue.add(msg);
      case StreamDataMessage(:final reqId):
        calls[reqId]?.queue.add(msg);
      case StreamEndMessage(:final reqId):
        _finish(reqId);
    }
  }

  void _finish(String reqId, [ArriError? error]) {
    final call = calls[reqId];
    if (call == null) return;
    if (error != null) {
      call.queue.fail(error);
    } else {
      call.queue.close();
    }
    release(reqId);
  }
}

/// Sends calls over WebSockets as described in the WebSocket binding spec. Every call shares one
/// socket, opened on the first call and closed once it has had no calls for `idleTimeout`. After a
/// GOAWAY, new calls open a new socket while calls in progress finish on the old one.
///
/// Custom headers are sent with each call's INVOCATION, never on the handshake.
class WsDispatcher extends RpcDispatcher {
  @override
  final String transport;
  final String? _urlOption;
  final WebSocketConnector _connect;
  final Duration? _idleTimeout;
  String? _url;
  bool _isSetUp = false;
  _Socket? _current;
  final _sockets = <_Socket>{};

  /// - [url]: the full URL of the server's WebSocket endpoint, e.g.
  ///   `wss://api.example.com/arri/ws`. Defaults to the client's `baseUrl` with a `ws://` or
  ///   `wss://` scheme, plus the app definition's `transports.ws.path` (`/arri/ws` if it has none).
  ///   Required when the dispatcher is used on its own.
  /// - [connect]: opens the socket. Defaults to [WebSocketChannel.connect].
  /// - [name]: the transport name, matching the server's WebSocket adapter.
  /// - [idleTimeout]: how long the socket stays open with no calls in progress. The next call opens
  ///   a new one. `null` keeps it open until [close].
  WsDispatcher({
    String? url,
    WebSocketConnector? connect,
    String name = 'ws',
    Duration? idleTimeout = defaultIdleTimeout,
  })  : transport = name,
        _urlOption = url,
        _url = url,
        _connect = connect ?? _defaultConnect,
        _idleTimeout = idleTimeout {
    // validates it now rather than on the first call
    IdleTimer(idleTimeout, (_) {});
  }

  @override
  void setup(DispatcherSetup setup) {
    final entryPath = setup.entry?['path'];
    final baseUrl = setup.baseUrl;
    final url = _urlOption ??
        (baseUrl == null
            ? null
            : '${trimTrailingSlashes(baseUrl).replaceFirstMapped(RegExp(r'^http(s?)://', caseSensitive: false), (m) => 'ws${m[1]}://')}${entryPath is String ? entryPath : defaultWebsocketPath}');
    if (url == null) {
      throw ArgumentError(
        'The $transport transport needs a url, or a baseUrl to derive it from',
      );
    }
    if (_isSetUp) {
      if (url != _url) {
        throw StateError(
          "This $transport dispatcher is already set up for $_url, so it can't also be used for $url. Give each client its own dispatcher.",
        );
      }
      return;
    }
    _isSetUp = true;
    _url = url;
  }

  @override
  DispatchedCall dispatch(CallRequest request) {
    final url = _url;
    if (url == null) {
      throw StateError(
        'The $transport transport needs a url. Pass one, or pass the dispatcher to a client that has a baseUrl.',
      );
    }
    final socket = _socket(Uri.parse(url));
    final reqId = socket.allocateReqId();
    final isInputStream = request.kind.hasInputStream;
    late final ResponseQueue queue;
    var isEnded = false;

    Future<void> send(ClientMessage msg) async {
      try {
        await socket.send(msg);
      } on ArriError catch (err) {
        queue.fail(err);
        rethrow;
      }
    }

    void cancel([String? reason]) {
      if (!queue.isOpen) return;
      queue.fail(cancelledError(reason));
      socket.release(reqId);
      if (!socket.isClosed) {
        socket
            .send(CancelMessage(reqId: reqId, reason: reason))
            .catchError((_) {});
      }
    }

    queue = ResponseQueue(onCancel: () => cancel('stopped reading the response'));
    socket.track(reqId, _WsCall(queue, cancel));
    final contentType = request.contentType ?? defaultContentType;

    send(
      InvocationMessage(
        rpcName: request.rpcName,
        reqId: reqId,
        contentType: request.contentType,
        accept: request.accept,
        clientVersion: request.clientVersion == null ||
                request.clientVersion!.isEmpty
            ? null
            : request.clientVersion,
        lastMsgId: request.lastMsgId,
        headers: request.headers,
        body: isInputStream ? null : request.body,
      ),
    ).catchError((_) {});
    if (isInputStream) {
      send(StreamStartMessage(reqId: reqId, contentType: contentType))
          .catchError((_) {});
    }

    Future<void> sendInput(ClientMessage msg) {
      if (!isInputStream) {
        return Future.error(
          StateError('"${request.rpcName}" does not take a stream of inputs'),
        );
      }
      if (!queue.isOpen) return Future.error(callOverError(queue.failure));
      return send(msg);
    }

    return CallHandle(
      responses: queue.stream,
      send: (body) {
        if (isEnded) return Future.error(sendAfterEndError());
        return sendInput(StreamDataMessage(reqId: reqId, body: body));
      },
      end: () {
        if (isEnded) return Future.value();
        isEnded = true;
        return sendInput(StreamEndMessage(reqId: reqId));
      },
      cancel: cancel,
    );
  }

  @override
  Future<void> close() async {
    for (final socket in [..._sockets]) {
      for (final call in [...socket.calls.values]) {
        call.cancel('dispatcher closed');
      }
      socket.close();
    }
  }

  _Socket _socket(Uri url) {
    final current = _current;
    if (current != null && current.isUsable) return current;
    final socket = _Socket(url, _connect, _idleTimeout, (closed) {
      _sockets.remove(closed);
      if (identical(_current, closed)) _current = null;
    });
    _sockets.add(socket);
    _current = socket;
    return socket;
  }
}

