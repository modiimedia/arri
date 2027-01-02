import 'dart:convert';
import 'dart:typed_data';

/// One Server-Sent Event
class SseEvent {
  /// The `event` field, or null if the event had none
  final String? event;

  /// The `id` field, or null if the event had none
  final String? id;

  /// The `data` lines, joined with `\n`, as the raw bytes the server sent
  final Uint8List data;

  SseEvent({this.event, this.id, required this.data});

  String get dataString => utf8.decode(data, allowMalformed: true);
}

const _lf = 0x0a;
const _cr = 0x0d;
const _colon = 0x3a;
const _space = 0x20;

/// Parses a Server-Sent Events stream, following the WHATWG parsing rules: `\n`, `\r\n`, and `\r`
/// all end a line, lines starting with `:` are comments, and an event is only dispatched if it has
/// a `data` line.
///
/// Works on bytes, so large events arriving in many chunks are only copied once. Cancelling the
/// subscription cancels [body].
Stream<SseEvent> readSse(Stream<List<int>> body) async* {
  final line = BytesBuilder(copy: true);
  final data = BytesBuilder(copy: false);
  var hasData = false;
  String? event;
  String? id;
  var skipLf = false;
  var isFirstLine = true;

  SseEvent? processLine(Uint8List bytes) {
    if (isFirstLine) {
      isFirstLine = false;
      // a UTF-8 byte order mark is ignored
      if (bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf) {
        bytes = Uint8List.sublistView(bytes, 3);
      }
    }
    if (bytes.isEmpty) {
      SseEvent? result;
      if (hasData) {
        result = SseEvent(event: event, id: id, data: data.takeBytes());
      }
      data.clear();
      hasData = false;
      event = null;
      return result;
    }
    if (bytes[0] == _colon) return null;
    var colon = bytes.indexOf(_colon);
    final Uint8List field;
    Uint8List value;
    if (colon == -1) {
      field = bytes;
      value = Uint8List(0);
    } else {
      field = Uint8List.sublistView(bytes, 0, colon);
      var valueStart = colon + 1;
      if (valueStart < bytes.length && bytes[valueStart] == _space) {
        valueStart++;
      }
      value = Uint8List.sublistView(bytes, valueStart);
    }
    switch (utf8.decode(field, allowMalformed: true)) {
      case 'event':
        event = utf8.decode(value, allowMalformed: true);
      case 'data':
        if (hasData) data.addByte(_lf);
        data.add(value);
        hasData = true;
      case 'id':
        final decoded = utf8.decode(value, allowMalformed: true);
        if (!decoded.contains('\u0000')) id = decoded;
    }
    return null;
  }

  await for (final chunk in body) {
    var lineStart = 0;
    for (var i = 0; i < chunk.length; i++) {
      final byte = chunk[i];
      if (skipLf) {
        skipLf = false;
        if (byte == _lf) {
          lineStart = i + 1;
          continue;
        }
      }
      if (byte != _lf && byte != _cr) continue;
      if (byte == _cr) skipLf = true;
      final Uint8List lineBytes;
      if (line.isEmpty) {
        lineBytes = Uint8List.fromList(chunk.sublist(lineStart, i));
      } else {
        line.add(chunk.sublist(lineStart, i));
        lineBytes = line.takeBytes();
      }
      lineStart = i + 1;
      final result = processLine(lineBytes);
      if (result != null) yield result;
    }
    if (lineStart < chunk.length) {
      line.add(chunk.sublist(lineStart));
    }
  }
}
