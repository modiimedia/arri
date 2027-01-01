import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:arri_client/arri_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:test/test.dart';
import 'package:test_client_dart/test_client.g.dart';
import 'package:test_client_dart/test_client_prefixed.g.dart' as prefixed;

// ARRI_TEST_PORT lets the tests run against a server on another port
final port = Platform.environment["ARRI_TEST_PORT"] ?? "2020";
final baseUrl = "http://127.0.0.1:$port";
const headers = {"x-test-header": "test"};

final _random = Random.secure();

String randomId() => List.generate(
    16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

ChatMessage chatMessage(String text) => ChatMessageText(
      id: randomId(),
      channelId: "1",
      userId: randomId(),
      date: DateTime.utc(2001, 1, 1, 16),
      text: text,
    );

Matcher isArriError(String code) =>
    isA<ArriError>().having((e) => e.code, 'code', code);

/// Fails unless [future] fails with an [ArriError] with [code]. Returns the error.
Future<ArriError> expectArriError(Future<Object?> future, String code) async {
  try {
    await future;
  } catch (err) {
    expect(err, isArriError(code));
    return err as ArriError;
  }
  fail("expected a $code error");
}

/// Settles [future] without reporting its error as unhandled
Future<Object?> settle(Future<Object?> future) =>
    future.then((_) => null, onError: (Object err) => err);

Future<void> sleep(int ms) => Future.delayed(Duration(milliseconds: ms));

/// Reads every item of [stream]. Completes with the error the stream failed with, if it did.
Future<ArriError?> drain<T>(Stream<T> stream, [void Function(T item)? onItem]) {
  final completer = Completer<ArriError?>();
  stream.listen(
    (item) => onItem?.call(item),
    onError: (Object err) {
      if (!completer.isCompleted) completer.complete(err as ArriError);
    },
    onDone: () {
      if (!completer.isCompleted) completer.complete(null);
    },
  );
  return completer.future;
}

final targetDate = DateTime.parse("2001-01-01T16:36:00.000Z");
final input = ObjectWithEveryType(
    any: {"hello": "world", "goodbye": "world"},
    boolean: true,
    string: "",
    timestamp: targetDate,
    float32: 1,
    float64: 1,
    int8: 1,
    uint8: 1,
    int16: 1,
    uint16: 1,
    int32: 1,
    uint32: 1,
    int64: BigInt.from(1),
    uint64: BigInt.from(1),
    enumerator: ObjectWithEveryTypeEnumerator.a,
    array: [true, false],
    object: ObjectWithEveryTypeObject(
      boolean: true,
      string: "",
      timestamp: targetDate,
    ),
    record: {
      "A": BigInt.from(1),
      "B": BigInt.from(0),
      "\"C\"\t": BigInt.from(1),
    },
    unionExternal: ObjectWithEveryTypeUnionExternalArray(
      value: ["foo", "bar", "baz"],
    ),
    unionInternal: ObjectWithEveryTypeUnionInternalCircle(radius: 15.5),
    unionAdjacent: ObjectWithEveryTypeUnionAdjacentBoolean(data: true),
    nestedObject: ObjectWithEveryTypeNestedObject(
      id: "",
      timestamp: targetDate,
      data: ObjectWithEveryTypeNestedObjectData(
          id: "",
          timestamp: targetDate,
          data: ObjectWithEveryTypeNestedObjectDataData(
            id: "",
            timestamp: targetDate,
          )),
    ),
    nestedArray: [
      [
        ObjectWithEveryTypeNestedArrayElementElement(
          id: "",
          timestamp: targetDate,
        )
      ]
    ]);

void main() {
  for (final transport in ["http", "ws"]) {
    group("[$transport]", () => transportTests(transport));
  }
  otherTests();
}

void transportTests(String transport) {
  final client = TestClient(
      baseUrl: baseUrl, headers: () => headers, transport: transport);
  tearDownAll(client.close);

  test("can handle RPCs with no input", () async {
    final result = await client.tests.nested.emptyParamsRequest();
    expect(result.message, equals("ok"));
  });
  test("can handle RPCs with no output", () async {
    await client.tests.nested
        .emptyResponseRequest(DefaultPayload(message: "ok"));
  });

  typeTests(client, transport);

  group("errors", () {
    test("server errors keep their code, message and data", () async {
      final err = await expectArriError(
        client.tests.sendError(
          SendErrorParams(
            code: "NOT_FOUND",
            message: "Book not found",
            data: {"bookId": "1"},
          ),
        ),
        "NOT_FOUND",
      );
      expect(err.message, equals("Book not found"));
      expect(err.data, equals({"bookId": "1"}));
      if (transport == "http") expect(err.httpStatus, equals(404));
    });
    test("codes that are not error codes are rejected as INVALID_INPUT",
        () async {
      final err = await expectArriError(
        client.tests.sendError(
          SendErrorParams(code: "MY_CUSTOM_ERROR", message: "custom"),
        ),
        "INVALID_INPUT",
      );
      expect(err.message, equals("MY_CUSTOM_ERROR is not a valid error code"));
    });
    test("missing auth header fails in middleware and fires onError", () async {
      final errors = <ArriError>[];
      final unauthenticatedClient = TestClient(
        baseUrl: baseUrl,
        transport: transport,
        onError: errors.add,
      );
      await expectArriError(
        unauthenticatedClient.tests.sendObject(input),
        "UNAUTHENTICATED",
      );
      await unauthenticatedClient.close();
      expect(errors.map((e) => e.code), equals(["UNAUTHENTICATED"]));
    });
    test("aborting a call fails it with CANCELLED", () async {
      final abort = Completer<void>();
      final future = client.tests.sendObject(input, abortTrigger: abort.future);
      abort.complete();
      await expectArriError(future, "CANCELLED");
    });
  });

  /// Polls the server until a tracked call's handler reaches [expected]
  Future<void> waitForCallStatus(String trackingId, String expected) async {
    final deadline = DateTime.now().add(Duration(seconds: 2));
    String? status;
    while (DateTime.now().isBefore(deadline)) {
      status = (await client.tests
              .getCallStatus(GetCallStatusParams(trackingId: trackingId)))
          .status
          .serialValue;
      if (status == expected) return;
      await sleep(20);
    }
    expect(status, equals(expected));
  }

  ({String trackingId, Map<String, String> headers}) tracked() {
    final trackingId = randomId();
    return (trackingId: trackingId, headers: {"x-tracking-id": trackingId});
  }

  group("cancellation reaches the server", () {
    test("a handler that finishes is reported as completed", () async {
      final t = tracked();
      final call = client.tests.uploadUntilCancelled(headers: t.headers);
      await call.send(UploadUntilCancelledItem(index: 0));
      await call.send(UploadUntilCancelledItem(index: 1));
      expect(await call.end(), equals(UploadUntilCancelledResponse(count: 2)));
      await waitForCallStatus(t.trackingId, "completed");
    });
    test("breaking out of an output stream stops its handler", () async {
      final t = tracked();
      var count = 0;
      await for (final _
          in client.tests.streamUntilCancelled(headers: t.headers)) {
        if (++count == 3) break;
      }
      await waitForCallStatus(t.trackingId, "aborted");
    });
    test("cancel() stops an input stream handler", () async {
      final t = tracked();
      final call = client.tests.uploadUntilCancelled(headers: t.headers);
      await call.send(UploadUntilCancelledItem(index: 0));
      await waitForCallStatus(t.trackingId, "running");
      call.cancel();
      await expectArriError(call.result, "CANCELLED");
      await waitForCallStatus(t.trackingId, "aborted");
    });
    test("completing abortTrigger stops a duplex stream handler", () async {
      final t = tracked();
      final abort = Completer<void>();
      final call = client.tests.echoUntilCancelled(
        headers: t.headers,
        abortTrigger: abort.future,
      );
      await call.send(EchoUntilCancelledItem(index: 7));
      final items = StreamIterator(call);
      expect(await items.moveNext(), isTrue);
      expect(items.current, equals(EchoUntilCancelledItem(index: 7)));
      abort.complete();
      // a local cancel ends the stream quietly
      expect(await items.moveNext(), isFalse);
      await waitForCallStatus(t.trackingId, "aborted");
    });
    test("closing the client stops every handler", () async {
      final closingClient = TestClient(
        baseUrl: baseUrl,
        headers: () => headers,
        transport: transport,
      );
      final outStream = tracked();
      final inStream = tracked();
      final duplex = tracked();
      final reading = drain(
        closingClient.tests.streamUntilCancelled(headers: outStream.headers),
      );
      final upload =
          closingClient.tests.uploadUntilCancelled(headers: inStream.headers);
      await upload.send(UploadUntilCancelledItem(index: 0));
      final echo =
          closingClient.tests.echoUntilCancelled(headers: duplex.headers);
      final echoReading = drain(echo);
      await echo.send(EchoUntilCancelledItem(index: 0));
      for (final t in [outStream, inStream, duplex]) {
        await waitForCallStatus(t.trackingId, "running");
      }
      await closingClient.close();
      await reading;
      await echoReading;
      await settle(upload.result);
      for (final t in [outStream, inStream, duplex]) {
        await waitForCallStatus(t.trackingId, "aborted");
      }
    });
  });

  group("timeouts", () {
    test(
        "a unary call that takes too long fails with TIMEOUT, and stops on the server",
        () async {
      final t = tracked();
      await expectArriError(
        client.tests.waitUntilCancelled(
          headers: t.headers,
          timeout: Duration(milliseconds: 100),
        ),
        "TIMEOUT",
      );
      await waitForCallStatus(t.trackingId, "aborted");
    });
    test("a call's timeout overrides the client's", () async {
      final timedClient = TestClient(
        baseUrl: baseUrl,
        headers: () => headers,
        transport: transport,
        timeout: Duration(milliseconds: 100),
      );
      await expectArriError(
        timedClient.tests.waitUntilCancelled(headers: tracked().headers),
        "TIMEOUT",
      );
      // calls that finish in time are unaffected
      expect(
        (await timedClient.tests.nested.emptyParamsRequest()).message,
        equals("ok"),
      );
      // Duration.zero turns the client's timeout off for one call
      final t = tracked();
      final abort = Completer<void>();
      final untimed = settle(
        timedClient.tests.waitUntilCancelled(
          headers: t.headers,
          timeout: Duration.zero,
          abortTrigger: abort.future,
        ),
      );
      await sleep(250);
      await waitForCallStatus(t.trackingId, "running");
      abort.complete();
      expect(await untimed, isArriError("CANCELLED"));
      await timedClient.close();
    });
    test("an input stream times out if its result has not arrived", () async {
      final t = tracked();
      final call = client.tests.uploadUntilCancelled(
        headers: t.headers,
        timeout: Duration(milliseconds: 200),
      );
      await call.send(UploadUntilCancelledItem(index: 0));
      // never ended
      await expectArriError(call.result, "TIMEOUT");
      await waitForCallStatus(t.trackingId, "aborted");
    });
  });

  group("errors partway through a stream", () {
    test("output stream", () async {
      final indexes = <int>[];
      final err = await drain(
        client.tests.streamThenFail(StreamThenFailParams(itemCount: 3)),
        (item) => indexes.add(item.index),
      );
      expect(err, isArriError("FAILED_PRECONDITION"));
      // not a reconnectable error, so the items arrive once
      expect(indexes, equals([0, 1, 2]));
      expect(err!.message, equals("failed partway through the stream"));
      expect(err.data, equals({"sent": 3}));
    });
    test("input stream, while the client is still sending", () async {
      final call = client.tests.uploadThenFail();
      final sends = [
        settle(call.send(FailingStreamItem(index: 0, fail: false))),
        settle(call.send(FailingStreamItem(index: 1, fail: true))),
        settle(call.send(FailingStreamItem(index: 2, fail: false))),
        settle(call.send(FailingStreamItem(index: 3, fail: false))),
      ];
      final err = await expectArriError(call.result, "FAILED_PRECONDITION");
      expect(err.data, equals({"index": 1}));
      // sends after the failure may succeed or fail, but must finish
      await Future.wait(sends);
      // once the call has failed, sending gets the same error
      expect(
        await settle(call.send(FailingStreamItem(index: 4, fail: false))),
        same(err),
      );
    });
    test("input stream, sending after end() fails with STREAM_CLOSED",
        () async {
      final call = client.tests.uploadThenFail();
      await call.send(FailingStreamItem(index: 0, fail: false));
      expect(await call.end(), equals(UploadThenFailResponse(count: 1)));
      final err = await expectArriError(
        call.send(FailingStreamItem(index: 1, fail: false)),
        "STREAM_CLOSED",
      );
      expect(err.message, equals("send() was called after end()"));
    });
    test("duplex stream, while the client is still sending", () async {
      final call = client.tests.echoThenFail();
      final sends = [
        settle(call.send(FailingStreamItem(index: 0, fail: false))),
        settle(call.send(FailingStreamItem(index: 1, fail: false))),
        settle(call.send(FailingStreamItem(index: 2, fail: true))),
        settle(call.send(FailingStreamItem(index: 3, fail: false))),
      ];
      final echoed = <int>[];
      final err = await drain(call, (item) => echoed.add(item.index));
      expect(err, isArriError("FAILED_PRECONDITION"));
      expect(echoed, equals([0, 1]));
      expect(err!.data, equals({"index": 2}));
      await Future.wait(sends);
    });
  });

  group("concurrency", () {
    test("many calls of every kind at once", () async {
      await Future.wait([
        for (var i = 0; i < 20; i++)
          () async {
            final result = await client.tests
                .sendObject(input.copyWith(string: "call $i"));
            expect(result.string, equals("call $i"));
          }(),
        for (var i = 0; i < 5; i++)
          () async {
            expect(
                await client.tests.streamTenEventsThenEnd().length, equals(10));
          }(),
        for (var i = 0; i < 5; i++)
          () async {
            final call = client.tests.uploadChatMessages();
            for (var j = 0; j <= i; j++) {
              await call.send(chatMessage("$i-$j"));
            }
            expect((await call.end()).count, equals(i + 1));
          }(),
        for (var i = 0; i < 5; i++)
          () async {
            final call = client.tests.echoObjectStream();
            final sent = [
              for (var j = 0; j < 3; j++) input.copyWith(string: "$i-$j"),
            ];
            final reading = call.map((item) => item.string).toList();
            for (final item in sent) {
              await call.send(item);
            }
            await call.end();
            expect(await reading, equals(sent.map((item) => item.string)));
          }(),
      ]);
    });
    test("calls share the connection the transport defines", () async {
      final infos = await Future.wait(
        [0, 1, 2].map((_) => client.tests.callInfo()),
      );
      final connectionIds = infos.map((i) => i.connectionId).toSet();
      // every call on a WebSocket shares it, and each plain HTTP call is its own connection
      expect(connectionIds.length, equals(transport == "ws" ? 1 : 3));
    });
  });

  group("headers", () {
    test("custom headers, client version and transport reach the server",
        () async {
      final info = await client.tests.callInfo(
        headers: {"x-custom-header": "hello", "X-Mixed-Case": "World"},
      );
      expect(info.transport, equals(transport));
      expect(info.clientVersion, equals("10"));
      expect(info.headers["x-test-header"], equals("test"));
      expect(info.headers["x-custom-header"], equals("hello"));
      // header names are case-insensitive and arrive lowercased
      expect(info.headers["x-mixed-case"], equals("World"));
    });
    test("call headers override client headers", () async {
      final info = await client.tests.callInfo(
        headers: {"x-test-header": "override"},
      );
      expect(info.headers["x-test-header"], equals("override"));
    });
    test("can use async functions for headers", () async {
      final asyncClient = TestClient(
        baseUrl: baseUrl,
        transport: transport,
        headers: () async {
          await sleep(50);
          return headers;
        },
      );
      final result = await asyncClient.tests.nested.emptyParamsRequest();
      await asyncClient.close();
      expect(result.message, equals("ok"));
    });
    test("call headers are merged over client headers", () async {
      final headerlessClient =
          TestClient(baseUrl: baseUrl, transport: transport);
      final result = await headerlessClient.tests.nested
          .emptyParamsRequest(headers: headers);
      await headerlessClient.close();
      expect(result.message, equals("ok"));
    });
  });

  group("output streams", () {
    test("await for until the server ends the stream", () async {
      final messages = <ChatMessage>[];
      await for (final msg in client.tests.streamTenEventsThenEnd()) {
        expect(
          switch (msg) {
            ChatMessageText(:final date) => date,
            ChatMessageImage(:final date) => date,
            ChatMessageUrl(:final date) => date,
          },
          isA<DateTime>(),
        );
        messages.add(msg);
      }
      expect(messages.length, equals(10));
    });
    test("listen: onOpen, then every item, then onDone", () async {
      final events = <String>[];
      final done = Completer<void>();
      client.tests
          .streamTenEventsThenEnd(onOpen: () => events.add("open"))
          .listen(
        (_) => events.add("message"),
        onError: done.completeError,
        onDone: () {
          events.add("done");
          done.complete();
        },
      );
      await done.future;
      expect(events, equals(["open", ...List.filled(10, "message"), "done"]));
    });
    test("breaking out of the loop cancels an endless stream", () async {
      var count = 0;
      await for (final msg
          in client.tests.streamMessages(ChatMessageParams(channelId: "1"))) {
        switch (msg) {
          case ChatMessageText():
            expect(msg.channelId, equals("1"));
            expect(msg.text, isA<String>());
          case ChatMessageImage():
            expect(msg.channelId, equals("1"));
            expect(msg.image, isA<String>());
          case ChatMessageUrl():
            expect(msg.channelId, equals("1"));
            expect(msg.url, isA<String>());
        }
        count++;
        if (count >= 12) break;
      }
      expect(count, equals(12));
    });
    test("cancel() ends a stream quietly", () async {
      var count = 0;
      var errored = false;
      final done = Completer<void>();
      final stream =
          client.tests.streamMessages(ChatMessageParams(channelId: "1"));
      stream.listen(
        (_) {
          count++;
          if (count == 5) stream.cancel();
        },
        onError: (_) => errored = true,
        onDone: done.complete,
      );
      await done.future;
      expect(count, equals(5));
      expect(errored, isFalse);
    });
    test("large messages", () async {
      var count = 0;
      await for (final msg in client.tests.streamLargeObjects()) {
        expect(msg.objects.length, equals(10000));
        count++;
        if (count >= 3) break;
      }
      expect(count, equals(3));
    }, timeout: Timeout(Duration(seconds: 30)));
    test("stream errors reach the listener", () async {
      final unauthenticatedClient =
          TestClient(baseUrl: baseUrl, transport: transport);
      expect(
        await drain(unauthenticatedClient.tests.streamTenEventsThenEnd()),
        isArriError("UNAUTHENTICATED"),
      );
      await unauthenticatedClient.close();
    });
    test("anonymous input and output types", () async {
      var count = 0;
      await for (final user
          in client.users.watchUser(UsersWatchUserInput(userId: "12345"))) {
        expect(user.id, equals("12345"));
        expect(user.createdAt, isA<DateTime>());
        count++;
      }
      expect(count, equals(10));
    });
  });

  group("output stream resilience", () {
    test("reconnects when the server cannot continue the stream", () async {
      var opens = 0;
      final counts = <int>[];
      final done = Completer<void>();
      final stream = client.tests.streamAutoReconnect(
        AutoReconnectParams(messageCount: 10),
        onOpen: () => opens++,
      );
      stream.listen(
        (msg) {
          counts.add(msg.count);
          if (counts.length == 30) stream.cancel();
        },
        onError: done.completeError,
        onDone: done.complete,
      );
      await done.future;
      expect(opens, equals(3));
      // each connection starts the count over
      expect(counts.sublist(0, 11), equals([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 1]));
    });
    test("reconnects with new credentials", () async {
      final dynamicClient = TestClient(
        baseUrl: baseUrl,
        transport: transport,
        headers: () => {"x-test-header": randomId()},
      );
      var opens = 0;
      var messageCount = 0;
      final done = Completer<void>();
      final stream = dynamicClient.tests
          .streamRetryWithNewCredentials(onOpen: () => opens++);
      stream.listen(
        (_) {
          messageCount++;
          if (messageCount == 40) stream.cancel();
        },
        onError: done.completeError,
        onDone: done.complete,
      );
      await done.future;
      await dynamicClient.close();
      expect(messageCount, equals(40));
      expect(opens, equals(4));
    });
    test("reusing expired credentials fails the reconnect", () async {
      final staticId = randomId();
      final staticClient = TestClient(
        baseUrl: baseUrl,
        transport: transport,
        headers: () => {"x-test-header": staticId},
      );
      var messageCount = 0;
      final err = await drain(
        staticClient.tests.streamRetryWithNewCredentials(),
        (_) => messageCount++,
      );
      expect(err, isArriError("PERMISSION_DENIED"));
      await staticClient.close();
      expect(messageCount, equals(10));
    });
    test("resumes after the last item it received", () async {
      var opens = 0;
      final stream = client.tests.streamResumable(
        StreamResumableParams(total: 20, perConnection: 5),
        onOpen: () => opens++,
      );
      final indexes = await stream.map((item) => item.index).toList();
      expect(indexes, equals(List.generate(20, (i) => i)));
      expect(opens, equals(4));
      expect(stream.lastMsgId, equals("19"));
    });
    test("a stream can resume from a known id", () async {
      final indexes = await client.tests
          .streamResumable(
            StreamResumableParams(total: 5, perConnection: 5),
            lastMsgId: "2",
          )
          .map((item) => item.index)
          .toList();
      expect(indexes, equals([3, 4]));
    });
    test("autoReconnect: false surfaces the error", () async {
      final counts = <int>[];
      final err = await drain(
        client.tests.streamAutoReconnect(
          AutoReconnectParams(messageCount: 5),
          autoReconnect: false,
        ),
        (msg) => counts.add(msg.count),
      );
      expect(err, isArriError("UNAVAILABLE"));
      expect(counts, equals([1, 2, 3, 4, 5]));
    });
    test("heartbeats keep an idle stream open", () async {
      // the server sends heartbeats every 500ms, and clients give up after 1000ms of silence
      var opens = 0;
      final indexes = await client.tests
          .streamWithPause(
            StreamWithPauseParams(pauseMs: 1600),
            onOpen: () => opens++,
          )
          .map((item) => item.index)
          .toList();
      expect(indexes, equals([0, 1]));
      expect(opens, equals(1));
    });
  });

  group("input streams", () {
    test("send items then end", () async {
      final call = client.tests.uploadChatMessages();
      final sent = [chatMessage("a"), chatMessage("b"), chatMessage("c")];
      for (final msg in sent) {
        await call.send(msg);
      }
      final result = await call.end();
      expect(result.count, equals(3));
      expect(result.messages, equals(sent));
    });
    test("empty input stream", () async {
      final result = await client.tests.uploadChatMessages().end();
      expect(result, equals(UploadChatMessagesResult(count: 0, messages: [])));
    });
    test("cancel fails the result with CANCELLED", () async {
      final call = client.tests.uploadChatMessages();
      await call.send(chatMessage("a"));
      call.cancel();
      await expectArriError(call.result, "CANCELLED");
    });
  });

  group("duplex streams", () {
    test("echoes every item in order", () async {
      final call = client.tests.echoObjectStream();
      final sent = [
        for (var i = 0; i < 5; i++)
          input.copyWith(string: "item $i", int64: BigInt.from(i)),
      ];
      final reading = call.toList();
      for (final item in sent) {
        await call.send(item);
      }
      await call.end();
      expect(await reading, equals(sent));
    });
    test("cancelling ends the stream quietly", () async {
      final call = client.tests.echoObjectStream();
      await call.send(input);
      await for (final item in call) {
        expect(item.string, equals(input.string));
        break;
      }
    });
  });
}

void otherTests() {
  test("[http] an expired logical connection is replaced", () async {
    final httpClient =
        TestClient(baseUrl: baseUrl, headers: () => headers, transport: "http");
    Future<int> upload() async {
      final call = httpClient.tests.uploadChatMessages();
      await call.send(chatMessage("a"));
      return (await call.end()).count;
    }

    expect(await upload(), equals(1));
    // the test server closes idle logical connections after 1000ms
    await sleep(1500);
    expect(await upload(), equals(1));
    await httpClient.close();
  });

  test("[http] a logical connection can't be used by someone else", () async {
    final connect = await http.post(
      Uri.parse("$baseUrl/rpcs/arri/connect"),
      headers: headers,
    );
    expect(connect.statusCode, equals(200));
    final connectionId = json.decode(connect.body)["connectionId"] as String;
    Future<http.Response> call(String testHeader) => http.post(
          Uri.parse("$baseUrl/rpcs/tests/send-object"),
          headers: {
            "x-test-header": testHeader,
            "arri-connection-id": connectionId,
            "req-id": randomId(),
            "content-type": "application/json",
          },
          body: "{}",
        );
    // the test server identifies requesters by x-test-header
    final res = await call("someone-else");
    expect(res.statusCode, equals(404));
    final body = json.decode(res.body);
    expect(body["code"], equals("NOT_FOUND"));
    expect(body["type"], equals("UNKNOWN_CONNECTION"));
    // the opener can still use it. The body is invalid, so it fails after the identity check
    expect((await call(headers["x-test-header"]!)).statusCode, equals(400));
  });

  test("a transport can be chosen per call", () async {
    final client = TestClient(baseUrl: baseUrl, headers: () => headers);
    final results = await Future.wait([
      client.tests.sendObject(input),
      client.tests.sendObject(input, transport: "ws"),
    ]);
    await client.close();
    expect(results, equals([input, input]));
  });

  test("the app definition's first transport is the default", () async {
    final client = TestClient(baseUrl: baseUrl, headers: () => headers);
    expect((await client.tests.callInfo()).transport, equals("http"));
    await client.close();
  });

  test("a custom http client can be passed to the HTTP dispatcher", () async {
    final ioClient = IOClient(HttpClient());
    final client = TestClient(
      baseUrl: baseUrl,
      headers: () => headers,
      dispatchers: [HttpDispatcher(httpClient: ioClient)],
    );
    expect(await client.tests.sendObject(input), equals(input));
    await client.close();
    // the dispatcher doesn't close a client it was given
    expect(
      (await ioClient.post(
        Uri.parse("$baseUrl/rpcs/tests/nested/empty-params-request"),
        headers: headers,
      ))
          .statusCode,
      equals(200),
    );
    ioClient.close();
  });

  test("[http] sending an invalid body returns INVALID_INPUT", () async {
    final res = await http.post(
      Uri.parse("$baseUrl/rpcs/tests/send-object"),
      headers: {...headers, "content-type": "application/json"},
    );
    expect(res.statusCode, equals(400));
    final body = json.decode(res.body);
    expect(body["code"], equals("INVALID_INPUT"));
    expect(body["message"], isA<String>());
  });

  group("browser origins", () {
    // the only origin the test server allows
    const allowedOrigin = "https://allowed.arri.test";
    const otherOrigin = "https://other.arri.test";

    Future<http.StreamedResponse> preflight(String origin) =>
        http.Client().send(
          http.Request("OPTIONS", Uri.parse("$baseUrl/rpcs/tests/send-object"))
            ..headers.addAll({
              "origin": origin,
              "access-control-request-method": "POST",
              "access-control-request-headers": "content-type, x-test-header",
            }),
        );

    test("[http] preflight requests from allowed origins are answered",
        () async {
      final res = await preflight(allowedOrigin);
      expect(res.statusCode, equals(204));
      expect(res.headers["access-control-allow-origin"], equals(allowedOrigin));
      expect(res.headers["access-control-allow-methods"], equals("POST"));
      expect(
        res.headers["access-control-allow-headers"],
        contains("x-test-header"),
      );
    });
    test("[http] calls from other origins are rejected", () async {
      final res = await preflight(otherOrigin);
      expect(res.headers["access-control-allow-origin"], isNull);
      // text/plain, so a browser would send it without a preflight
      final call = await http.post(
        Uri.parse("$baseUrl/rpcs/tests/send-object"),
        headers: {
          ...headers,
          "origin": otherOrigin,
          "content-type": "text/plain"
        },
        body: "{}",
      );
      expect(call.statusCode, equals(403));
      expect(json.decode(call.body)["code"], equals("PERMISSION_DENIED"));
      expect(call.headers["access-control-allow-origin"], isNull);
    });
    test("[http] calls from the server's own origin are accepted", () async {
      final res = await http.post(
        Uri.parse("$baseUrl/rpcs/tests/nested/empty-params-request"),
        headers: {...headers, "origin": baseUrl},
      );
      expect(res.statusCode, equals(200));
    });
    test(
        "[http] responses to allowed origins carry CORS headers, errors included",
        () async {
      final res = await http.post(
        Uri.parse("$baseUrl/rpcs/tests/send-object"),
        headers: {"origin": allowedOrigin},
        body: "{}",
      );
      // no x-test-header, so the middleware rejects it
      expect(res.statusCode, equals(401));
      expect(res.headers["access-control-allow-origin"], equals(allowedOrigin));
      expect(
        res.headers["access-control-expose-headers"],
        allOf(contains("heartbeat-interval"), contains("x-request-id")),
      );
    });

    /// Sends a raw upgrade request, since WebSocket clients don't let you set the Origin header.
    /// Completes with 101 when the upgrade is accepted, or the status it was rejected with.
    Future<int> upgradeStatus([String? origin]) async {
      final httpClient = HttpClient();
      final request =
          await httpClient.getUrl(Uri.parse("$baseUrl/rpcs/arri/ws"));
      request.headers
        ..set("connection", "Upgrade")
        ..set("upgrade", "websocket")
        ..set("sec-websocket-version", "13")
        ..set("sec-websocket-key", "dGhlIHNhbXBsZSBub25jZQ==")
        ..set("x-test-header", "test");
      if (origin != null) request.headers.set("origin", origin);
      final response = await request.close();
      final status = response.statusCode;
      if (status == 101) {
        (await response.detachSocket()).destroy();
      } else {
        await response.drain<void>();
      }
      httpClient.close(force: true);
      return status;
    }

    test("[ws] only allowed origins can open a socket", () async {
      expect(await upgradeStatus(allowedOrigin), equals(101));
      expect(await upgradeStatus(otherOrigin), equals(403));
      // the server's own origin
      expect(await upgradeStatus(baseUrl), equals(101));
      // requests without an Origin don't come from browsers
      expect(await upgradeStatus(), equals(101));
    });
  });

  group("rejected WebSocket connections", () {
    TestClient rejectedClient(String code) => TestClient(
          baseUrl: baseUrl,
          headers: () => headers,
          transport: "ws",
          dispatchers: [
            WsDispatcher(
              url: "ws://127.0.0.1:$port/rpcs/arri/ws?reject-connection=$code",
            ),
          ],
        );

    for (final code in ["UNAUTHENTICATED", "PERMISSION_DENIED"]) {
      test("calls fail with the server's error ($code)", () async {
        final rejected = rejectedClient(code);
        final err = await expectArriError(
          rejected.tests.nested.emptyParamsRequest(),
          code,
        );
        expect(err.message, equals("connection rejected with $code"));
        await rejected.close();
      });
    }
    test("output streams don't reconnect after a rejection", () async {
      final rejected = rejectedClient("UNAUTHENTICATED");
      var opens = 0;
      final err = await drain(
        rejected.tests.streamMessages(
          ChatMessageParams(channelId: "1"),
          onOpen: () => opens++,
        ),
      );
      expect(err, isArriError("UNAUTHENTICATED"));
      expect(opens, equals(0));
      await rejected.close();
    });
  });

  test("arri.describe returns the app definition", () async {
    final res = await http.post(
      Uri.parse("$baseUrl/rpcs/arri/describe"),
      headers: headers,
    );
    expect(res.statusCode, equals(200));
    final def = json.decode(res.body);
    expect(def["schemaVersion"], equals("0.1.0"));
    expect(def["info"]["version"], equals("10"));
    const everyKind = ["unary", "out_stream", "in_stream", "duplex_stream"];
    expect(
      def["transports"],
      equals({
        "http": {"prefix": "/rpcs", "supportedKinds": everyKind},
        "ws": {"path": "/rpcs/arri/ws", "supportedKinds": everyKind},
      }),
    );
    expect(
      def["procedures"]["tests.sendObject"]["httpPath"],
      equals("/rpcs/tests/send-object"),
    );
    expect(TestClient.transports, equals(def["transports"]));
    expect(def["definitions"]["ManuallyAddedModel"], isNotNull);
  });
}

void typeTests(TestClient client, String transport) {
  test("can send/receive objects with every field type", () async {
    final result = await client.tests.sendObject(input);
    expect(result, equals(input));
    final input2 = input.copyWith(int16: 999);
    final result2 = await client.tests.sendObject(input2);
    expect(result2, equals(input2));
    expect(input == input2, equals(false));
  });
  test("can send/receive objects with snake_case keys", () async {
    final payload = ObjectWithSnakeCaseKeys(
      createdAt: targetDate,
      displayName: "testing 123",
      phoneNumber: "211-211-2111",
      emailAddress: "johndoe@gmail",
      externalEvent: ObjectWithSnakeCaseKeysExternalEventUserCreated(
        value:
            ObjectWithSnakeCaseKeysExternalEventUserCreatedValue(userId: "1"),
      ),
      internalEvent:
          ObjectWithSnakeCaseKeysInternalEventUserUpdated(userId: "1"),
      adjacentEvent: ObjectWithSnakeCaseKeysAdjacentEventUserCreated(
        eventData: ObjectWithSnakeCaseKeysAdjacentEventUserCreatedEventData(
            userId: "1"),
      ),
    );
    final result = await client.tests.sendObjectWithSnakeCaseKeys(payload);
    expect(result, equals(payload));
  });
  test("can send/receive objects with PascalCase keys", () async {
    final payload = ObjectWithPascalCaseKeys(
      createdAt: targetDate,
      displayName: "testing 123",
      phoneNumber: null,
      externalEvent: ObjectWithPascalCaseKeysExternalEventUserCreated(
        value:
            ObjectWithPascalCaseKeysExternalEventUserCreatedValue(userId: "1"),
      ),
      internalEvent: ObjectWithPascalCaseKeysInternalEventUserUpdated(
        userId: "1",
        updatedAt: targetDate,
      ),
      adjacentEvent:
          ObjectWithPascalCaseKeysAdjacentEventUserUpdated(eventData: "hello"),
    );
    final result = await client.tests.sendObjectWithPascalCaseKeys(payload);
    expect(result, equals(payload));
    final payload2 = payload.copyWith(
      phoneNumber: () => "2112112111",
      emailAddress: () => "johndoe@gmail.com",
    );
    final result2 = await client.tests.sendObjectWithPascalCaseKeys(payload2);
    expect(result2, equals(payload2));
  });
  test("can send/receive objects with kebab-case keys", () async {
    final payload = ObjectWithKebabCaseKeys(
      createdAt: targetDate,
      displayName: "testing 123",
      phoneNumber: null,
      externalEvent: null,
      internalEvent: ObjectWithKebabCaseKeysInternalEventUserUpdated(
        userId: "1",
        updatedAt: targetDate,
      ),
      adjacentEvent: ObjectWithKebabCaseKeysAdjacentEventUserCreated(
        eventData: ObjectWithKebabCaseKeysAdjacentEventUserCreatedEventData(
            userId: "1"),
      ),
    );
    final result = await client.tests.sendObjectWithKebabCaseKeys(payload);
    expect(result, equals(payload));
    final payload2 = payload.copyWith(
      externalEvent: () => ObjectWithKebabCaseKeysExternalEventUserDeleted(
        value:
            ObjectWithKebabCaseKeysExternalEventUserDeletedValue(userId: "1"),
      ),
      adjacentEvent:
          ObjectWithKebabCaseKeysAdjacentEventUserUpdated(eventData: "hello"),
    );
    final result2 = await client.tests.sendObjectWithKebabCaseKeys(payload2);
    expect(result2, equals(payload2));
  });
  test("can send/receive objects with partial fields", () async {
    final input = ObjectWithEveryOptionalType(
      int16: 0,
      int64: BigInt.zero,
      nestedArray: [
        [
          ObjectWithEveryOptionalTypeNestedArrayElementElement(
            id: "",
            timestamp: DateTime.now(),
          )
        ]
      ],
    );
    final result = await client.tests.sendPartialObject(input);
    expect(result.string, equals(null));
    expect(result.int16, equals(0));
    expect(result.int64, equals(BigInt.zero));
    expect(result.nestedArray?[0][0].id, equals(""));
  });
  test("can send/receive objects with nullable fields", () async {
    final input = ObjectWithEveryNullableType(
      any: null,
      boolean: null,
      string: null,
      timestamp: null,
      float32: null,
      float64: null,
      int8: null,
      uint8: null,
      int16: null,
      uint16: null,
      int32: null,
      uint32: null,
      int64: null,
      uint64: null,
      enumerator: null,
      array: null,
      object: null,
      record: null,
      unionExternal: null,
      unionInternal: null,
      unionAdjacent: null,
      nestedObject: null,
      nestedArray: null,
    );
    final result = await client.tests.sendObjectWithNullableFields(input);
    expect(result.string, equals(null));
    expect(result.array, equals(null));
    final input2 = ObjectWithEveryNullableType(
      any: {"hello": "world", "goodbye": "world"},
      boolean: true,
      string: "",
      timestamp: DateTime.now(),
      float32: 1,
      float64: 1,
      int8: 1,
      uint8: 1,
      int16: 1,
      uint16: 1,
      int32: 1,
      uint32: 1,
      int64: BigInt.from(1),
      uint64: BigInt.from(1),
      enumerator: ObjectWithEveryNullableTypeEnumerator.a,
      array: [true, false],
      object: ObjectWithEveryNullableTypeObject(
          boolean: true, string: "", timestamp: DateTime.now()),
      record: {
        "A": BigInt.from(1),
        "B": BigInt.from(0),
      },
      unionExternal:
          ObjectWithEveryNullableTypeUnionExternalBoolean(value: true),
      unionInternal:
          ObjectWithEveryNullableTypeUnionInternalCircle(radius: 15.5),
      unionAdjacent:
          ObjectWithEveryNullableTypeUnionAdjacentBoolean(data: true),
      nestedObject: ObjectWithEveryNullableTypeNestedObject(
        id: "",
        timestamp: DateTime.now(),
        data: ObjectWithEveryNullableTypeNestedObjectData(
            id: "",
            timestamp: DateTime.now(),
            data: ObjectWithEveryNullableTypeNestedObjectDataData(
              id: "",
              timestamp: DateTime.now(),
            )),
      ),
      nestedArray: [
        [
          ObjectWithEveryNullableTypeNestedArrayElementElement(
            id: "",
            timestamp: DateTime.now(),
          )
        ]
      ],
    );
    final result2 = await client.tests.sendObjectWithNullableFields(input2);
    expect(result2.nestedArray?.length, equals(1));
    expect(result2.nestedArray?.length, equals(1));
    expect(result2.nestedArray?[0]?[0]?.id, equals(""));
    expect(result2.nestedObject?.data?.id, equals(""));
    expect(result2.int64, equals(BigInt.from(1)));
    expect(result2.unionExternal, equals(input2.unionExternal));
    expect(result2.unionInternal, equals(input2.unionInternal));
    expect(result2.unionAdjacent, equals(input2.unionAdjacent));
  });
  test("can send/receive recursive objects", () async {
    final input = RecursiveObject(
      left: RecursiveObject(
        left: RecursiveObject(
          left: null,
          right: null,
          value: "depth2",
        ),
        right: null,
        value: "depth1",
      ),
      right: RecursiveObject(
        left: null,
        right: null,
        value: "depth1,",
      ),
      value: "depth0",
    );
    final result = await client.tests.sendRecursiveObject(input);
    expect(result.left?.left?.left, equals(null));
    expect(result.left?.left?.value, equals("depth2"));
  });
  group("can send/receive recursive unions", () {
    test("externally tagged", () async {
      final input = RecursiveUnionExternalChildren(
        value: [
          RecursiveUnionExternalChild(
            value: RecursiveUnionExternalText(value: "hello world"),
          ),
          RecursiveUnionExternalShape(
            value: RecursiveUnionExternalShapeValue(
              width: 1,
              height: 2,
              color: "blue",
            ),
          ),
          RecursiveUnionExternalChildren(
            value: [RecursiveUnionExternalText(value: "hello world")],
          ),
        ],
      );
      final result = await client.tests.sendRecursiveUnionExternal(input);
      expect(result, equals(input));
    });
    test("internally tagged", () async {
      final input = RecursiveUnionInternalChildren(
        data: [
          RecursiveUnionInternalChild(
            data: RecursiveUnionInternalText(data: "hello world"),
          ),
          RecursiveUnionInternalShape(
            data: RecursiveUnionInternalShapeData(
              width: 1,
              height: 2,
              color: "blue",
            ),
          ),
          RecursiveUnionInternalChildren(
            data: [RecursiveUnionInternalText(data: "hello world")],
          ),
        ],
      );
      final result = await client.tests.sendRecursiveUnionInternal(input);
      expect(result, equals(input));
    });
    test("adjacently tagged", () async {
      final input = RecursiveUnionAdjacentChildren(
        data: [
          RecursiveUnionAdjacentChild(
            data: RecursiveUnionAdjacentText(data: "hello world"),
          ),
          RecursiveUnionAdjacentShape(
            data: RecursiveUnionAdjacentShapeData(
              width: 1,
              height: 2,
              color: "blue",
            ),
          ),
          RecursiveUnionAdjacentChildren(
            data: [RecursiveUnionAdjacentText(data: "hello world")],
          ),
        ],
      );
      final result = await client.tests.sendRecursiveUnionAdjacent(input);
      expect(result, equals(input));
    });
  });

  group("can send/receive discriminators with empty objects", () {
    final cases = <String, DiscriminatorWithEmptyObject>{
      "EMPTY": DiscriminatorWithEmptyObjectEmpty(),
      "NOT_EMPTY": DiscriminatorWithEmptyObjectNotEmpty(
        foo: "hello world",
        bar: 1.5,
        baz: true,
      ),
    };
    cases.forEach((name, payload) {
      test(name, () async {
        final result =
            await client.tests.sendDiscriminatorWithEmptyObject(payload);
        expect(result, equals(payload));
      });
    });
  });

  group("can send/receive internally tagged unions", () {
    final timestamp = DateTime.parse("2001-01-01T16:00:00.000Z");
    const encodedString = "a b&c=d/é?#+";
    final cases = <String, UnionInternalGetRequest>{
      "empty variant": UnionInternalGetRequestEmpty(),
      "null values": UnionInternalGetRequestWithFields(
        string: "hello world",
        nullableString: null,
        float64: 1.5,
        int64: BigInt.from(-5),
        boolean: false,
        timestamp: timestamp,
        nullableEnum: null,
      ),
      "all values set": UnionInternalGetRequestWithFields(
        string: "hello world",
        nullableString: "hello world",
        optionalString: "hello world",
        float64: 1.5,
        int64: BigInt.from(5),
        boolean: true,
        timestamp: timestamp,
        nullableEnum: UnionInternalGetRequestWithFieldsNullableEnum.b,
      ),
      "values that need to be url encoded": UnionInternalGetRequestWithFields(
        string: encodedString,
        nullableString: encodedString,
        optionalString: encodedString,
        float64: 1.5,
        int64: BigInt.from(5),
        boolean: true,
        timestamp: timestamp,
        nullableEnum: UnionInternalGetRequestWithFieldsNullableEnum.a,
      ),
      'non-nullable string set to "null"': UnionInternalGetRequestWithFields(
        string: "null",
        nullableString: null,
        float64: 1.5,
        int64: BigInt.from(5),
        boolean: true,
        timestamp: timestamp,
        nullableEnum: null,
      ),
    };
    cases.forEach((name, payload) {
      test(name, () async {
        final result = await client.tests.sendUnionInternalGetRequest(payload);
        expect(result, equals(payload));
      });
    });
  });

  group("can send/receive union variant shapes", () {
    final internal = <UnionVariantShapesInternal>[
      UnionVariantShapesInternalEmpty(),
      UnionVariantShapesInternalAllOptional(),
      UnionVariantShapesInternalAllOptional(second: 1),
      UnionVariantShapesInternalAllOptional(first: "a", second: 1),
      UnionVariantShapesInternalMixed(required: "a", nullable: null),
      UnionVariantShapesInternalMixed(
        required: "a",
        optional: "b",
        nullable: "c",
      ),
      UnionVariantShapesInternalNested(
        array: [UnionVariantShapesInternalNestedArrayElement(id: "a")],
        record: {"a": BigInt.from(-1)},
        object: UnionVariantShapesInternalNestedObject(timestamp: targetDate),
      ),
    ];
    final external = <UnionVariantShapesExternal>[
      UnionVariantShapesExternalEmpty(
        value: UnionVariantShapesExternalEmptyValue(),
      ),
      UnionVariantShapesExternalAllOptional(
        value: UnionVariantShapesExternalAllOptionalValue(),
      ),
      UnionVariantShapesExternalAllOptional(
        value: UnionVariantShapesExternalAllOptionalValue(second: 1),
      ),
      UnionVariantShapesExternalMixed(
        value: UnionVariantShapesExternalMixedValue(
          required: "a",
          nullable: null,
        ),
      ),
      UnionVariantShapesExternalMixed(
        value: UnionVariantShapesExternalMixedValue(
          required: "a",
          optional: "b",
          nullable: "c",
        ),
      ),
    ];
    final adjacent = <UnionVariantShapesAdjacent>[
      UnionVariantShapesAdjacentEmpty(
        data: UnionVariantShapesAdjacentEmptyData(),
      ),
      UnionVariantShapesAdjacentAllOptional(
        data: UnionVariantShapesAdjacentAllOptionalData(),
      ),
      UnionVariantShapesAdjacentAllOptional(
        data: UnionVariantShapesAdjacentAllOptionalData(second: 1),
      ),
      UnionVariantShapesAdjacentMixed(
        data: UnionVariantShapesAdjacentMixedData(
          required: "a",
          nullable: null,
        ),
      ),
      UnionVariantShapesAdjacentMixed(
        data: UnionVariantShapesAdjacentMixedData(
          required: "a",
          optional: "b",
          nullable: "c",
        ),
      ),
    ];
    final defaults = UnionVariantShapes(
      internal: internal[0],
      external: external[0],
      adjacent: adjacent[0],
    );
    Future<void> roundTrip(UnionVariantShapes payload) async {
      final result = await client.tests.sendUnionVariantShapes(payload);
      expect(result, equals(payload));
    }

    for (final value in internal) {
      test("internally tagged ${value.toJsonString()}", () async {
        await roundTrip(defaults.copyWith(internal: value));
      });
    }
    for (final value in external) {
      test("externally tagged ${value.toJsonString()}", () async {
        await roundTrip(defaults.copyWith(external: value));
      });
    }
    for (final value in adjacent) {
      test("adjacently tagged ${value.toJsonString()}", () async {
        await roundTrip(defaults.copyWith(adjacent: value));
      });
    }
  });

  group("can send/receive union variant types", () {
    final external = <UnionVariantTypesExternal>[
      UnionVariantTypesExternalString(value: "hello world"),
      UnionVariantTypesExternalInt64(value: BigInt.from(-5)),
      UnionVariantTypesExternalUint64(value: BigInt.from(5)),
      UnionVariantTypesExternalFloat64(value: 1.5),
      UnionVariantTypesExternalEnumerator(
        value: UnionVariantTypesExternalEnumeratorValue.b,
      ),
      UnionVariantTypesExternalRecord(value: {"a": "b"}),
      UnionVariantTypesExternalAny(value: {"a": 1}),
      UnionVariantTypesExternalAny(value: null),
      UnionVariantTypesExternalNullableString(value: null),
      UnionVariantTypesExternalNullableString(value: "hello world"),
      UnionVariantTypesExternalNullableArray(value: null),
      UnionVariantTypesExternalNullableArray(value: ["hello world"]),
      UnionVariantTypesExternalExternalUnion(
        value: UnionVariantTypesExternalExternalUnionValueText(value: "hello"),
      ),
      UnionVariantTypesExternalInternalUnion(
        value: UnionVariantTypesExternalInternalUnionValueCircle(radius: 1.5),
      ),
      UnionVariantTypesExternalAdjacentUnion(
        value: UnionVariantTypesExternalAdjacentUnionValueText(data: "hello"),
      ),
      UnionVariantTypesExternalClass(value: "hello world"),
      UnionVariantTypesExternalDefault(value: "hello world"),
    ];
    final adjacent = <UnionVariantTypesAdjacent>[
      UnionVariantTypesAdjacentString(data: "hello world"),
      UnionVariantTypesAdjacentInt64(data: BigInt.from(-5)),
      UnionVariantTypesAdjacentUint64(data: BigInt.from(5)),
      UnionVariantTypesAdjacentFloat64(data: 1.5),
      UnionVariantTypesAdjacentEnumerator(
        data: UnionVariantTypesAdjacentEnumeratorData.b,
      ),
      UnionVariantTypesAdjacentRecord(data: {"a": "b"}),
      UnionVariantTypesAdjacentAny(data: {"a": 1}),
      UnionVariantTypesAdjacentAny(data: null),
      UnionVariantTypesAdjacentNullableString(data: null),
      UnionVariantTypesAdjacentNullableString(data: "hello world"),
      UnionVariantTypesAdjacentNullableArray(data: null),
      UnionVariantTypesAdjacentNullableArray(data: ["hello world"]),
      UnionVariantTypesAdjacentExternalUnion(
        data: UnionVariantTypesAdjacentExternalUnionDataText(value: "hello"),
      ),
      UnionVariantTypesAdjacentInternalUnion(
        data: UnionVariantTypesAdjacentInternalUnionDataCircle(radius: 1.5),
      ),
      UnionVariantTypesAdjacentAdjacentUnion(
        data: UnionVariantTypesAdjacentAdjacentUnionDataText(data: "hello"),
      ),
      UnionVariantTypesAdjacentClass(data: "hello world"),
      UnionVariantTypesAdjacentDefault(data: "hello world"),
    ];
    final internal = <UnionVariantTypesInternal>[
      UnionVariantTypesInternalClass(k_for: "a", k_default: "b"),
      UnionVariantTypesInternalDefault(
        k_class: "a",
        internalUnion: UnionVariantTypesInternalDefaultInternalUnionCircle(
          radius: 1.5,
        ),
        adjacentUnion: UnionVariantTypesInternalDefaultAdjacentUnionText(
          data: "hello",
        ),
        externalUnion: UnionVariantTypesInternalDefaultExternalUnionText(
          value: "hello",
        ),
      ),
    ];
    final defaults = UnionVariantTypes(
      external: external[0],
      adjacent: adjacent[0],
      internal: internal[0],
    );
    Future<void> roundTrip(UnionVariantTypes payload) async {
      final result = await client.tests.sendUnionVariantTypes(payload);
      expect(result, equals(payload));
    }

    for (final value in external) {
      test("externally tagged ${value.toJsonString()}", () async {
        await roundTrip(defaults.copyWith(external: value));
      });
    }
    for (final value in adjacent) {
      test("adjacently tagged ${value.toJsonString()}", () async {
        await roundTrip(defaults.copyWith(adjacent: value));
      });
    }
    for (final value in internal) {
      test("internally tagged ${value.toJsonString()}", () async {
        await roundTrip(defaults.copyWith(internal: value));
      });
    }
  });

  group("prefixed client can send/receive unions", () {
    final prefixedClient = prefixed.TestClientPrefixed(
      baseUrl: baseUrl,
      headers: () => headers,
      transport: transport,
    );
    tearDownAll(prefixedClient.close);
    test("externally tagged", () async {
      final payload = prefixed.FooRecursiveUnionExternalChild(
        value: prefixed.FooRecursiveUnionExternalText(value: "hello world"),
      );
      final result = await prefixedClient.sendRecursiveUnionExternal(payload);
      expect(result, equals(payload));
    });
    test("internally tagged", () async {
      final payload = prefixed.FooRecursiveUnionInternalChild(
        data: prefixed.FooRecursiveUnionInternalText(data: "hello world"),
      );
      final result = await prefixedClient.sendRecursiveUnionInternal(payload);
      expect(result, equals(payload));
    });
    test("adjacently tagged", () async {
      final payload = prefixed.FooRecursiveUnionAdjacentChild(
        data: prefixed.FooRecursiveUnionAdjacentText(data: "hello world"),
      );
      final result = await prefixedClient.sendRecursiveUnionAdjacent(payload);
      expect(result, equals(payload));
    });
    test("internally tagged with an empty variant", () async {
      final payload = prefixed.FooUnionInternalGetRequestWithFields(
        string: "hello world",
        nullableString: null,
        float64: 1.5,
        int64: BigInt.from(5),
        boolean: true,
        timestamp: DateTime.parse("2001-01-01T16:00:00.000Z"),
        nullableEnum:
            prefixed.FooUnionInternalGetRequestWithFieldsNullableEnum.a,
      );
      final result = await prefixedClient.sendUnionInternalGetRequest(payload);
      expect(result, equals(payload));
    });
  });
}
