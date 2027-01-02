import 'dart:convert';

import 'kinds.dart';

/// The error codes defined by the Arri RPC spec. Error codes are plain strings, since servers may
/// send codes this client doesn't know.
abstract final class ArriErrorCode {
  // Arri errors
  static const protocolError = 'PROTOCOL_ERROR';
  static const procedureNotFound = 'PROCEDURE_NOT_FOUND';
  static const invalidInput = 'INVALID_INPUT';
  static const unsupportedContentType = 'UNSUPPORTED_CONTENT_TYPE';
  static const notAcceptable = 'NOT_ACCEPTABLE';
  static const messageTooLarge = 'MESSAGE_TOO_LARGE';
  static const outputEncodingError = 'OUTPUT_ENCODING_ERROR';
  // General errors
  static const badRequest = 'BAD_REQUEST';
  static const unauthenticated = 'UNAUTHENTICATED';
  static const permissionDenied = 'PERMISSION_DENIED';
  static const notFound = 'NOT_FOUND';
  static const conflict = 'CONFLICT';
  static const failedPrecondition = 'FAILED_PRECONDITION';
  static const rateLimited = 'RATE_LIMITED';
  static const internal = 'INTERNAL';
  static const unimplemented = 'UNIMPLEMENTED';
  static const unavailable = 'UNAVAILABLE';
  static const timeout = 'TIMEOUT';
  static const unknown = 'UNKNOWN';
  // Client errors. Never sent over the wire.
  /// The call was cancelled by the client
  static const cancelled = 'CANCELLED';

  /// The connection failed or was lost
  static const connectionError = 'CONNECTION_ERROR';

  /// The server's response could not be decoded
  static const invalidResponse = 'INVALID_RESPONSE';

  /// Input was sent after the input stream was ended, or after the server finished the call
  static const streamClosed = 'STREAM_CLOSED';

  /// Codes for transient failures. Whether it's safe to retry also depends on the procedure.
  static const retryable = {unavailable, timeout, rateLimited, connectionError};
}

/// Any error a call can fail with: one the server sent, or one of the client error codes
/// (`CANCELLED`, `CONNECTION_ERROR`, `INVALID_RESPONSE`, `STREAM_CLOSED`).
class ArriError implements Exception {
  /// Usually one of [ArriErrorCode]. Servers may send codes this client doesn't know.
  final String code;
  final String message;

  /// Identifies the specific error (e.g. `USER_NOT_FOUND`). Defined by the application.
  final String? type;
  final Object? data;

  /// HTTP: the status of the response the error came from
  final int? httpStatus;

  /// HTTP: the raw body of a response that wasn't an Arri error body
  final String? responseBody;

  /// The underlying error, e.g. from the HTTP client
  final Object? cause;

  const ArriError(
    this.code, {
    String? message,
    this.type,
    this.data,
    this.httpStatus,
    this.responseBody,
    this.cause,
  }) : message = message ?? code;

  /// Reads an Arri error body. Returns null if [body] isn't one.
  static ArriError? fromBody(List<int>? body, {int? httpStatus}) {
    if (body == null || body.isEmpty) return null;
    try {
      return fromBodyString(utf8.decode(body), httpStatus: httpStatus);
    } catch (_) {
      return null;
    }
  }

  /// Reads an Arri error body. Returns null if [body] isn't one.
  static ArriError? fromBodyString(String? body, {int? httpStatus}) {
    if (body == null || body.isEmpty) return null;
    final Object? parsed;
    try {
      parsed = json.decode(body);
    } catch (_) {
      return null;
    }
    if (parsed is! Map || parsed['code'] is! String) return null;
    final message = parsed['message'];
    final type = parsed['type'];
    return ArriError(
      parsed['code'] as String,
      message: message is String ? message : null,
      type: type is String ? type : null,
      data: parsed['data'],
      httpStatus: httpStatus,
    );
  }

  /// [err] if it's an [ArriError], otherwise an [ArriError] with [fallbackCode] and [err] as its
  /// cause
  static ArriError from(
    Object err, {
    String fallbackCode = ArriErrorCode.connectionError,
  }) {
    if (err is ArriError) return err;
    return ArriError(fallbackCode, message: err.toString(), cause: err);
  }

  @override
  String toString() {
    final parts = ['code: $code', 'message: $message'];
    if (type != null) parts.add('type: $type');
    if (data != null) parts.add('data: $data');
    if (httpStatus != null) parts.add('httpStatus: $httpStatus');
    return 'ArriError(${parts.join(', ')})';
  }
}

/// See "HTTP Status Codes to Error Codes" in the HTTP binding spec. Used when an error response
/// didn't come from an Arri server (e.g. a proxy's 502 page).
String errorCodeFromHttpStatus(int status) => switch (status) {
      400 => ArriErrorCode.badRequest,
      401 => ArriErrorCode.unauthenticated,
      403 => ArriErrorCode.permissionDenied,
      404 => ArriErrorCode.notFound,
      406 => ArriErrorCode.notAcceptable,
      408 => ArriErrorCode.timeout,
      409 => ArriErrorCode.conflict,
      412 => ArriErrorCode.failedPrecondition,
      413 => ArriErrorCode.messageTooLarge,
      415 => ArriErrorCode.unsupportedContentType,
      429 => ArriErrorCode.rateLimited,
      501 => ArriErrorCode.unimplemented,
      502 || 503 => ArriErrorCode.unavailable,
      504 => ArriErrorCode.timeout,
      _ => ArriErrorCode.unknown,
    };

ArriError cancelledError([String? reason]) =>
    ArriError(ArriErrorCode.cancelled, message: reason ?? 'call was cancelled');

/// What `send()` fails with after `end()`
ArriError sendAfterEndError() => const ArriError(
      ArriErrorCode.streamClosed,
      message: 'send() was called after end()',
    );

/// What `send()` and `end()` fail with once a call is over: the error the call failed with, or
/// `STREAM_CLOSED` if the server finished it
ArriError callOverError(ArriError? failure) =>
    failure ??
    const ArriError(
      ArriErrorCode.streamClosed,
      message: 'the server already finished the call',
    );

/// The `UNIMPLEMENTED` error for a call on a transport that doesn't carry its kind. See "Choosing
/// a Transport" in the Arri RPC spec. Servers and clients use the same wording.
ArriError unsupportedKindError(
  String rpcName, {
  required String transport,
  required RpcKind kind,
  required List<String> availableTransports,
}) {
  final quoted = availableTransports.map((t) => '"$t"').toList();
  final alternatives = quoted.isEmpty
      ? "None of the server's transports carry it."
      : "It's available over ${_joinWithAnd(quoted)}.";
  return ArriError(
    ArriErrorCode.unimplemented,
    message:
        '"$rpcName" is ${kind.description}, which the server doesn\'t serve over "$transport". $alternatives',
    data: {
      'transport': transport,
      'kind': kind.serialValue,
      'availableTransports': availableTransports,
    },
  );
}

String _joinWithAnd(List<String> items) {
  if (items.length <= 2) return items.join(' and ');
  return '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';
}
