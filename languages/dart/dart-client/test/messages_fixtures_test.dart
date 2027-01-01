import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arri_client/arri_client.dart';
import 'package:test/test.dart';

final testDir = '${Directory.current.path}/../../../tests/test-files';

Uint8List readFixture(String file) => File('$testDir/$file').readAsBytesSync();

/// The message as a plain map, the same shape as the manifest's
Map<String, Object?> toComparable(Message msg) {
  final result = <String, Object?>{'type': msg.type.serialValue};
  void put(String key, Object? value) {
    if (value == null) return;
    result[key] = switch (value) {
      ArriHeaders() => [
          for (final entry in value) [entry.key, entry.value]
        ],
      Uint8List() => value.toList(),
      _ => value,
    };
  }

  switch (msg) {
    case InvocationMessage():
      put('rpcName', msg.rpcName);
      put('reqId', msg.reqId);
      put('contentType', msg.contentType);
      put('accept', msg.accept);
      put('clientVersion', msg.clientVersion);
      put('lastMsgId', msg.lastMsgId);
      put('headers', msg.headers);
      put('body', msg.body);
    case OkMessage():
      put('reqId', msg.reqId);
      put('contentType', msg.contentType);
      put('headers', msg.headers);
      put('body', msg.body);
    case ErrorMessage():
      put('reqId', msg.reqId);
      put('contentType', msg.contentType);
      put('headers', msg.headers);
      put('body', msg.body);
    case StreamStartMessage():
      put('reqId', msg.reqId);
      put('contentType', msg.contentType);
      put('headers', msg.headers);
    case StreamDataMessage():
      put('reqId', msg.reqId);
      put('msgId', msg.msgId);
      put('body', msg.body);
    case StreamEndMessage():
      put('reqId', msg.reqId);
      put('reason', msg.reason);
    case CancelMessage():
      put('reqId', msg.reqId);
      put('reason', msg.reason);
    case ConnectionStartMessage():
      put('heartbeatInterval', msg.heartbeatInterval);
    case HeartbeatMessage():
      put('heartbeatInterval', msg.heartbeatInterval);
    case GoAwayMessage():
      put('reason', msg.reason);
  }
  return result;
}

Message messageFromManifestJson(Map<String, dynamic> input) {
  String? str(String key) => input[key] as String?;
  final headers = ArriHeaders();
  for (final pair in (input['headers'] as List? ?? [])) {
    headers.append(pair[0] as String, pair[1] as String);
  }
  Uint8List? body;
  if (input['body'] is String) {
    body = utf8.encode(input['body'] as String);
  } else if (input['bodyBase64'] is String) {
    body = base64.decode(input['bodyBase64'] as String);
  }
  final heartbeatInterval = input['heartbeatInterval'] as int?;
  return switch (MessageType.fromSerialValue(input['type'] as String)!) {
    MessageType.invocation => InvocationMessage(
        rpcName: str('rpcName')!,
        reqId: str('reqId')!,
        contentType: str('contentType'),
        accept: str('accept'),
        clientVersion: str('clientVersion'),
        lastMsgId: str('lastMsgId'),
        headers: headers,
        body: body,
      ),
    MessageType.ok => OkMessage(
        reqId: str('reqId')!,
        contentType: str('contentType'),
        headers: headers,
        body: body,
      ),
    MessageType.error => ErrorMessage(
        reqId: str('reqId'),
        contentType: str('contentType'),
        headers: headers,
        body: body,
      ),
    MessageType.streamStart => StreamStartMessage(
        reqId: str('reqId')!,
        contentType: str('contentType'),
        headers: headers,
      ),
    MessageType.streamData => StreamDataMessage(
        reqId: str('reqId')!,
        msgId: str('msgId'),
        body: body,
      ),
    MessageType.streamEnd =>
      StreamEndMessage(reqId: str('reqId')!, reason: str('reason')),
    MessageType.cancel =>
      CancelMessage(reqId: str('reqId')!, reason: str('reason')),
    MessageType.connectionStart =>
      ConnectionStartMessage(heartbeatInterval: heartbeatInterval),
    MessageType.heartbeat =>
      HeartbeatMessage(heartbeatInterval: heartbeatInterval),
    MessageType.goAway => GoAwayMessage(reason: str('reason')),
  };
}

int indexOfEmptyLine(Uint8List input) {
  for (var i = 0; i < input.length - 1; i++) {
    if (input[i] == 0x0a && input[i + 1] == 0x0a) return i;
  }
  return -1;
}

void main() {
  final manifest = json.decode(
    File('$testDir/Messages.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final valid = (manifest['valid'] as List).cast<Map<String, dynamic>>();
  final invalid = (manifest['invalid'] as List).cast<Map<String, dynamic>>();

  group('manifest', () {
    test('lists every fixture file exactly once', () {
      final listed = [...valid, ...invalid].map((f) => f['file']).toList();
      final onDisk = Directory('$testDir/messages')
          .listSync()
          .map((e) => e.uri.pathSegments.last)
          .where((name) => name.endsWith('.arrimsg'))
          .map((name) => 'messages/$name')
          .toList();
      expect(listed.toSet().length, equals(listed.length));
      expect(listed.toSet(), equals(onDisk.toSet()));
    });
    test('every message type has a canonical fixture', () {
      final covered = valid
          .where((f) => f['canonical'] == true)
          .map((f) => (f['message'] as Map)['type'])
          .toSet();
      for (final type in MessageType.values) {
        expect(covered, contains(type.serialValue));
      }
    });
  });

  group('valid messages', () {
    for (final fixture in valid) {
      final input = readFixture(fixture['file'] as String);
      final manifestMessage = fixture['message'] as Map<String, dynamic>;
      final expected = messageFromManifestJson(manifestMessage);
      final expectedReqId = manifestMessage['reqId'] as String?;
      group(fixture['name'], () {
        test('parses', () {
          expect(
            toComparable(parseMessage(input)),
            equals(toComparable(expected)),
          );
        });
        if (fixture['canonical'] == true) {
          test('encodes to the fixture bytes', () {
            expect(encodeMessage(expected), equals(input));
          });
        } else {
          test('re-encodes to an equivalent and stable canonical message', () {
            final canonical = encodeMessage(parseMessage(input));
            expect(canonical, isNot(equals(input)));
            final reparsed = parseMessage(canonical);
            expect(toComparable(reparsed), equals(toComparable(expected)));
            expect(encodeMessage(reparsed), equals(canonical));
          });
        }
        test('client parser only accepts client messages', () {
          if (expected is ClientMessage) {
            expect(parseClientMessage(input), isA<ClientMessage>());
          } else {
            expect(
              () => parseClientMessage(input),
              throwsA(
                isA<MessageParseException>()
                    .having((e) => e.reqId, 'reqId', expectedReqId),
              ),
            );
          }
        });
        test('server parser only accepts server messages', () {
          if (expected is ServerMessage) {
            expect(parseServerMessage(input), isA<ServerMessage>());
          } else {
            expect(
              () => parseServerMessage(input),
              throwsA(
                isA<MessageParseException>()
                    .having((e) => e.reqId, 'reqId', expectedReqId),
              ),
            );
          }
        });
        test('fails to parse when truncated before the end of the head', () {
          final headEnd = indexOfEmptyLine(input);
          expect(headEnd, greaterThan(0));
          for (var i = 0; i <= headEnd + 1; i++) {
            expect(
              () => parseMessage(Uint8List.sublistView(input, 0, i)),
              throwsA(isA<MessageParseException>()),
              reason: 'truncated to $i bytes',
            );
          }
        });
      });
    }
  });

  group('invalid messages', () {
    for (final fixture in invalid) {
      final input = readFixture(fixture['file'] as String);
      final parsers = <String, Message Function(Uint8List)>{
        'parseMessage': parseMessage,
        'parseClientMessage': parseClientMessage,
        'parseServerMessage': parseServerMessage,
      };
      group(fixture['name'], () {
        parsers.forEach((name, parse) {
          test('$name fails and recovers the req-id', () {
            expect(
              () => parse(input),
              throwsA(
                isA<MessageParseException>()
                    .having((e) => e.message, 'message', isNotEmpty)
                    .having((e) => e.reqId, 'reqId', fixture['reqId']),
              ),
            );
          });
        });
      });
    }
  });

  group('encodeMessage()', () {
    test('rejects invalid rpc names and req-ids', () {
      expect(
        () => encodeMessage(InvocationMessage(rpcName: 'a b', reqId: '1')),
        throwsA(isA<MessageEncodingException>()),
      );
      expect(
        () => encodeMessage(OkMessage(reqId: '')),
        throwsA(isA<MessageEncodingException>()),
      );
    });
  });
}
