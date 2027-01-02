import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arri_client/arri_client.dart';
import 'package:test/test.dart';

const everyKind = ['unary', 'out_stream', 'in_stream', 'duplex_stream'];

final codec = ProcedureCodec<String, String>.json(
  rpcName: 'echo',
  httpPath: '/echo',
  inputToJsonString: (input) => json.encode(input),
  outputFromJsonString: (input) => json.decode(input) as String,
);

/// A server on a random free port that answers every request with [handle]
Future<HttpServer> fakeServer(void Function(HttpRequest request) handle) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(handle);
  addTearDown(() => server.close(force: true));
  return server;
}

ArriClientContext contextFor(HttpServer server, String transport) =>
    ArriClientContext(
      baseUrl: 'http://127.0.0.1:${server.port}',
      transport: transport,
      autoReconnect: false,
      transports: {
        transport: {'supportedKinds': everyKind},
      },
    );

TypeMatcher<ArriError> isArriError(String code) =>
    isA<ArriError>().having((e) => e.code, 'code', code);

void main() {
  test(
      '[http] an output stream whose heartbeats stop fails with CONNECTION_ERROR',
      () async {
    final server = await fakeServer((request) async {
      request.response
        ..headers.set('content-type', 'text/event-stream')
        ..headers.set('heartbeat-interval', '50')
        ..bufferOutput = false
        ..write('event: HEARTBEAT\ndata:\n\n');
      await request.response.flush();
      // then silence, without closing
    });
    final ctx = contextFor(server, 'http');
    final started = DateTime.now();
    await expectLater(
      ctx.outStream(codec, 'a').toList(),
      throwsA(isArriError('CONNECTION_ERROR')
          .having((e) => e.message, 'message', contains('heartbeat'))),
    );
    // two silent intervals, with some slack
    expect(DateTime.now().difference(started).inMilliseconds, lessThan(1000));
    await ctx.close();
  });

  group('[ws]', () {
    Future<HttpServer> wsServer(
      Future<void> Function(WebSocket socket) handle,
    ) =>
        fakeServer((request) async {
          final socket = await WebSocketTransformer.upgrade(
            request,
            protocolSelector: (protocols) => websocketSubprotocol,
          );
          await handle(socket);
        });

    void sendMessage(WebSocket socket, Message message) =>
        socket.add(encodeMessage(message));

    test('a socket whose heartbeats stop fails its calls with CONNECTION_ERROR',
        () async {
      final server = await wsServer((socket) async {
        sendMessage(socket, ConnectionStartMessage(heartbeatInterval: 50));
        // then silence
      });
      final ctx = contextFor(server, 'ws');
      await expectLater(
        ctx.unary(codec, 'a'),
        throwsA(isArriError('CONNECTION_ERROR')),
      );
      await ctx.close();
    });

    test('a socket closed without an error fails its calls with the close code',
        () async {
      final server = await wsServer((socket) async {
        sendMessage(socket, ConnectionStartMessage(heartbeatInterval: 1000));
        await socket.first;
        await socket.close(4000, 'going away');
      });
      final ctx = contextFor(server, 'ws');
      await expectLater(
        ctx.unary(codec, 'a'),
        throwsA(isArriError('CONNECTION_ERROR').having(
          (e) => e.data,
          'data',
          {'closeCode': 4000, 'closeReason': 'going away'},
        )),
      );
      await ctx.close();
    });

    test('calls in flight finish after GOAWAY, and new calls use a new socket',
        () async {
      var sockets = 0;
      final server = await wsServer((socket) async {
        final socketNumber = ++sockets;
        sendMessage(socket, ConnectionStartMessage(heartbeatInterval: 1000));
        await for (final frame in socket) {
          final message =
              parseClientMessage(Uint8List.fromList(frame as List<int>));
          if (message is! InvocationMessage) continue;
          if (socketNumber == 1) {
            sendMessage(socket, GoAwayMessage());
          }
          sendMessage(
            socket,
            OkMessage(
              reqId: message.reqId,
              body: utf8.encode(json.encode('socket $socketNumber')),
            ),
          );
        }
      });
      final ctx = contextFor(server, 'ws');
      expect(await ctx.unary(codec, 'a'), equals('socket 1'));
      expect(await ctx.unary(codec, 'a'), equals('socket 2'));
      await ctx.close();
    });
  });
}
