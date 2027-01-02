import 'dart:convert';
import 'dart:typed_data';

import 'headers.dart';

/// Version of the wire protocol. Versioned independently from the app definition schema. Only the
/// major version is sent over the wire.
const protocolVersion = '0';
const protocolPrefix = 'ARRIRPC/$protocolVersion';

/// The content type of any message that doesn't say otherwise
const defaultContentType = 'application/json';

const maxReqIdLength = 128;

/// Every message type, client and server
enum MessageType {
  invocation('INVOCATION'),
  ok('OK'),
  error('ERROR'),
  streamStart('STREAM_START'),
  streamData('STREAM_DATA'),
  streamEnd('STREAM_END'),
  cancel('CANCEL'),
  connectionStart('CONNECTION_START'),
  heartbeat('HEARTBEAT'),
  goAway('GOAWAY');

  const MessageType(this.serialValue);

  /// How the type is written on the first line of a message
  final String serialValue;

  static MessageType? fromSerialValue(String value) {
    for (final type in values) {
      if (type.serialValue == value) return type;
    }
    return null;
  }
}

/// A message in the Arri RPC message format. See the Arri RPC spec.
sealed class Message {
  MessageType get type;
}

/// A message a client sends
sealed class ClientMessage implements Message {}

/// A message a server sends
sealed class ServerMessage implements Message {}

/// What a dispatcher delivers for one call (see `DispatchedCall.responses`):
///
/// - unary and input stream calls: one [OkMessage]
/// - output and bidirectional streams: [StreamStartMessage], then any number of [StreamDataMessage]
sealed class CallResponse implements ServerMessage {}

/// Starts a call. When the procedure's input is a stream it has no body. (Client → Server)
final class InvocationMessage implements ClientMessage {
  @override
  MessageType get type => MessageType.invocation;
  final String rpcName;
  final String reqId;

  /// The content type of [body]. Defaults to `application/json`.
  final String? contentType;

  /// The content type the client wants to receive. Defaults to [contentType].
  final String? accept;
  final String? clientVersion;

  /// The id of the last stream item the client received, to resume an output stream
  final String? lastMsgId;
  final ArriHeaders headers;
  final Uint8List? body;

  InvocationMessage({
    required this.rpcName,
    required this.reqId,
    this.contentType,
    this.accept,
    this.clientVersion,
    this.lastMsgId,
    ArriHeaders? headers,
    this.body,
  }) : headers = headers ?? ArriHeaders();
}

/// The result of a call whose output isn't a stream. Terminates the call. (Server → Client)
final class OkMessage implements CallResponse {
  @override
  MessageType get type => MessageType.ok;
  final String reqId;
  final String? contentType;
  final ArriHeaders headers;
  final Uint8List? body;

  OkMessage({
    required this.reqId,
    this.contentType,
    ArriHeaders? headers,
    this.body,
  }) : headers = headers ?? ArriHeaders();
}

/// The call failed. Terminates the call. Without a [reqId] it's a connection-level error.
/// (Server → Client)
final class ErrorMessage implements ServerMessage {
  @override
  MessageType get type => MessageType.error;
  final String? reqId;
  final String? contentType;
  final ArriHeaders headers;

  /// The error details. See `ArriError.fromBody`.
  final Uint8List? body;

  ErrorMessage({
    this.reqId,
    this.contentType,
    ArriHeaders? headers,
    this.body,
  }) : headers = headers ?? ArriHeaders();
}

/// Starts a stream and declares the content type of its items. (Both directions)
final class StreamStartMessage implements ClientMessage, CallResponse {
  @override
  MessageType get type => MessageType.streamStart;
  final String reqId;
  final String? contentType;
  final ArriHeaders headers;

  StreamStartMessage({
    required this.reqId,
    this.contentType,
    ArriHeaders? headers,
  }) : headers = headers ?? ArriHeaders();
}

/// A single stream item. (Both directions)
final class StreamDataMessage implements ClientMessage, CallResponse {
  @override
  MessageType get type => MessageType.streamData;
  final String reqId;
  final String? msgId;
  final Uint8List? body;

  StreamDataMessage({required this.reqId, this.msgId, this.body});
}

/// From the client: it's done sending input. From the server: the call is complete.
/// (Both directions)
final class StreamEndMessage implements ClientMessage, ServerMessage {
  @override
  MessageType get type => MessageType.streamEnd;
  final String reqId;
  final String? reason;

  StreamEndMessage({required this.reqId, this.reason});
}

/// The client is abandoning the call. Terminates the call. (Client → Server)
final class CancelMessage implements ClientMessage {
  @override
  MessageType get type => MessageType.cancel;
  final String reqId;
  final String? reason;

  CancelMessage({required this.reqId, this.reason});
}

/// Sent once when a connection is established. (Server → Client)
final class ConnectionStartMessage implements ServerMessage {
  @override
  MessageType get type => MessageType.connectionStart;

  /// How often (in milliseconds) the server sends HEARTBEAT messages
  final int? heartbeatInterval;

  ConnectionStartMessage({this.heartbeatInterval});
}

/// Keeps the connection alive. (Server → Client)
final class HeartbeatMessage implements ServerMessage {
  @override
  MessageType get type => MessageType.heartbeat;
  final int? heartbeatInterval;

  HeartbeatMessage({this.heartbeatInterval});
}

/// The server is going away. Clients stop starting calls on this connection and reconnect once
/// in-flight calls finish. (Server → Client)
final class GoAwayMessage implements ServerMessage {
  @override
  MessageType get type => MessageType.goAway;
  final String? reason;

  GoAwayMessage({this.reason});
}

/// The request id of a message, if it belongs to a call
String? reqIdOf(Message msg) => switch (msg) {
      InvocationMessage(:final reqId) => reqId,
      OkMessage(:final reqId) => reqId,
      ErrorMessage(:final reqId) => reqId,
      StreamStartMessage(:final reqId) => reqId,
      StreamDataMessage(:final reqId) => reqId,
      StreamEndMessage(:final reqId) => reqId,
      CancelMessage(:final reqId) => reqId,
      ConnectionStartMessage() => null,
      HeartbeatMessage() => null,
      GoAwayMessage() => null,
    };

final _visibleAsciiRegex = RegExp(r'^[\x21-\x7E]+$');

/// Request ids are 1-128 visible ASCII characters
bool isValidReqId(String value) =>
    value.length <= maxReqIdLength && _visibleAsciiRegex.hasMatch(value);

/// Rpc names are non-empty visible ASCII
bool isValidRpcName(String value) => _visibleAsciiRegex.hasMatch(value);

/// Thrown by [encodeMessage] when a message can't be encoded
class MessageEncodingException implements Exception {
  final String message;
  const MessageEncodingException(this.message);

  @override
  String toString() => 'MessageEncodingException: $message';
}

/// Thrown by [parseMessage] when the input isn't a valid message
class MessageParseException implements FormatException {
  @override
  final String message;

  /// The `req-id` of the message, if it could still be recovered, so the receiver can fail that
  /// call instead of leaving it hanging
  final String? reqId;

  const MessageParseException(this.message, {this.reqId});

  @override
  dynamic get source => null;

  @override
  int? get offset => null;

  @override
  String toString() => 'MessageParseException: $message';
}

/// Encodes a message in the canonical Arri message format. Throws a [MessageEncodingException] if
/// the rpc name or a reserved header value is invalid.
Uint8List encodeMessage(Message msg) {
  final head = StringBuffer();
  if (msg case InvocationMessage(:final rpcName)) {
    if (!isValidRpcName(rpcName)) {
      throw MessageEncodingException(
        'Invalid rpc name "$rpcName". Rpc names must be non-empty visible ASCII characters.',
      );
    }
    head.write('$protocolPrefix INVOCATION $rpcName\n');
  } else {
    head.write('$protocolPrefix ${msg.type.serialValue}\n');
  }
  void addHeader(String key, Object? value) {
    if (value == null) return;
    final strVal = trimHeaderValue(value.toString());
    if (key == 'req-id' && !isValidReqId(strVal)) {
      throw MessageEncodingException(
        'Invalid req-id "$strVal". Request ids must be 1-$maxReqIdLength visible ASCII characters.',
      );
    }
    if (!isValidHeaderValue(strVal)) {
      throw MessageEncodingException(
        'Invalid value for header "$key". Header values may only contain printable ASCII characters and tabs.',
      );
    }
    head.write('$key: $strVal\n');
  }

  void addCustomHeaders(ArriHeaders headers) {
    for (final entry in headers) {
      head.write('${entry.key}: ${entry.value}\n');
    }
  }

  Uint8List? body;
  switch (msg) {
    case InvocationMessage():
      addHeader('req-id', msg.reqId);
      addHeader('content-type', msg.contentType);
      addHeader('accept', msg.accept);
      addHeader('client-version', msg.clientVersion);
      addHeader('last-msg-id', msg.lastMsgId);
      addCustomHeaders(msg.headers);
      body = msg.body;
    case OkMessage():
      addHeader('req-id', msg.reqId);
      addHeader('content-type', msg.contentType);
      addCustomHeaders(msg.headers);
      body = msg.body;
    case ErrorMessage():
      addHeader('req-id', msg.reqId);
      addHeader('content-type', msg.contentType);
      addCustomHeaders(msg.headers);
      body = msg.body;
    case StreamStartMessage():
      addHeader('req-id', msg.reqId);
      addHeader('content-type', msg.contentType);
      addCustomHeaders(msg.headers);
    case StreamDataMessage():
      addHeader('req-id', msg.reqId);
      addHeader('msg-id', msg.msgId);
      body = msg.body;
    case StreamEndMessage():
      addHeader('req-id', msg.reqId);
      addHeader('reason', msg.reason);
    case CancelMessage():
      addHeader('req-id', msg.reqId);
      addHeader('reason', msg.reason);
    case ConnectionStartMessage():
      addHeader('heartbeat-interval', msg.heartbeatInterval);
    case HeartbeatMessage():
      addHeader('heartbeat-interval', msg.heartbeatInterval);
    case GoAwayMessage():
      addHeader('reason', msg.reason);
  }
  head.write('\n');
  final headBytes = ascii.encode(head.toString());
  if (body == null || body.isEmpty) return headBytes;
  final result = Uint8List(headBytes.length + body.length);
  result.setRange(0, headBytes.length, headBytes);
  result.setRange(headBytes.length, result.length, body);
  return result;
}

const _lf = 0x0a;
const _tab = 0x09;

bool _isValidHeadByte(int byte) => byte == _tab || (byte >= 0x20 && byte <= 0x7e);

/// Parses a message in the Arri message format. Throws a [MessageParseException] if it's invalid.
///
/// The returned body is a view into [input] (no copy is made).
///
/// Reserved headers that don't apply to the message type are ignored, as are custom headers on
/// message types that don't have them.
Message parseMessage(Uint8List input) {
  var headEnd = -1;
  var firstInvalidByte = -1;
  for (var i = 0; i < input.length; i++) {
    final byte = input[i];
    if (byte == _lf) {
      if (i + 1 < input.length && input[i + 1] == _lf) {
        headEnd = i;
        break;
      }
      continue;
    }
    if (firstInvalidByte == -1 && !_isValidHeadByte(byte)) {
      firstInvalidByte = i;
    }
  }
  if (headEnd == -1) {
    throw MessageParseException(
      'Invalid message. Missing empty line after headers.',
      reqId: _recoverReqId(input, input.length),
    );
  }
  if (firstInvalidByte != -1) {
    throw MessageParseException(
      'Invalid message. Head contains a non-ASCII or control character at byte $firstInvalidByte.',
      reqId: _recoverReqId(input, headEnd),
    );
  }
  final head = String.fromCharCodes(input, 0, headEnd);
  final bodyStart = headEnd + 2;
  final body = input.length > bodyStart
      ? Uint8List.sublistView(input, bodyStart)
      : null;
  final lines = head.split('\n');

  final reserved = <String, String>{};
  final custom = ArriHeaders();
  String? headerError;
  for (var i = 1; i < lines.length; i++) {
    final line = lines[i];
    final sepIndex = line.indexOf(':');
    if (sepIndex <= 0) {
      headerError ??= 'Invalid header line "$line".';
      continue;
    }
    final rawKey = line.substring(0, sepIndex);
    if (!isValidHeaderKey(rawKey)) {
      headerError ??= 'Invalid header key "$rawKey".';
      continue;
    }
    final key = rawKey.toLowerCase();
    final value = trimHeaderValue(line.substring(sepIndex + 1));
    if (isReservedHeader(key)) {
      if (reserved.containsKey(key)) {
        headerError ??= 'Duplicate header "$key".';
        continue;
      }
      reserved[key] = value;
      continue;
    }
    if (isBindingHeader(key)) continue;
    if (custom.containsKey(key)) {
      headerError ??= 'Duplicate header "$key".';
      continue;
    }
    custom[key] = value;
  }
  String? reqId;
  final rawReqId = reserved['req-id'];
  if (rawReqId != null) {
    if (!isValidReqId(rawReqId)) {
      throw MessageParseException(
        'Invalid req-id "$rawReqId". Request ids must be 1-$maxReqIdLength visible ASCII characters.',
      );
    }
    reqId = rawReqId;
  }
  Never fail(String message) =>
      throw MessageParseException(message, reqId: reqId);
  if (headerError != null) fail(headerError);

  final firstLineParts = lines[0].split(' ');
  final prefix = firstLineParts[0];
  if (!prefix.startsWith('ARRIRPC/')) {
    fail('Invalid message. Expected first line to start with "ARRIRPC/".');
  }
  if (prefix != protocolPrefix) {
    fail(
      'Unsupported protocol version "${prefix.substring(8)}". Expected "$protocolVersion".',
    );
  }
  final rawType = firstLineParts.length > 1 ? firstLineParts[1] : '';
  final type = MessageType.fromSerialValue(rawType);
  if (type == null) fail('Unsupported message type "$rawType".');
  String? rpcName;
  if (type == MessageType.invocation) {
    if (firstLineParts.length != 3 || firstLineParts[2].isEmpty) {
      fail('Invalid INVOCATION message. Expected exactly one rpc name.');
    }
    rpcName = firstLineParts[2];
  } else if (firstLineParts.length != 2) {
    fail('Invalid $rawType message. Unexpected content in first line.');
  }

  int? heartbeatInterval;
  final rawHeartbeatInterval = reserved['heartbeat-interval'];
  if (rawHeartbeatInterval != null) {
    if (!RegExp(r'^\d+$').hasMatch(rawHeartbeatInterval)) {
      fail(
        'Invalid heartbeat-interval "$rawHeartbeatInterval". Expected a non-negative integer.',
      );
    }
    heartbeatInterval = int.parse(rawHeartbeatInterval);
  }

  switch (type) {
    case MessageType.error:
      return ErrorMessage(
        reqId: reqId,
        contentType: reserved['content-type'],
        headers: custom,
        body: body,
      );
    case MessageType.connectionStart:
      return ConnectionStartMessage(heartbeatInterval: heartbeatInterval);
    case MessageType.heartbeat:
      return HeartbeatMessage(heartbeatInterval: heartbeatInterval);
    case MessageType.goAway:
      return GoAwayMessage(reason: reserved['reason']);
    default:
      break;
  }
  if (reqId == null) fail('$rawType messages require a req-id.');
  return switch (type) {
    MessageType.invocation => InvocationMessage(
        rpcName: rpcName!,
        reqId: reqId,
        contentType: reserved['content-type'],
        accept: reserved['accept'],
        clientVersion: reserved['client-version'],
        lastMsgId: reserved['last-msg-id'],
        headers: custom,
        body: body,
      ),
    MessageType.ok => OkMessage(
        reqId: reqId,
        contentType: reserved['content-type'],
        headers: custom,
        body: body,
      ),
    MessageType.streamStart => StreamStartMessage(
        reqId: reqId,
        contentType: reserved['content-type'],
        headers: custom,
      ),
    MessageType.streamData => StreamDataMessage(
        reqId: reqId,
        msgId: reserved['msg-id'],
        body: body,
      ),
    MessageType.streamEnd =>
      StreamEndMessage(reqId: reqId, reason: reserved['reason']),
    MessageType.cancel =>
      CancelMessage(reqId: reqId, reason: reserved['reason']),
    // handled above
    MessageType.error ||
    MessageType.connectionStart ||
    MessageType.heartbeat ||
    MessageType.goAway =>
      throw StateError('unreachable'),
  };
}

const _reqIdHeaderPrefix = 'req-id:';

String? _recoverReqId(Uint8List input, int searchEnd) {
  var lineStart = 0;
  for (var i = 0; i <= searchEnd; i++) {
    if (i != searchEnd && input[i] != _lf) continue;
    final start = lineStart;
    lineStart = i + 1;
    if (i - start <= _reqIdHeaderPrefix.length) continue;
    var isValidLine = true;
    for (var j = start; j < i; j++) {
      if (!_isValidHeadByte(input[j])) {
        isValidLine = false;
        break;
      }
    }
    if (!isValidLine) continue;
    final text = String.fromCharCodes(input, start, i);
    if (text.substring(0, _reqIdHeaderPrefix.length).toLowerCase() !=
        _reqIdHeaderPrefix) {
      continue;
    }
    final value = trimHeaderValue(text.substring(_reqIdHeaderPrefix.length));
    return isValidReqId(value) ? value : null;
  }
  return null;
}

/// Parses a message sent by a server. Throws a [MessageParseException] if it's invalid or a
/// client-only message type.
ServerMessage parseServerMessage(Uint8List input) {
  final msg = parseMessage(input);
  if (msg is ServerMessage) return msg;
  throw MessageParseException(
    '${msg.type.serialValue} cannot be sent by a server.',
    reqId: reqIdOf(msg),
  );
}

/// Parses a message sent by a client. Throws a [MessageParseException] if it's invalid or a
/// server-only message type.
ClientMessage parseClientMessage(Uint8List input) {
  final msg = parseMessage(input);
  if (msg is ClientMessage) return msg;
  throw MessageParseException(
    '${msg.type.serialValue} cannot be sent by a client.',
    reqId: reqIdOf(msg),
  );
}
