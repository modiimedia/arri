# Integration Tests

Every Arri server language has a test server in [servers](./servers), and every client language has a test client in [clients](./clients). Each test client is generated from a test server's app definition and runs its tests against that server, so every client is tested against every server.

This document is the contract between them:

- [Test Server](#test-server) lists the configuration and procedures every test server must have, and how each procedure behaves.
- [Client Scenarios](#client-scenarios) lists what every test client checks.
- [Client Unit Test Scenarios](#client-unit-test-scenarios) lists what a shared server can't produce, which each client checks against fakes instead.

The TypeScript server ([servers/ts](./servers/ts)) and client ([clients/ts/testClient.test.ts](./clients/ts/testClient.test.ts)) are the reference implementations. Exact payloads live there. When adding a scenario, add it to both and update this document.

## Table of Contents

- [Running the Tests](#running-the-tests)
- [Test Server](#test-server)
    - [Configuration](#configuration)
    - [Procedures](#procedures)
    - [Tracked Calls](#tracked-calls)
    - [Simulating Dropped Connections](#simulating-dropped-connections)
- [Client Scenarios](#client-scenarios)
    - [Client Concepts](#client-concepts)
    - [Data Types](#data-types)
    - [Errors](#errors)
    - [Headers](#headers)
    - [Output Streams](#output-streams)
    - [Output Stream Resilience](#output-stream-resilience)
    - [Input Streams](#input-streams)
    - [Duplex Streams](#duplex-streams)
    - [Cancellation Reaches the Server](#cancellation-reaches-the-server)
    - [Timeouts](#timeouts)
    - [Errors Partway Through a Stream](#errors-partway-through-a-stream)
    - [Concurrency](#concurrency)
    - [Transport-Specific Scenarios](#transport-specific-scenarios)
    - [Browser Origins](#browser-origins)
    - [App Definition](#app-definition)
- [Client Unit Test Scenarios](#client-unit-test-scenarios)
- [Writing New Scenarios](#writing-new-scenarios)

## Running the Tests

The test server listens on `127.0.0.1:2020`.

| Command                               | Runs                                                     |
| ------------------------------------- | -------------------------------------------------------- |
| `pnpm integration-tests-ts:ts-client` | builds and starts the TS server, then runs the TS client |
| `pnpm integration-tests-ts`           | builds and starts the TS server, then runs every client  |
| `pnpm integration-tests-go`           | builds and starts the Go server, then runs every client  |

Nothing else may be listening on port 2020, including a running `arri dev`, or the clients will test that server instead. The Go command waits for `GET /status` to respond before starting the clients.

## Test Server

### Configuration

| Setting                                  | Value                                  | Why                                                                                                                                                                                                                              |
| ---------------------------------------- | -------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| App version (`info.version`)             | `10`                                   | Clients send it as `client-version`, and the [headers](#headers) tests check it.                                                                                                                                                 |
| HTTP prefix                              | `/rpcs`                                | Checks that clients take paths from the app definition instead of building them.                                                                                                                                                 |
| WebSocket path                           | `/rpcs/arri/ws`                        | Same as above, for the WebSocket endpoint.                                                                                                                                                                                       |
| Heartbeat interval (both transports)     | `500` ms                               | Clients treat 2 silent intervals (1000ms) as a dead connection. Keeps the idle-stream test fast.                                                                                                                                 |
| Allowed browser origin (both transports) | `https://allowed.arri.test`            | The only origin the CORS and WebSocket [origin](#browser-origins) tests allow.                                                                                                                                                   |
| CORS exposed headers                     | `x-request-id`                         | Checks that configured headers are exposed along with Arri's own.                                                                                                                                                                |
| Rejected WebSocket connections           | `?reject-connection={code}`            | A socket whose URL has this query parameter, with `UNAUTHENTICATED` or `PERMISSION_DENIED`, is [rejected](#rejected-websocket-connections) after the handshake with that code and the message `connection rejected with {code}`. |
| HTTP connection identity                 | `x-test-header`                        | Logical connections are [bound](/specifications/arri_rpc_http.md#connection-identity) to the value of this header, so the split call tests check that clients send their headers on every request.                               |
| HTTP logical connection idle timeout     | `1000` ms                              | Lets a test wait for a logical connection to expire.                                                                                                                                                                             |
| Extra definition                         | `ManuallyAddedModel { hello: string }` | A type registered without any procedure using it. Must appear in the app definition.                                                                                                                                             |

Every call goes through middleware that requires a non-empty `x-test-header` header and otherwise fails with `UNAUTHENTICATED` (`Missing test auth header 'x-test-header'`). It runs before the handler, so a stream that fails it never starts.

Procedures are named `<service>.<procedure>`, and their HTTP paths are derived from those names under the prefix (`tests.sendObject` → `/rpcs/tests/send-object`).

### Procedures

The TS server generates two clients from these: `TestClient` with every procedure, and `TestClientPrefixed`, which prefixes every type with `Foo` and is rooted at the `tests` service.

#### Echo Procedures

Unary procedures that respond with their input unchanged. They exist to round-trip every shape of data.

| Procedure                                | Input and Output               | What it covers                                                                                                                                                                                      |
| ---------------------------------------- | ------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests.sendObject`                       | `ObjectWithEveryType`          | every primitive (`any`, `boolean`, `string`, `timestamp`, every float and integer width including `int64`/`uint64`), enum, array, object, record, the three union styles, nested objects and arrays |
| `tests.sendPartialObject`                | `ObjectWithEveryOptionalType`  | the same fields, all optional                                                                                                                                                                       |
| `tests.sendObjectWithNullableFields`     | `ObjectWithEveryNullableType`  | the same fields, all nullable, including nullable items in arrays and records                                                                                                                       |
| `tests.sendObjectWithSnakeCaseKeys`      | `ObjectWithSnakeCaseKeys`      | `snake_case` keys, tag keys and variant names, which the client renames to its own convention                                                                                                       |
| `tests.sendObjectWithPascalCaseKeys`     | `ObjectWithPascalCaseKeys`     | the same with `PascalCase`                                                                                                                                                                          |
| `tests.sendObjectWithKebabCaseKeys`      | `ObjectWithKebabCaseKeys`      | the same with `kebab-case`                                                                                                                                                                          |
| `tests.sendRecursiveObject`              | `RecursiveObject`              | a self-referencing object (`left`/`right` nullable children)                                                                                                                                        |
| `tests.sendRecursiveUnionExternal`       | `RecursiveUnionExternal`       | a self-referencing externally tagged union                                                                                                                                                          |
| `tests.sendRecursiveUnionInternal`       | `RecursiveUnionInternal`       | a self-referencing internally tagged union (`tagKey: kind`)                                                                                                                                         |
| `tests.sendRecursiveUnionAdjacent`       | `RecursiveUnionAdjacent`       | a self-referencing adjacently tagged union (`tagKey: kind`, `valueKey: data`)                                                                                                                       |
| `tests.sendUnionInternalGetRequest`      | `UnionInternalGetRequest`      | an internally tagged union with an empty variant, and values that need URL encoding                                                                                                                 |
| `tests.sendUnionVariantShapes`           | `UnionVariantShapes`           | variants that are empty, all optional, mixed, and nested, in each union style                                                                                                                       |
| `tests.sendUnionVariantTypes`            | `UnionVariantTypes`            | external and adjacent variants of every value type (including nested unions and names like `class` and `default` that are keywords in many languages)                                               |
| `tests.sendDiscriminatorWithEmptyObject` | `DiscriminatorWithEmptyObject` | a discriminator with an empty variant                                                                                                                                                               |
| `tests.nested.emptyParamsRequest`        | none → `DefaultPayload`        | no input. Responds with `{ "message": "ok" }`. Registered by hand rather than discovered from a file.                                                                                               |
| `tests.nested.emptyResponseRequest`      | `DefaultPayload` → none        | no output                                                                                                                                                                                           |
| `tests.deprecatedRpc`                    | `DeprecatedRpcParams` → none   | Never called. Generated code should mark the procedure, its input type and the input's `deprecatedField` as deprecated, if the language supports it.                                                |

#### Errors and Call Inspection

| Procedure                  | Kind  | Behavior                                                                                                                                                                                                      |
| -------------------------- | ----- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests.sendError`          | unary | Input `{ code, message, data? }`. Fails with that code, message and data. If `code` is not an Arri error code, fails with `INVALID_INPUT` and the message `<code> is not a valid error code`.                 |
| `tests.callInfo`           | unary | No input. Responds with what the server knows about the call: `transport` (`http` or `ws`), `connectionId`, `clientVersion` (or `null`), and `headers`, a record of every custom header with lowercase names. |
| `tests.getCallStatus`      | unary | Input `{ trackingId }`. Responds with `{ status }`: `unknown`, `running`, `aborted` or `completed`. See [Tracked Calls](#tracked-calls).                                                                      |
| `tests.waitUntilCancelled` | unary | [Tracked](#tracked-calls). Never responds: waits until the call is cancelled. Used by the [timeout](#timeouts) scenarios.                                                                                     |

#### Output Streams

| Procedure                             | Behavior                                                                                                                                                                                                                      |
| ------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests.streamTenEventsThenEnd`        | Sends 10 `ChatMessage`s, then ends.                                                                                                                                                                                           |
| `tests.streamMessages`                | Input `{ channelId }`. Sends random `ChatMessage`s (a discriminator of `TEXT`, `IMAGE` and `URL`) for that channel without end, about 1ms apart.                                                                              |
| `tests.streamLargeObjects`            | Sends items of 10,000 numbers and 10,000 objects (over 1 MB each) without end. Messages this large arrive in pieces, so it checks that clients reassemble them.                                                               |
| `users.watchUser`                     | Input `{ userId }`. Sends the same user 10 times, 10ms apart, then ends. Its input and output types are declared inline (anonymous) rather than named.                                                                        |
| `tests.streamAutoReconnect`           | Input `{ messageCount }`. Sends `{ count, message }` for counts 1 to `messageCount`, then fails with `UNAVAILABLE`. Each call starts the count over.                                                                          |
| `tests.streamRetryWithNewCredentials` | Each `x-test-header` value works once. Sends 10 `{ message }` items, then fails with `UNAVAILABLE`. A call that reuses a value fails with `PERMISSION_DENIED` (`Token has expired`) before sending anything.                  |
| `tests.streamResumable`               | Input `{ total, perConnection }`. Sends `{ index }` for 0 to `total - 1`, each with its index as its `msg-id`, failing with `UNAVAILABLE` after every `perConnection` items. A call with `last-msg-id` `n` starts at `n + 1`. |
| `tests.streamWithPause`               | Input `{ pauseMs }`. Sends `{ index: 0 }`, waits `pauseMs` (stopping early if the call is cancelled), sends `{ index: 1 }`, then ends.                                                                                        |
| `tests.streamThenFail`                | Input `{ itemCount }`. Sends `{ index }` for 0 to `itemCount - 1`, then fails with `FAILED_PRECONDITION`, the message `failed partway through the stream`, and the data `{ "sent": itemCount }`.                              |
| `tests.streamUntilCancelled`          | [Tracked](#tracked-calls). Sends `{ index }` every 10ms until the call is cancelled.                                                                                                                                          |

#### Input Streams

| Procedure                    | Behavior                                                                                                                                                                                                                  |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests.uploadChatMessages`   | Collects `ChatMessage`s until the input ends, then responds with `{ count, messages }`.                                                                                                                                   |
| `tests.uploadThenFail`       | Input items are `FailingStreamItem { index, fail }`. Counts items until one has `fail: true`, then fails with `FAILED_PRECONDITION` and the data `{ "index": <that item's index> }`. Otherwise responds with `{ count }`. |
| `tests.uploadUntilCancelled` | [Tracked](#tracked-calls). Counts items until the input ends, then responds with `{ count }`.                                                                                                                             |

#### Duplex Streams

| Procedure                  | Behavior                                                                                                                                                            |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests.echoObjectStream`   | Sends back every `ObjectWithEveryType` it receives, as it receives it, and ends when the input ends.                                                                |
| `tests.echoThenFail`       | Sends back every `FailingStreamItem` it receives until one has `fail: true`, then fails with `FAILED_PRECONDITION` and the data `{ "index": <that item's index> }`. |
| `tests.echoUntilCancelled` | [Tracked](#tracked-calls). Sends back every `{ index }` it receives and ends when the input ends.                                                                   |

### Tracked Calls

Clients can't see whether cancelling a call actually stopped its handler on the server, so tracked procedures record it, and `tests.getCallStatus` reports it.

- A tracked call must have an `x-tracking-id` header (clients use a random UUID). Without one, it fails with `BAD_REQUEST`.
- When the handler starts, the server records the id as `running`.
- When the handler exits, for any reason, the server records `aborted` if the call was cancelled (by the client, or because its connection closed) and `completed` otherwise.
- An id the server has never seen is `unknown`.

Statuses are kept in memory for the life of the server. Handlers exit shortly after a cancel, not instantly, so clients poll `tests.getCallStatus` (every 20ms, giving up after 2s) until it reports the status they expect.

### Simulating Dropped Connections

Handlers can't reach the underlying connection, so the resilience procedures can't cut it. Instead they fail with `UNAVAILABLE` partway through the stream, which is what a server sends when it shuts down, and which clients reconnect after just like a dropped connection. Connections that go silent without closing are covered by [client unit tests](#client-unit-test-scenarios).

## Client Scenarios

Unless a scenario says otherwise:

- Run it over every transport the client supports (currently HTTP and WebSocket), with a client whose only transport setting is that one.
- The client's base URL is the server's origin (`http://127.0.0.1:2020`), with no prefix. Paths come from the app definition.
- The client sends `x-test-header: test`.
- "Round trip" means calling a procedure and checking that the result equals the input exactly.

### Client Concepts

The scenarios use these client features. A client that lacks one (for example, one with no push style for streams) skips the scenarios that need it, and should say so in its test file.

| Concept            | Meaning                                                                                                                                                          |
| ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| pull               | reading a stream by iterating it (`for await`, `Flow.collect`, `Stream.listen`, an iterator)                                                                     |
| push               | reading a stream through hooks: `onOpen` when it starts (and on each reconnect), `onMessage` per item, `onError` for the final error, `onClose` once at the end  |
| breaking           | stopping a pull loop early, which cancels the call                                                                                                               |
| `cancel()`         | cancelling a stream directly. Output and duplex streams end quietly. An input stream's result fails with `CANCELLED`.                                            |
| abort signal       | a cancellation token passed to the call (`AbortSignal`, a coroutine `Job`, a `CancellationToken`). A unary call fails with `CANCELLED`, and streams end quietly. |
| closing the client | releasing its connections, which cancels every call still in flight                                                                                              |
| client headers     | headers set on the client, either a static map or a function (possibly async) that is called again for every call, including reconnects                          |
| call headers       | headers passed to one call. Merged over client headers.                                                                                                          |

### Data Types

| Scenario                               | Steps and expectations                                                                                                                                                                                                      |
| -------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| no input                               | `tests.nested.emptyParamsRequest()` returns `{ message: "ok" }`.                                                                                                                                                            |
| no output                              | `tests.nested.emptyResponseRequest({ message: "ok" })` completes with no result.                                                                                                                                            |
| every field type                       | Round trip `tests.sendObject` with every field set. `int64` and `uint64` must survive values beyond 2^53. Record keys include quotes and tabs (`"C"\t`).                                                                    |
| transformed keys                       | Round trip each of the snake, Pascal and kebab case procedures, with a mix of set, `null` and missing optional fields and each union style.                                                                                 |
| partial objects                        | Round trip `tests.sendPartialObject` with every field set, then with only `string`, `int16` and `int64` set (`int16: 0` and `string: ""` must survive as set, not dropped).                                                 |
| nullable fields                        | Round trip `tests.sendObjectWithNullableFields` with every field set, then with every field `null`, including `null` inside nested objects and arrays.                                                                      |
| recursive objects                      | Round trip a `RecursiveObject` four levels deep.                                                                                                                                                                            |
| recursive unions                       | Round trip each recursive union style with a tree that contains every variant, nested at least three levels.                                                                                                                |
| internally tagged unions               | Round trip `tests.sendUnionInternalGetRequest` with: the empty variant, nullable fields set to `null`, every field set, strings that need URL encoding (`a b&c=d/é?#+`), and a non-nullable string set to `"null"`.         |
| union variant shapes                   | Round trip `tests.sendUnionVariantShapes` once per variant shape listed in the reference client, for each union style. Optional fields the client leaves unset may come back as unset or as the language's "missing" value. |
| union variant types                    | Round trip `tests.sendUnionVariantTypes` once per external and adjacent variant (every value type, including `null` for `any`, nullable strings and nullable arrays) and once per internal variant.                         |
| discriminators with empty objects      | Round trip both variants of `tests.sendDiscriminatorWithEmptyObject`.                                                                                                                                                       |
| prefixed client                        | With `TestClientPrefixed`, round trip one value of each recursive union style and one `UnionInternalGetRequest`. Checks that type prefixes don't change the wire format.                                                    |
| enum values (if the language has them) | The generated list of `ObjectWithEveryTypeEnumerator` values has the enum's type.                                                                                                                                           |

### Errors

| Scenario                           | Steps and expectations                                                                                                                                                              |
| ---------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| server errors keep their details   | `tests.sendError({ code: "NOT_FOUND", message: "Book not found", data: { bookId: "1" } })` fails with that code, message and data. Over HTTP, the error also has HTTP status `404`. |
| invalid codes are rejected         | `tests.sendError({ code: "MY_CUSTOM_ERROR", ... })` fails with `INVALID_INPUT` and the message `MY_CUSTOM_ERROR is not a valid error code`.                                         |
| middleware errors reach the client | A client with no headers calls `tests.sendObject`. It fails with `UNAUTHENTICATED`, and the client-level `onError` hook fires exactly once with that error.                         |
| aborting a call                    | Start `tests.sendObject` with an abort signal and abort it immediately. The call fails with `CANCELLED`.                                                                            |

### Headers

| Scenario                             | Steps and expectations                                                                                                                                                                                                                                                                               |
| ------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| headers reach the server             | `tests.callInfo` with call headers `x-custom-header: hello` and `X-Mixed-Case: World`. The response has `transport` equal to the transport in use, `clientVersion` `"10"`, `x-test-header` `"test"`, `x-custom-header` `"hello"`, and `x-mixed-case` `"World"` (names lowercased, values unchanged). |
| call headers override client headers | `tests.callInfo` with the call header `x-test-header: override` reports `"override"`.                                                                                                                                                                                                                |
| async header functions               | A client whose headers come from an async function that waits 50ms before returning `x-test-header: test` can call `tests.nested.emptyParamsRequest`.                                                                                                                                                |
| call headers alone                   | A client with no headers can call `tests.nested.emptyParamsRequest` when the call passes `x-test-header: test` itself.                                                                                                                                                                               |

### Output Streams

| Scenario                              | Steps and expectations                                                                                                                                      |
| ------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| pull until the end                    | Pull `tests.streamTenEventsThenEnd`. Exactly 10 items arrive, then the loop ends. Timestamps decode as the language's date type.                            |
| push hooks fire in order              | Push `tests.streamTenEventsThenEnd`. The hooks fire as `onOpen`, `onMessage` ×10, `onClose`, and `onError` never fires.                                     |
| breaking out of an endless stream     | Pull `tests.streamMessages({ channelId: "1" })` and break after 12 items. Each item has `channelId` `"1"` and the field its `messageType` variant requires. |
| `cancel()` ends a push stream quietly | Push `tests.streamMessages` and call `cancel()` from `onMessage` on the 5th item. Exactly 5 items arrive, `onClose` fires, and `onError` doesn't.           |
| large messages                        | Pull `tests.streamLargeObjects` and break after 3 items, each with 10,000 objects.                                                                          |
| errors fail the stream                | A client with no headers pulls `tests.streamTenEventsThenEnd`. The loop fails with `UNAUTHENTICATED`.                                                       |
| anonymous types                       | Pull `users.watchUser({ userId: "12345" })`. Exactly 10 items arrive, each with `id` `"12345"` and a decoded `createdAt`.                                   |

### Output Stream Resilience

These rely on the server's [simulated drops](#simulating-dropped-connections) and its 500ms heartbeats. Reconnects happen automatically, with backoff, unless the client turns them off.

| Scenario                            | Steps and expectations                                                                                                                                                                                                                         |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| reconnects after `UNAVAILABLE`      | Push `tests.streamAutoReconnect({ messageCount: 10 })` and `cancel()` after 30 items. `onOpen` fired 3 times, the first 11 counts are `1, 2, …, 10, 1`, and `onError` never fires.                                                             |
| reconnects resolve headers again    | A client whose header function returns a new random `x-test-header` on every call pushes `tests.streamRetryWithNewCredentials` and cancels after 40 items. `onOpen` fired 4 times and exactly 40 items arrived.                                |
| a failed reconnect ends the stream  | A client with a static, unique `x-test-header` pulls `tests.streamRetryWithNewCredentials`. Exactly 10 items arrive, then the reconnect fails with `PERMISSION_DENIED` (not reconnectable), which ends the stream.                             |
| resuming after the last item        | Pull `tests.streamResumable({ total: 20, perConnection: 5 })`. Items 0 to 19 arrive exactly once, in order, `onOpen` fired 4 times, and the call's last message id is `"19"`.                                                                  |
| resuming from a known id            | Pull `tests.streamResumable({ total: 5, perConnection: 5 })` with the call option `lastMsgId: "2"`. Exactly items 3 and 4 arrive.                                                                                                              |
| turning reconnects off              | Pull `tests.streamAutoReconnect({ messageCount: 5 })` with `autoReconnect: false`. Counts 1 to 5 arrive, then the stream fails with `UNAVAILABLE`.                                                                                             |
| heartbeats keep an idle stream open | Pull `tests.streamWithPause({ pauseMs: 1600 })`. The pause is longer than the 1000ms a client waits before treating a silent connection as dead, so only heartbeats keep it open. Items 0 and 1 arrive and `onOpen` fired once (no reconnect). |

### Input Streams

| Scenario              | Steps and expectations                                                                                                                |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| send items, then end  | Send 3 `ChatMessage`s to `tests.uploadChatMessages`, waiting for each send, then end. The result has `count` 3 and the same messages. |
| an empty input stream | End `tests.uploadChatMessages` without sending anything. The result is `{ count: 0, messages: [] }`.                                  |
| `cancel()`            | Send 1 message to `tests.uploadChatMessages`, then `cancel()`. The result fails with `CANCELLED`.                                     |

### Duplex Streams

| Scenario                         | Steps and expectations                                                                                                                                           |
| -------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| echoes every item in order       | Pull `tests.echoObjectStream` while sending 5 objects with distinct `string` and `int64` values, then end. The 5 objects come back, in order, and the loop ends. |
| push mode                        | Push `tests.echoObjectStream`, send 2 objects, then end. `onMessage` sees both in order and `onClose` fires.                                                     |
| breaking ends the stream quietly | Send 1 object to `tests.echoObjectStream`, pull until it comes back, then break. Nothing fails.                                                                  |

### Cancellation Reaches the Server

Each scenario uses [tracked procedures](#tracked-calls) and passes a new `x-tracking-id`, then polls `tests.getCallStatus`.

| Scenario                          | Steps and expectations                                                                                                                                                                                                                                                      |
| --------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a finished handler is `completed` | Send 2 items to `tests.uploadUntilCancelled` and end. The result is `{ count: 2 }`, and the status becomes `completed`. Checks that the tracking itself works.                                                                                                              |
| breaking out of an output stream  | Pull `tests.streamUntilCancelled` and break after 3 items. The status becomes `aborted`.                                                                                                                                                                                    |
| `cancel()` on an input stream     | Send 1 item to `tests.uploadUntilCancelled`, wait for `running`, then `cancel()`. The result fails with `CANCELLED`, and the status becomes `aborted`.                                                                                                                      |
| aborting a duplex stream's signal | Start `tests.echoUntilCancelled` with an abort signal, send `{ index: 7 }` and pull it back, then abort. The pull loop ends quietly and the status becomes `aborted`.                                                                                                       |
| closing the client                | A separate client starts one of each tracked procedure (pulling the output stream, and sending one item to each of the others), waits until all three are `running`, then closes. The output stream's loop ends (quietly or with an error), and all three become `aborted`. |

### Timeouts

Clients take a timeout for the whole client and for each unary or input stream call, with the call's overriding the client's. A call that times out fails with `TIMEOUT` and is cancelled, so its handler stops on the server.

| Scenario                                | Steps and expectations                                                                                                                                                                                                                                                                             |
| --------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a unary call times out                  | Call `tests.waitUntilCancelled` with a 100ms timeout. It fails with `TIMEOUT`, and its [status](#tracked-calls) becomes `aborted`.                                                                                                                                                                 |
| a call's timeout overrides the client's | A client with a 100ms timeout: `tests.waitUntilCancelled` fails with `TIMEOUT`, and `tests.nested.emptyParamsRequest` still succeeds. With the call option turning the timeout off (`timeoutMs: null`), `tests.waitUntilCancelled` is still `running` after 250ms, and fails with `CANCELLED` once its abort signal is aborted. |
| an input stream times out               | Send 1 item to `tests.uploadUntilCancelled` with a 200ms timeout and never end it. The result fails with `TIMEOUT`, and the status becomes `aborted`.                                                                                                                                              |

### Errors Partway Through a Stream

| Scenario                           | Steps and expectations                                                                                                                                                                                                                                                                         |
| ---------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| output stream                      | Pull `tests.streamThenFail({ itemCount: 3 })`. Items 0 to 2 arrive once (the error isn't reconnectable), then the loop fails with `FAILED_PRECONDITION`, the message `failed partway through the stream`, and the data `{ sent: 3 }`.                                                          |
| input stream, while still sending  | Send 4 items to `tests.uploadThenFail` without waiting between them, the second marked `fail`. The result fails with `FAILED_PRECONDITION` and data `{ index: 1 }`. Every send settles (succeeds or fails) rather than hanging. A send after the result fails is rejected with the same error. |
| input stream, sending after end    | Send 1 item to `tests.uploadThenFail` and end. The result is `{ count: 1 }`. Sending another item fails with `STREAM_CLOSED`.                                                                                                                                                                  |
| duplex stream, while still sending | Send 4 items to `tests.echoThenFail` without waiting, the third marked `fail`, while pulling. Items 0 and 1 come back, then the loop fails with `FAILED_PRECONDITION` and data `{ index: 2 }`. Every send settles.                                                                             |

### Concurrency

| Scenario                               | Steps and expectations                                                                                                                                                                                                                                                                                        |
| -------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| many calls of every kind at once       | On one client, start all of these at the same time: 20 `tests.sendObject` calls with distinct strings, 5 pulls of `tests.streamTenEventsThenEnd`, 5 `tests.uploadChatMessages` calls sending 1 to 5 items, and 5 `tests.echoObjectStream` calls sending 3 items each. Every call gets its own correct result. |
| calls share the transport's connection | Make 3 `tests.callInfo` calls at once. Over WebSocket all 3 report the same `connectionId`. Over HTTP each reports a different one, because each plain HTTP call is its own connection.                                                                                                                       |

### Transport-Specific Scenarios

These run once, not per transport.

| Scenario                                           | Steps and expectations                                                                                                                                                                                                                                                                                                                                                                               |
| -------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a transport can be chosen per call                 | A client with HTTP as its default makes one `tests.sendObject` call over its default and another with the call option `transport: "ws"`, at the same time. Both round trip.                                                                                                                                                                                                                          |
| [HTTP] an expired logical connection               | Send 1 message to `tests.uploadChatMessages` (a split call, which opens a logical connection) and end. Wait 1500ms, past the server's 1000ms idle timeout, then do it again. Both results have `count` 1.                                                                                                                                                                                            |
| [HTTP] a logical connection is bound to its opener | Without the generated client, `POST /rpcs/arri/connect` with `x-test-header: test`. Then `POST /rpcs/tests/send-object` with that `arri-connection-id`, a `req-id`, `x-test-header: someone-else` and the body `{}`: the response is `404` with `code` `NOT_FOUND` and `type` `UNKNOWN_CONNECTION`. The same request with `x-test-header: test` gets past the check (`400`, as the body is invalid). |
| [HTTP] invalid request body                        | Without the generated client, `POST /rpcs/tests/send-object` with `x-test-header`, `content-type: application/json` and no body. The response is `400` with a JSON body whose `code` is `INVALID_INPUT` and whose `message` is a string.                                                                                                                                                             |

### Browser Origins

These run once, with raw HTTP requests, since no client lets you set `Origin`. Requests that aren't preflights send `x-test-header` unless stated.

| Scenario                                     | Steps and expectations                                                                                                                                                                                                                                                                      |
| -------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [HTTP] preflight from an allowed origin      | `OPTIONS /rpcs/tests/send-object` with `Origin: https://allowed.arri.test`, `Access-Control-Request-Method: POST` and `Access-Control-Request-Headers: content-type, x-test-header`. The response is `204`, allows that origin and `POST`, and its allowed headers include `x-test-header`. |
| [HTTP] calls from other origins are rejected | The same preflight from `https://other.arri.test` gets no `Access-Control-Allow-Origin`. A `POST` from that origin with a `text/plain` body (which browsers send without a preflight) fails with `403` and `PERMISSION_DENIED`, and has no `Access-Control-Allow-Origin` either.            |
| [HTTP] the server's own origin               | `POST /rpcs/tests/nested/empty-params-request` with `Origin: http://127.0.0.1:2020` succeeds.                                                                                                                                                                                               |
| [HTTP] errors carry CORS headers             | `POST /rpcs/tests/send-object` from the allowed origin, without `x-test-header`. The response is `401`, allows the origin, and exposes `heartbeat-interval` and `x-request-id`.                                                                                                             |
| [WebSocket] only allowed origins can connect | Raw upgrade requests to `/rpcs/arri/ws`: from the allowed origin, from the server's own origin, and without an `Origin` the upgrade succeeds (`101`). From another origin it's rejected with `403`.                                                                                         |

### Rejected WebSocket Connections

WebSocket clients only. The server [rejects a connection](/specifications/arri_rpc_ws.md#rejecting-connections) by sending a connection-level `ERROR` and closing the socket with `1008`.

| Scenario                                         | Steps and expectations                                                                                                                                                                                                                                             |
| ------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| calls fail with the server's error               | A client whose WebSocket URL ends with `?reject-connection=UNAUTHENTICATED`. `tests.nested.emptyParamsRequest` fails with `UNAUTHENTICATED` and the message `connection rejected with UNAUTHENTICATED`, not `CONNECTION_ERROR`. The same with `PERMISSION_DENIED`. |
| output streams don't reconnect after a rejection | With `?reject-connection=UNAUTHENTICATED`, `tests.streamMessages` fails with `UNAUTHENTICATED` and never opens.                                                                                                                                                    |

### App Definition

| Scenario                               | Steps and expectations                                                                                                                                                                                                                                                                                                                                                                                                                              |
| -------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `arri.describe` returns the definition | Without the generated client, `POST /rpcs/arri/describe` with `x-test-header`. The response is `200`, with `schemaVersion` `"0.1.0"`, `info.version` `"10"`, `transports` equal to `{ "http": { "prefix": "/rpcs" }, "ws": { "path": "/rpcs/arri/ws" } }`, `tests.sendObject`'s `httpPath` `/rpcs/tests/send-object`, and `ManuallyAddedModel` in `definitions`. The transports the generated client was built with equal the ones in the response. |

## Client Unit Test Scenarios

Some failures can't come from a well-behaved server. Each client covers these in its own unit tests, against fake servers or fake HTTP functions (see [dispatchers.test.ts](/languages/ts/ts-client/src/dispatchers.test.ts) for the TS versions):

- **Silent connections:**
    - **HTTP:** an SSE response that announces a heartbeat interval and then sends nothing fails with `CONNECTION_ERROR` after two intervals, and the stream reconnects. With reconnects off, the error reaches the caller and mentions heartbeats.
    - **WebSocket:** a socket that sends `CONNECTION_START` with a heartbeat interval and then nothing is closed after two intervals. Its calls fail with `CONNECTION_ERROR`, and the next call opens a new socket.
- **Unreachable server:** calls fail with `CONNECTION_ERROR`.
- **Non-Arri error responses:** an HTTP error response without an Arri error body gets its code from the status (see the HTTP binding's status mapping).
- **Unknown error codes:** an error code the client doesn't know is kept as is, not replaced.
- **Choosing a transport:** calls use the first transport in the definition's order that the client can use and that carries their kind (`supportedKinds`). A transport the caller chose is never swapped for another, and fails with `UNIMPLEMENTED` without a request if the definition says it doesn't carry the call's kind.
- **Paths:** the HTTP dispatcher uses a procedure's `httpPath` when present, and otherwise derives the path from its name under the prefix. The WebSocket path defaults to `/arri/ws`.
- **Expired logical connections:** a split call that gets `UNKNOWN_CONNECTION` opens a new logical connection and succeeds without the caller seeing an error.
- **Idle connections:** a WebSocket, or an HTTP logical connection, with no calls in progress for `idleTimeoutMs` is closed (the HTTP one with a disconnect request), and the next call opens a new one. A call in progress keeps it open however long it runs.
- **Reconnect rules:** other errors end the stream without reconnecting, `onError` fires only for the final error, `onClose` fires once, and `onOpen` fires on each reconnect.

## Writing New Scenarios

- Add the procedure to the TS test server first, with a `description` that says how it behaves, then add it to this document's [procedures](#procedures) and to every other test server.
- Prefer state the server reports (like [tracked calls](#tracked-calls) or `tests.callInfo`) over timing. When a scenario must wait, poll with a deadline instead of sleeping for a fixed time.
- Keep procedures deterministic. A scenario that depends on random data checks only its shape.
- A procedure that needs shared state (like `tests.streamRetryWithNewCredentials`) should key it by something unique to the test, so tests can run in parallel and against a long-running server.
