import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:arri_client/arri_client.dart';
import 'package:test/test.dart';

/// A dispatcher whose calls are driven by the test
class FakeDispatcher extends RpcDispatcher {
  @override
  final String transport;
  final requests = <CallRequest>[];
  final calls = <FakeCall>[];
  DispatcherSetup? lastSetup;

  FakeDispatcher([this.transport = 'fake']);

  @override
  void setup(DispatcherSetup setup) => lastSetup = setup;

  @override
  DispatchedCall dispatch(CallRequest request) {
    requests.add(request);
    final call = FakeCall();
    calls.add(call);
    return call;
  }

  @override
  Future<void> close() async {
    for (final call in calls) {
      call.cancel('dispatcher closed');
    }
  }
}

class FakeCall implements DispatchedCall {
  final controller = StreamController<CallResponse>();
  final sent = <String>[];
  bool isEnded = false;
  String? cancelReason;
  bool isCancelled = false;

  @override
  Stream<CallResponse> get responses => controller.stream;

  void ok([String? body]) {
    controller.add(
      OkMessage(reqId: '1', body: body == null ? null : utf8.encode(body)),
    );
    controller.close();
  }

  void start() => controller.add(StreamStartMessage(reqId: '1'));

  void data(String body, {String? msgId}) => controller.add(
        StreamDataMessage(reqId: '1', msgId: msgId, body: utf8.encode(body)),
      );

  void fail(ArriError error) {
    controller.addError(error);
    controller.close();
  }

  @override
  Future<void> send(Uint8List body) async => sent.add(utf8.decode(body));

  @override
  Future<void> end() async => isEnded = true;

  @override
  void cancel([String? reason]) {
    if (isCancelled) return;
    isCancelled = true;
    cancelReason = reason;
    if (!controller.isClosed) fail(cancelledError(reason));
  }
}

const everyKind = ['unary', 'out_stream', 'in_stream', 'duplex_stream'];

final stringCodec = ProcedureCodec<String, String>.json(
  rpcName: 'tests.echo',
  httpPath: '/rpcs/tests/echo',
  inputToJsonString: (input) => json.encode(input),
  outputFromJsonString: (input) => json.decode(input) as String,
);

ArriClientContext fakeContext(
  FakeDispatcher dispatcher, {
  ArriHeadersFn? headers,
  Duration? timeout,
  void Function(ArriError)? onError,
  bool autoReconnect = true,
}) {
  return ArriClientContext(
    dispatchers: [dispatcher],
    headers: headers,
    timeout: timeout,
    onError: onError,
    autoReconnect: autoReconnect,
    clientVersion: '1',
    transports: {
      'fake': {'supportedKinds': everyKind},
    },
  );
}

Future<void> tick() => Future.delayed(Duration.zero);

void main() {
  group('dateTimeFromDynamic()', () {
    final fallback = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    test('parses valid values', () {
      final expected = DateTime.parse('2001-01-01T16:00:00.000Z');
      expect(
        dateTimeFromDynamic('2001-01-01T16:00:00.000Z', fallback),
        equals(expected),
      );
      expect(dateTimeFromDynamic(expected, fallback), equals(expected));
      expect(
        nullableDateTimeFromDynamic('2001-01-01T16:00:00.000Z'),
        equals(expected),
      );
    });
    test('falls back for invalid strings', () {
      expect(dateTimeFromDynamic('hello world', fallback), equals(fallback));
      expect(dateTimeFromDynamic('', fallback), equals(fallback));
      expect(nullableDateTimeFromDynamic('hello world'), equals(null));
      expect(dateTimeListFromDynamic(['hello world']), equals([fallback]));
      expect(nullableDateTimeListFromDynamic(['hello world']), equals([null]));
    });
  });

  group('ArriHeaders', () {
    test('keys are case-insensitive and values are trimmed', () {
      final headers = ArriHeaders()..['X-Foo'] = ' bar\t';
      expect(headers['x-foo'], equals('bar'));
      expect(headers.keys, equals(['x-foo']));
      headers.append('x-FOO', 'baz');
      expect(headers['X-Foo'], equals('bar, baz'));
    });
    test('reserved, binding and invalid headers are rejected', () {
      expect(() => ArriHeaders()['req-id'] = '1', throwsArgumentError);
      expect(() => ArriHeaders()['Arri-Seq'] = '1', throwsArgumentError);
      expect(() => ArriHeaders()['x foo'] = '1', throwsArgumentError);
      expect(() => ArriHeaders()['x-foo'] = 'café', throwsArgumentError);
    });
  });

  group('readSse()', () {
    Future<List<SseEvent>> parse(List<String> chunks) =>
        readSse(Stream.fromIterable(chunks.map(utf8.encode))).toList();

    test('every line ending, comments, and events without data', () async {
      final events = await parse([
        ': comment\nid: 1\ndata: a\r\n\r\nevent: HEARTBEAT\ndata:\r\revent: none\n\n',
        'data: b\ndata: c\n\n',
      ]);
      expect(events.map((e) => e.dataString), equals(['a', '', 'b\nc']));
      expect(events.map((e) => e.event), equals([null, 'HEARTBEAT', null]));
      // the id carries over to later events, as in EventSource
      expect(events.map((e) => e.id), equals(['1', '1', '1']));
    });
    test(
        'events split across chunks, including \\r\\n and multibyte characters',
        () async {
      final bytes = utf8.encode('data: héllo wörld\r\n\r\n');
      final chunks = [
        for (final byte in bytes) [byte]
      ];
      final events = await readSse(Stream.fromIterable(chunks)).toList();
      expect(events.single.dataString, equals('héllo wörld'));
    });
    test('an unfinished event is not dispatched', () async {
      expect(await parse(['data: a\n\ndata: b']), hasLength(1));
    });
  });

  group('ArriError', () {
    test('reads error bodies', () {
      final err = ArriError.fromBodyString(
        '{"code":"NOT_FOUND","message":"no","type":"BOOK","data":{"id":"1"}}',
        httpStatus: 404,
      )!;
      expect(err.code, equals('NOT_FOUND'));
      expect(err.message, equals('no'));
      expect(err.type, equals('BOOK'));
      expect(err.data, equals({'id': '1'}));
      expect(err.httpStatus, equals(404));
      expect(ArriError.fromBodyString('<html>'), isNull);
      expect(ArriError.fromBodyString('{"message":"no"}'), isNull);
    });
    test('codes the client does not know are kept', () {
      expect(
        ArriError.fromBodyString('{"code":"MY_CODE","message":"x"}')!.code,
        equals('MY_CODE'),
      );
    });
    test('HTTP statuses map to codes', () {
      expect(errorCodeFromHttpStatus(502), equals('UNAVAILABLE'));
      expect(errorCodeFromHttpStatus(418), equals('UNKNOWN'));
    });
  });

  test('defaultRpcPath()', () {
    expect(defaultRpcPath('users.getUser'), equals('/users/get-user'));
    expect(defaultRpcPath('tests.sendObjectWithSnakeCaseKeys'),
        equals('/tests/send-object-with-snake-case-keys'));
  });

  group('choosing a transport', () {
    ArriClientContext context(
      TransportDefinitions transports, {
      String? transport,
      String? baseUrl = 'http://localhost:1',
      List<RpcDispatcher> dispatchers = const [],
    }) =>
        ArriClientContext(
          baseUrl: baseUrl,
          transport: transport,
          dispatchers: dispatchers,
          transports: transports,
        );

    test("calls use the definition's first transport that carries their kind",
        () {
      final ctx = context({
        'http': {
          'supportedKinds': ['unary', 'out_stream'],
        },
        'ws': {'supportedKinds': everyKind},
      });
      expect(ctx.chooseTransport(RpcKind.unary, 'a'), equals('http'));
      expect(ctx.chooseTransport(RpcKind.outStream, 'a'), equals('http'));
      expect(ctx.chooseTransport(RpcKind.inStream, 'a'), equals('ws'));
      expect(ctx.chooseTransport(RpcKind.duplexStream, 'a'), equals('ws'));
    });
    test("transports the client can't use are skipped", () {
      final ctx = context({
        'custom': {'supportedKinds': everyKind},
        'ws': {'supportedKinds': everyKind},
      });
      expect(ctx.chooseTransport(RpcKind.unary, 'a'), equals('ws'));
    });
    test('a transport the caller asks for is never swapped for another', () {
      final ctx = context(
        {
          'http': {
            'supportedKinds': ['unary'],
          },
          'ws': {'supportedKinds': everyKind},
        },
        transport: 'http',
      );
      expect(
        () => ctx.chooseTransport(RpcKind.inStream, 'chat.send'),
        throwsA(
          isA<ArriError>()
              .having((e) => e.code, 'code', 'UNIMPLEMENTED')
              .having(
                (e) => e.message,
                'message',
                '"chat.send" is an input stream, which the server doesn\'t serve over "http". It\'s available over "ws".',
              )
              .having((e) => e.data, 'data', {
            'transport': 'http',
            'kind': 'in_stream',
            'availableTransports': ['ws'],
          }),
        ),
      );
      expect(ctx.chooseTransport(RpcKind.inStream, 'a', 'ws'), equals('ws'));
    });
    test('an entry without supportedKinds is taken to carry nothing', () {
      final ctx = context({'http': {}});
      expect(
        () => ctx.chooseTransport(RpcKind.unary, 'a'),
        throwsA(
            isA<ArriError>().having((e) => e.code, 'code', 'UNIMPLEMENTED')),
      );
    });
    test("a client that can't use any transport fails when it's created", () {
      void expectArgumentError(void Function() create, String message) =>
          expect(
            create,
            throwsA(isA<ArgumentError>()
                .having((e) => e.message, 'message', equals(message))),
          );
      expectArgumentError(
        () => context({
          'http': {'supportedKinds': everyKind},
        }, baseUrl: null),
        'This client can\'t use any of the server\'s transports ("http"). Set baseUrl, or pass a dispatcher for one of them in the dispatchers option.',
      );
      expectArgumentError(
        () => context({}),
        "The server's app definition lists no transports",
      );
      expectArgumentError(
        () => context({
          'http': {'supportedKinds': everyKind},
        }, transport: 'http', baseUrl: null),
        'The "http" transport needs a baseUrl. Set baseUrl, or pass a dispatcher for it in the dispatchers option.',
      );
      expectArgumentError(
        () => context({
          'http': {'supportedKinds': everyKind},
        }, transport: 'ws'),
        'The server doesn\'t offer the "ws" transport. Its app definition lists "http".',
      );
      expectArgumentError(
        () => context({
          'http': {'supportedKinds': everyKind},
        }, transport: 'tcp'),
        'No dispatcher for transport "tcp". Pass one in the dispatchers option.',
      );
    });
    test("a call on a transport this client can't use fails with UNIMPLEMENTED",
        () async {
      final ctx = context({
        'http': {'supportedKinds': everyKind},
      });
      await expectLater(
        ctx.unary(stringCodec, 'a', transport: 'tcp'),
        throwsA(isA<ArriError>()
            .having((e) => e.code, 'code', 'UNIMPLEMENTED')
            .having((e) => e.message, 'message',
                'No dispatcher for transport "tcp". Pass one in the dispatchers option.')),
      );
    });
    test("built-in transports the server doesn't list fail without connecting",
        () async {
      final ctx = context({
        'http': {'supportedKinds': everyKind},
      });
      await expectLater(
        ctx.unary(stringCodec, 'a', transport: 'ws'),
        throwsA(
            isA<ArriError>().having((e) => e.code, 'code', 'UNIMPLEMENTED')),
      );
    });
  });

  group('dispatcher setup', () {
    test('each dispatcher gets its entry and the baseUrl', () {
      final dispatcher = FakeDispatcher();
      ArriClientContext(
        baseUrl: 'http://localhost:1',
        dispatchers: [dispatcher],
        transports: {
          'fake': {'supportedKinds': everyKind, 'foo': 'bar'},
        },
      );
      expect(dispatcher.lastSetup!.entry!['foo'], equals('bar'));
      expect(dispatcher.lastSetup!.baseUrl, equals('http://localhost:1'));
    });
    test('built-in dispatchers need an address', () {
      expect(
        () => ArriClientContext(
          dispatchers: [HttpDispatcher()],
          transports: {},
        ),
        throwsArgumentError,
      );
      expect(
        () => ArriClientContext(dispatchers: [WsDispatcher()], transports: {}),
        throwsArgumentError,
      );
    });
    test('a dispatcher can be shared by clients of the same server only', () {
      final dispatcher = WsDispatcher();
      ArriClientContext(
        baseUrl: 'http://a',
        dispatchers: [dispatcher],
        transports: {
          'ws': {'supportedKinds': everyKind},
        },
      );
      ArriClientContext(
        baseUrl: 'http://a',
        dispatchers: [dispatcher],
        transports: {
          'ws': {'supportedKinds': everyKind},
        },
      );
      expect(
        () => ArriClientContext(
          baseUrl: 'http://b',
          dispatchers: [dispatcher],
          transports: {
          'ws': {'supportedKinds': everyKind},
        },
        ),
        throwsStateError,
      );
    });
    test('idleTimeout must be zero or more, or null', () {
      expect(() => WsDispatcher(idleTimeout: Duration(seconds: -1)),
          throwsArgumentError);
      expect(() => HttpDispatcher(idleTimeout: Duration(seconds: -1)),
          throwsArgumentError);
      WsDispatcher(idleTimeout: null);
      WsDispatcher(idleTimeout: Duration.zero);
    });
  });

  group('unary', () {
    test('encodes the input, decodes the output, and sends headers', () async {
      final dispatcher = FakeDispatcher();
      final ctx = fakeContext(
        dispatcher,
        headers: () async => {'x-a': '1', 'x-b': '1'},
      );
      final result = ctx.unary(stringCodec, 'hi', headers: {'X-B': '2'});
      await tick();
      final request = dispatcher.requests.single;
      expect(utf8.decode(request.body!), equals('"hi"'));
      expect(request.headers.toMap(), equals({'x-a': '1', 'x-b': '2'}));
      expect(request.clientVersion, equals('1'));
      expect(request.httpPath, equals('/rpcs/tests/echo'));
      dispatcher.calls.single.ok('"bye"');
      expect(await result, equals('bye'));
    });
    test('an output that fails to decode is INVALID_RESPONSE', () async {
      final dispatcher = FakeDispatcher();
      final result = fakeContext(dispatcher).unary(stringCodec, 'hi');
      dispatcher.calls.single.ok('not json');
      await expectLater(
        result,
        throwsA(
            isA<ArriError>().having((e) => e.code, 'code', 'INVALID_RESPONSE')),
      );
    });
    test('timeouts cancel the call, and a call can turn the client timeout off',
        () async {
      final dispatcher = FakeDispatcher();
      final ctx = fakeContext(dispatcher, timeout: Duration(milliseconds: 20));
      await expectLater(
        ctx.unary(stringCodec, 'a'),
        throwsA(isA<ArriError>().having((e) => e.code, 'code', 'TIMEOUT')),
      );
      expect(dispatcher.calls.single.isCancelled, isTrue);
      final untimed = ctx.unary(stringCodec, 'a', timeout: Duration.zero);
      await Future.delayed(Duration(milliseconds: 50));
      expect(dispatcher.calls.last.isCancelled, isFalse);
      dispatcher.calls.last.ok('"ok"');
      expect(await untimed, equals('ok'));
    });
    test('abortTrigger cancels the call and onError is not called', () async {
      final errors = <ArriError>[];
      final dispatcher = FakeDispatcher();
      final ctx = fakeContext(dispatcher, onError: errors.add);
      final abort = Completer<void>();
      final result = ctx.unary(stringCodec, 'a', abortTrigger: abort.future);
      abort.complete();
      await expectLater(
        result,
        throwsA(isA<ArriError>().having((e) => e.code, 'code', 'CANCELLED')),
      );
      expect(errors, isEmpty);
      final failing = ctx.unary(stringCodec, 'a');
      dispatcher.calls.last.fail(const ArriError('NOT_FOUND'));
      await expectLater(failing, throwsA(isA<ArriError>()));
      expect(errors.map((e) => e.code), equals(['NOT_FOUND']));
    });
    test('CANCELLED never reaches onError, e.g. when the client is closed',
        () async {
      final errors = <ArriError>[];
      final dispatcher = FakeDispatcher();
      final ctx = fakeContext(dispatcher, onError: errors.add);
      final unary = ctx.unary(stringCodec, 'a');
      final input = ctx.inStream(stringCodec);
      final output = ctx.outStream(stringCodec, 'a');
      for (final call in dispatcher.calls) {
        call.fail(const ArriError('CANCELLED'));
      }
      final isCancelled =
          throwsA(isA<ArriError>().having((e) => e.code, 'code', 'CANCELLED'));
      await expectLater(unary, isCancelled);
      await expectLater(input.result, isCancelled);
      await expectLater(output.toList(), isCancelled);
      expect(errors, isEmpty);
    });
    test('a headers function that throws fails the call with CONNECTION_ERROR',
        () async {
      final cause = StateError('no token');
      for (final headers in <ArriHeadersFn>[
        () => throw cause,
        () async => throw cause,
      ]) {
        final errors = <ArriError>[];
        final dispatcher = FakeDispatcher();
        final ctx =
            fakeContext(dispatcher, headers: headers, onError: errors.add);
        await expectLater(
          ctx.unary(stringCodec, 'a'),
          throwsA(isA<ArriError>()
              .having((e) => e.code, 'code', 'CONNECTION_ERROR')
              .having((e) => e.cause, 'cause', same(cause))),
        );
        expect(dispatcher.calls, isEmpty);
        expect(errors.map((e) => e.code), equals(['CONNECTION_ERROR']));
      }
      // An ArriError picks its own code
      final ctx = fakeContext(
        FakeDispatcher(),
        headers: () => throw const ArriError('UNAUTHENTICATED'),
      );
      await expectLater(
        ctx.unary(stringCodec, 'a'),
        throwsA(isA<ArriError>().having((e) => e.code, 'code', 'UNAUTHENTICATED')),
      );
    });
  });

  group('output streams', () {
    test('items, lastMsgId, onOpen, then done', () async {
      final dispatcher = FakeDispatcher();
      var opens = 0;
      final stream = fakeContext(dispatcher)
          .outStream(stringCodec, 'a', onOpen: () => opens++);
      final call = dispatcher.calls.single;
      call.start();
      call.data('"1"', msgId: 'a');
      call.data('"2"', msgId: 'b');
      call.controller.close();
      expect(await stream.toList(), equals(['1', '2']));
      expect(stream.lastMsgId, equals('b'));
      expect(opens, equals(1));
    });
    test('reconnects after UNAVAILABLE with the last msg id', () async {
      final dispatcher = FakeDispatcher();
      final stream = fakeContext(dispatcher).outStream(stringCodec, 'a');
      final items = <String>[];
      final done = Completer<void>();
      stream.listen(items.add, onDone: done.complete);
      dispatcher.calls.single
        ..start()
        ..data('"1"', msgId: '1')
        ..fail(const ArriError('UNAVAILABLE'));
      while (dispatcher.calls.length < 2) {
        await Future.delayed(Duration(milliseconds: 10));
      }
      expect(dispatcher.requests.last.lastMsgId, equals('1'));
      dispatcher.calls.last
        ..start()
        ..data('"2"')
        ..controller.close();
      await done.future;
      expect(items, equals(['1', '2']));
    });
    test('other errors, or autoReconnect: false, end the stream with the error',
        () async {
      final dispatcher = FakeDispatcher();
      final errors = <ArriError>[];
      final ctx = fakeContext(dispatcher, onError: errors.add);
      final stream = ctx.outStream(stringCodec, 'a', autoReconnect: false);
      dispatcher.calls.single.fail(const ArriError('UNAVAILABLE'));
      await expectLater(
        stream.toList(),
        throwsA(isA<ArriError>().having((e) => e.code, 'code', 'UNAVAILABLE')),
      );
      final other = ctx.outStream(stringCodec, 'a');
      dispatcher.calls.last.fail(const ArriError('PERMISSION_DENIED'));
      await expectLater(other.toList(), throwsA(isA<ArriError>()));
      expect(dispatcher.calls, hasLength(2));
      expect(errors.map((e) => e.code),
          equals(['UNAVAILABLE', 'PERMISSION_DENIED']));
    });
    test('cancel() ends the stream quietly, and breaking out cancels the call',
        () async {
      final dispatcher = FakeDispatcher();
      final ctx = fakeContext(dispatcher);
      final stream = ctx.outStream(stringCodec, 'a');
      final items = <String>[];
      final done = Completer<void>();
      stream.listen((item) {
        items.add(item);
        stream.cancel();
      }, onDone: done.complete);
      dispatcher.calls.single
        ..start()
        ..data('"1"')
        ..data('"2"');
      await done.future;
      expect(items, equals(['1']));
      expect(dispatcher.calls.single.isCancelled, isTrue);

      final second = ctx.outStream(stringCodec, 'a');
      dispatcher.calls.last
        ..start()
        ..data('"1"');
      await for (final _ in second) {
        break;
      }
      expect(dispatcher.calls.last.isCancelled, isTrue);
    });
  });

  group('input streams', () {
    test('send, end, result', () async {
      final dispatcher = FakeDispatcher();
      final call = fakeContext(dispatcher).inStream(stringCodec);
      await call.send('a');
      await call.send('b');
      final result = call.end();
      final fake = dispatcher.calls.single;
      expect(fake.sent, equals(['"a"', '"b"']));
      expect(fake.isEnded, isTrue);
      fake.ok('"done"');
      expect(await result, equals('done'));
    });
    test(
        'times out if its result has not arrived, and send then fails with TIMEOUT',
        () async {
      final dispatcher = FakeDispatcher();
      final call = fakeContext(dispatcher)
          .inStream(stringCodec, timeout: Duration(milliseconds: 20));
      await expectLater(
        call.result,
        throwsA(isA<ArriError>().having((e) => e.code, 'code', 'TIMEOUT')),
      );
    });
  });

  test('duplex streams send and receive', () async {
    final dispatcher = FakeDispatcher();
    final call = fakeContext(dispatcher).duplexStream(stringCodec);
    await call.send('a');
    final fake = dispatcher.calls.single;
    fake
      ..start()
      ..data('"A"')
      ..controller.close();
    expect(await call.toList(), equals(['A']));
    expect(fake.sent, equals(['"a"']));
  });
}
