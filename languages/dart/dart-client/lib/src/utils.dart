import 'dart:async';
import 'dart:typed_data';

import 'dispatcher.dart';

import 'errors.dart';
import 'messages.dart';

/// The responses of one call. The dispatcher adds responses, then closes or fails it.
class ResponseQueue {
  late final StreamController<CallResponse> _controller;
  bool _isOpen = true;
  ArriError? _failure;

  /// [onCancel] runs if the consumer cancels its subscription while the call is still going
  ResponseQueue({void Function()? onCancel}) {
    _controller = StreamController<CallResponse>(
      onCancel: () {
        if (!_isOpen) return;
        // runs first, so it still sees an open queue (e.g. to cancel the call)
        onCancel?.call();
        close();
      },
    );
  }

  Stream<CallResponse> get stream => _controller.stream;

  bool get isOpen => _isOpen;

  /// The error the call failed with, if it did
  ArriError? get failure => _failure;

  void add(CallResponse response) {
    if (_isOpen) _controller.add(response);
  }

  void close() {
    if (!_isOpen) return;
    _isOpen = false;
    _controller.close();
  }

  void fail(ArriError error) {
    if (!_isOpen) return;
    _isOpen = false;
    _failure = error;
    _controller.addError(error);
    _controller.close();
  }
}

/// A connection that has been silent this many heartbeat intervals is treated as dead
const missedHeartbeatsBeforeDead = 2;

/// Notices a connection that has gone silent. Start it with the heartbeat interval the server
/// announced, and touch it whenever anything arrives from the server.
class HeartbeatWatchdog {
  final void Function(Duration silentFor) onSilent;
  Timer? _timer;
  Duration? _timeout;

  HeartbeatWatchdog(this.onSilent);

  /// Does nothing unless [intervalMs] is a positive number
  void start(int? intervalMs) {
    if (intervalMs == null || intervalMs <= 0) return;
    _timeout = Duration(milliseconds: intervalMs * missedHeartbeatsBeforeDead);
    touch();
  }

  void touch() {
    final timeout = _timeout;
    if (timeout == null) return;
    _timer?.cancel();
    _timer = Timer(timeout, () => onSilent(timeout));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _timeout = null;
  }
}

/// How long a connection with no calls in progress stays open unless told otherwise
const defaultIdleTimeout = Duration(seconds: 60);

/// Closes a connection once it has had no calls in progress for [timeout]. Start it when the last
/// call ends, and stop it when a call starts. A null [timeout] never closes.
class IdleTimer {
  final Duration? timeout;
  final void Function(Duration idleFor) onIdle;
  Timer? _timer;

  IdleTimer(this.timeout, this.onIdle) {
    if (timeout case final timeout? when timeout.isNegative) {
      throw ArgumentError.value(
        timeout,
        'idleTimeout',
        'must be zero or more, or null to keep idle connections open',
      );
    }
  }

  void start() {
    stop();
    final timeout = this.timeout;
    if (timeout == null) return;
    _timer = Timer(timeout, () {
      _timer = null;
      onIdle(timeout);
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

String trimTrailingSlashes(String value) => value.replaceFirst(RegExp(r'/+$'), '');

/// A [DispatchedCall] made of functions
class CallHandle implements DispatchedCall {
  @override
  final Stream<CallResponse> responses;
  final Future<void> Function(Uint8List body) _send;
  final Future<void> Function() _end;
  final void Function([String? reason]) _cancel;

  CallHandle({
    required this.responses,
    required Future<void> Function(Uint8List body) send,
    required Future<void> Function() end,
    required void Function([String? reason]) cancel,
  })  : _send = send,
        _end = end,
        _cancel = cancel;

  @override
  Future<void> send(Uint8List body) => _send(body);

  @override
  Future<void> end() => _end();

  @override
  void cancel([String? reason]) => _cancel(reason);
}
