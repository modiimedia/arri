_This is a work in progress_

# Arri RPC Protocol

This document defines the transport-agnostic core of the Arri RPC protocol: the messages exchanged between clients and servers and the rules that govern them. The current protocol version is `0`.

How these messages are carried over a specific transport is defined separately by each [transport binding](#transport-bindings).

## Table of Contents

- [Overview](#overview)
- [Terminology](#terminology)
- [Message Format](#message-format)
    - [Head](#head)
    - [Canonical Encoding](#canonical-encoding)
    - [Body](#body)
- [Headers](#headers)
    - [Reserved Headers](#reserved-headers)
    - [Binding Headers](#binding-headers)
    - [Custom Headers](#custom-headers)
- [Procedure Names](#procedure-names)
    - [Reserved Names](#reserved-names)
- [Message Types](#message-types)
- [Request IDs](#request-ids)
- [Content Types](#content-types)
- [Call Flows](#call-flows)
- [Connection Liveness](#connection-liveness)
- [Resuming Output Streams](#resuming-output-streams)
- [Timeouts](#timeouts)
- [Errors](#errors)
    - [Error Codes](#error-codes)
    - [Connection-Level Errors](#connection-level-errors)
- [Versioning](#versioning)
- [Transport Bindings](#transport-bindings)
    - [Choosing a Transport](#choosing-a-transport)
- [Open Questions](#open-questions)

## Overview

Arri RPC is a request/response protocol that is independent of any particular transport. Every procedure call is modeled as a sequence of messages flowing between a client and a server. This allows every kind of procedure to be supported on every transport:

| Kind          | Client sends       | Server sends        |
| ------------- | ------------------ | ------------------- |
| Unary         | a single input     | a single output     |
| Output stream | a single input     | a stream of outputs |
| Input stream  | a stream of inputs | a single output     |
| Bidirectional | a stream of inputs | a stream of outputs |

The kind of each procedure is described by the [app definition](/specifications/arri_app_definition.md).

## Terminology

| Term       | Meaning                                                                                                                                                          |
| ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Message    | A single unit of communication, described in [Message Format](#message-format).                                                                                  |
| Call       | A single invocation of a procedure. A call begins with an `INVOCATION` message and ends with exactly one terminating message (see [Call Flows](#call-flows)).    |
| Connection | A context in which calls take place. Depending on the transport this may be a socket, a single HTTP request, or a logical connection spanning multiple requests. |
| Binding    | The rules for carrying Arri messages over a specific transport (e.g. HTTP, WebSockets, TCP).                                                                     |
| Client     | The party that sends `INVOCATION` messages.                                                                                                                      |
| Server     | The party that receives `INVOCATION` messages and executes procedures.                                                                                           |

## Message Format

Every message is a sequence of bytes with the following shape:

```txt
ARRIRPC/<protocol-version> <MESSAGE_TYPE>[ <rpc-name>]
<header-key>: <header-value>
<header-key>: <header-value>

<body>
```

For example:

```txt
ARRIRPC/0 INVOCATION users.getUser
req-id: 1
content-type: application/json
authorization: Bearer abc123

{"id":"12345"}
```

```txt
ARRIRPC/0 OK
req-id: 1
content-type: application/json

{"id":"12345","name":"John Doe"}
```

This encoding is used by bindings that carry Arri messages directly (e.g. WebSockets). Bindings such as HTTP instead translate messages into the transport's native constructs.

### Head

Everything before the first empty line is the "head".

- The head is ASCII. Only tab (`0x09`), line feed (`0x0A`), and printable characters (`0x20`-`0x7E`) are allowed.
- Lines are delimited by `\n`. `\r\n` is not supported.
- The first line is always present and contains the protocol prefix and the message type, separated by a single space. `INVOCATION` messages additionally include the name of the procedure being called. Procedure names are non-empty and contain only visible ASCII characters (`0x21`-`0x7E`).
- Each subsequent line is a header in the form `<key>:<value>`. See [Headers](#headers).
- The end of the head is marked by an empty line (`\n\n`). The empty line is required even when the message has no body.

Because the head can never contain `\n\n`, receivers can locate the body by scanning for the first `\n\n` byte sequence without decoding the message.

### Canonical Encoding

Receivers must accept headers in any order and with any casing or surrounding whitespace allowed above. Senders should produce the canonical encoding, so that every implementation encodes the same message to the same bytes:

- Header keys are lowercase, followed by `: ` (a colon and a single space) and the trimmed value.
- `req-id` comes first, followed by the other [reserved headers](#reserved-headers) in the order they are listed in that table, followed by custom headers in insertion order.
- Headers without a value on the message are omitted entirely.

Shared test fixtures for valid, non-canonical, and invalid messages live in [`/tests/test-files/messages`](/tests/test-files/messages/README.md).

### Body

Everything after the empty line is the body.

- The body is arbitrary bytes. Its format is determined by the message's [content type](#content-types).
- An empty body is equivalent to no body.
- Only `INVOCATION`, `OK`, `ERROR`, and `STREAM_DATA` messages have bodies. Bodies on other message types are ignored.

## Headers

- Header keys are case-insensitive and are always encoded in lowercase.
- Header keys may only contain HTTP token characters: `A-Z a-z 0-9 ! # $ % & ' * + . ^ _ ` | ~ -`.
- A header key may only appear once per message (compared case-insensitively). Messages with duplicate headers are invalid.
- Leading and trailing whitespace is removed from header values by both senders and receivers. Whitespace means space (`0x20`) and tab (`0x09`) only.
- Header values may only contain printable ASCII characters and tabs.

When an implementation needs to combine multiple values for the same key (for example when converting from another header format), the values are joined with `", "`.

### Reserved Headers

The following headers map to fields of specific message types. They cannot be used as custom headers.

| Key                  | Used By                                           | Description                                                                                     |
| -------------------- | ------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `req-id`             | `INVOCATION`, `OK`, `ERROR`, `STREAM_*`, `CANCEL` | Identifies which call a message belongs to. See [Request IDs](#request-ids).                    |
| `content-type`       | `INVOCATION`, `OK`, `ERROR`, `STREAM_START`       | See [Content Types](#content-types).                                                            |
| `accept`             | `INVOCATION`                                      | The content type the client wants to receive. Uses the same syntax as the HTTP `Accept` header. |
| `client-version`     | `INVOCATION`                                      | The version of the API the client was generated from (`info.version` in the app definition).    |
| `msg-id`             | `STREAM_DATA`                                     | An id for a stream item. Used for resuming streams.                                             |
| `last-msg-id`        | `INVOCATION`                                      | The id of the last stream item the client received. Used to resume an output stream.            |
| `heartbeat-interval` | `CONNECTION_START`, `HEARTBEAT`                   | How often (in milliseconds) the server will send `HEARTBEAT` messages.                          |
| `reason`             | `STREAM_END`, `CANCEL`, `GOAWAY`                  | A human readable explanation.                                                                   |

Receivers ignore reserved headers that don't apply to the message type. This allows new headers to be added without breaking older receivers.

### Binding Headers

Header keys beginning with `arri-` are reserved for [transport bindings](#transport-bindings). They are used for values that a binding needs in order to function but that are not part of any Arri message (for example the HTTP binding's `arri-connection-id`).

- Bindings must name any headers they define using the `arri-` prefix.
- Binding headers cannot be used as custom headers.
- Receivers ignore binding headers that appear inside a message.

### Custom Headers

Any other header is a custom header. Custom headers are passed through to application code, similar to HTTP headers. They are supported on `INVOCATION`, `OK`, `ERROR`, and `STREAM_START` messages and are ignored on all other message types.

Some transports give special meaning to certain header names (for example `host` or `content-length` in HTTP). Each binding must reject custom headers that would collide with such names rather than silently dropping or misinterpreting them, so that a header never behaves differently depending on the transport.

## Procedure Names

Procedure names (rpc names) are non-empty and contain only visible ASCII characters (`0x21`-`0x7E`). By convention, dots separate namespaces (`users.getUser`), and bindings may use them to derive routes (e.g. HTTP paths).

### Reserved Names

Names that start with `arri.`, compared case-insensitively, are reserved for built-in procedures defined by this spec.

- Servers must not let applications register a procedure with a reserved name.
- Built-in procedures behave like any other procedure and are available on every binding. They are not listed in the app definition.
- Bindings that derive routes from names may place their own endpoints in the routes reserved names map to (e.g. HTTP's `/arri/connect`). Those endpoints are part of the binding, not procedures, and are only described in that binding's spec.

| Name            | Description                                                                                                                                                                                                              |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `arri.describe` | A unary procedure that takes no input and returns the [app definition](/specifications/arri_app_definition.md). Servers may restrict it like any procedure, or turn it off, in which case it fails with `UNIMPLEMENTED`. |

## Message Types

| Type               | Sent By | Has Body | Terminates Call | Description                                                                                                                       |
| ------------------ | ------- | -------- | --------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `INVOCATION`       | Client  | Yes      | No              | Starts a call.                                                                                                                    |
| `OK`               | Server  | Yes      | Yes             | The result of a call whose output is not a stream.                                                                                |
| `ERROR`            | Server  | Yes      | Yes             | The call failed. May be sent at any point during a call. See [Errors](#errors).                                                   |
| `STREAM_START`     | Both    | No       | No              | Starts a stream and declares the content type of its items.                                                                       |
| `STREAM_DATA`      | Both    | Yes      | No              | A single stream item.                                                                                                             |
| `STREAM_END`       | Both    | No       | Server only     | From the client: the client is done sending input. From the server: the call is complete.                                         |
| `CANCEL`           | Client  | No       | Yes             | The client is abandoning the call. Applies to any in-flight call, not only streams.                                               |
| `CONNECTION_START` | Server  | No       | -               | Sent once when a connection is established.                                                                                       |
| `HEARTBEAT`        | Server  | No       | -               | Keeps the connection alive.                                                                                                       |
| `GOAWAY`           | Server  | No       | -               | The server is going away. The client should stop starting new calls on this connection and reconnect once in-flight calls finish. |

`CONNECTION_START`, `HEARTBEAT`, and `GOAWAY` are connection-level messages. They don't belong to any call and never include a `req-id`.

A message received from the wrong party (e.g. a client receiving `INVOCATION`) is invalid.

## Request IDs

The `req-id` header identifies which call a message belongs to.

- Every message that belongs to a call (`INVOCATION`, `OK`, `STREAM_*`, and `CANCEL`) must include a request ID. Messages without one are invalid.
- `ERROR` messages include the request ID of the call that failed. An `ERROR` without a request ID is a [connection-level error](#connection-level-errors).
- Request IDs are chosen by the client and are opaque. Servers only compare them for equality and never interpret them.
- A request ID must be unique among the active calls of a single connection. Servers always scope request IDs by connection, so a request ID from one client can never refer to another client's call. A per-connection counter is sufficient, but clients may use any scheme (UUIDs, ULIDs, etc).
- Request IDs must be 1-128 visible ASCII characters (`0x21`-`0x7E`).
- Bindings where the transport already pairs responses with requests (e.g. a single HTTP request) may leave request IDs off the wire. When converting the transport's native constructs into messages, such a binding assigns the request ID itself, and it drops the request ID when converting messages back. Bindings where multiple calls share a single channel, or where a single call spans multiple requests, must carry request IDs on the wire.
- A server that receives an `INVOCATION` with a request ID that is already in use on that connection responds with an `ERROR`.

Request IDs are not intended for tracing. Use the standard W3C `traceparent` header as a custom header for that purpose.

## Content Types

- Whenever a content type is not explicitly provided it is `application/json`.
- `INVOCATION`: `content-type` is the content type of that message's body. `accept` is the content type the client wants to receive. If `accept` is omitted the server responds using the invocation's content type.
- `STREAM_START`: `content-type` is the content type of every subsequent `STREAM_DATA` message with the same `req-id` sent by the same party. `STREAM_DATA` messages do not repeat it.
- `OK` and `ERROR`: `content-type` is the content type of that message's body.
- If the server cannot produce the requested content type, or the requested content type is unknown, the server responds with an `ERROR` whose body is `application/json`.

`application/json` is the only content type that all implementations must support.

## Call Flows

Every call is terminated by exactly one of:

- an `OK` from the server
- an `ERROR` from the server
- a `STREAM_END` from the server
- a `CANCEL` from the client

After a call is terminated no further messages are sent for it. The request ID may then be reused.

### Unary

```txt
C → S   INVOCATION
S → C   OK
```

### Output Stream

```txt
C → S   INVOCATION
S → C   STREAM_START
S → C   STREAM_DATA      (zero or more)
S → C   STREAM_END
```

### Input Stream

```txt
C → S   INVOCATION       (no body)
C → S   STREAM_START
C → S   STREAM_DATA      (zero or more)
C → S   STREAM_END
S → C   OK
```

### Bidirectional

```txt
C → S   INVOCATION       (no body)
C → S   STREAM_START
S → C   STREAM_START
C → S   STREAM_DATA      (zero or more, interleaved with the server's)
S → C   STREAM_DATA      (zero or more, interleaved with the client's)
C → S   STREAM_END
S → C   STREAM_END
```

The client and server streams are independent. Either side's messages may be interleaved with the other's, and the server may end the call before the client has finished sending.

### Rules

- When a procedure's input is a stream, the `INVOCATION` has no body. The client does not wait for an acknowledgement from the server before sending its stream.
- The server may send `ERROR` at any point, which terminates the call. The client must then stop sending messages for that call, and the server discards any of the client's messages for that call that arrive afterwards.
- A `CANCEL` from the client terminates the call. The server should stop executing the procedure.
- If a connection is closed, every call on that connection is terminated.
- Servers should limit how many input stream items a call may have waiting for the procedure to read them. A call whose client sends more fails with `RATE_LIMITED`. Until there is [flow control](#open-questions), this keeps a slow procedure from having to buffer unbounded input.
- Servers should stop taking output stream items from a procedure while a client isn't reading them fast enough (e.g. a socket's send buffer is full), rather than buffer them without limit. Messages that terminate or manage calls (`ERROR`, `GOAWAY`, ...) should not wait behind it, so a client that has stopped reading can still be disconnected and its calls cancelled.

## Connection Liveness

A connection can die without either side being told, for example when a laptop sleeps or a network changes. Intermediaries such as proxies and load balancers also close connections that look idle. Heartbeats address both.

How and when heartbeats are sent is up to each [binding](#transport-bindings), because only the binding knows what its connections are and what its transport offers natively. What they mean is defined here:

- A server that sends heartbeats announces the interval, in milliseconds, with the `heartbeat-interval` header. Where it is announced is defined by the binding (e.g. on `CONNECTION_START`).
- Any message from the server shows the connection is alive, not only `HEARTBEAT`.
- A client that has received nothing for two announced intervals treats the connection as dead. Every call on it terminates with the client-side code `CONNECTION_ERROR`.
- A client that never received an interval does not time connections out.

Native liveness checks (e.g. WebSocket ping frames) are not always visible to the client application, so bindings may send `HEARTBEAT` even where their transport has its own mechanism.

## Resuming Output Streams

When an output stream is interrupted, the client may call the procedure again, and the server may continue where the stream left off.

- The server may give any `STREAM_DATA` a `msg-id`. Ids are defined by the application.
- When the client calls the procedure again, it sends the `msg-id` of the last item it received as the `INVOCATION`'s `last-msg-id`. The server should continue the stream after that item. A server that can't resume starts the stream over.
- Clients should reconnect output streams that fail with `CONNECTION_ERROR` or `UNAVAILABLE`, waiting longer after each consecutive failure and adding jitter so that clients that lost the same server don't all return at once. Other errors end the stream.
- Each reconnect is a new call. Clients resolve its headers again, so that it can carry fresh credentials.
- Input and bidirectional streams are not reconnected, because the input already sent can't be replayed. They fail with the error instead.

## Timeouts

Clients should let callers set a timeout for the whole client, and for each call. A call's timeout overrides the client's, and a call can turn the client's timeout off.

- Timeouts apply to unary calls and to input streams, for which the time runs until the result arrives.
- Output and bidirectional streams have no timeout. They stay open for as long as the server keeps them open, and [heartbeats](#connection-liveness) detect lost connections.
- When a call times out, the client sends `CANCEL`, so the server stops working on it, and fails the call with `TIMEOUT`.
- The timeout is not sent to the server.

## Errors

The body of an `ERROR` message contains the error details. When the content type is `application/json` it has the following shape:

```json
{
    "code": "NOT_FOUND",
    "message": "User not found",
    "type": "USER_NOT_FOUND",
    "data": { "userId": "12345" }
}
```

| Field     | Type     | Required | Description                                                                           |
| --------- | -------- | -------- | ------------------------------------------------------------------------------------- |
| `code`    | string   | yes      | The broad category of the error. One of the [error codes](#error-codes).              |
| `message` | string   | yes      | A human readable description of the error.                                            |
| `type`    | string   | no       | Identifies the specific error (e.g. `USER_NOT_FOUND`). Defined by the application.    |
| `data`    | any      | no       | Additional data. When `type` is present, the shape of `data` is determined by `type`. |
| `trace`   | string[] | no       | A stack trace. Should only be included in development environments.                   |

`code` and `type` work at different levels:

- `code` is a broad category from a fixed set defined by Arri. Generic code such as retry logic, middleware, and UI error handling can act on it without knowing anything about the procedure.
- `type` identifies exactly which error occurred. Applications define as many types as they need, each under an appropriate code (e.g. `{ "code": "NOT_FOUND", "type": "USER_NOT_FOUND" }`).

`type` and `data` follow the same shape as an adjacently tagged union (`tagKey: "type"`, `valueKey: "data"`), which allows procedures to declare typed errors. Clients that don't recognize `type` must fall back to a generic error and leave `data` undecoded. This allows servers to add new error types without breaking existing clients.

Errors that procedures don't raise on purpose (e.g. an exception thrown by a library) should be sent as `INTERNAL` with a generic message, and no `data` or `trace`. Their details can contain anything, such as database names or credentials. Servers may offer a development option to send them, and should give applications a way to observe these errors on the server.

### Error Codes

Error codes are transport independent. Each [binding](#transport-bindings) defines how codes map to its transport's native error representation (e.g. HTTP status codes).

Receivers must treat error codes they don't recognize as `UNKNOWN`.

#### Arri Errors

Raised by Arri itself when a message or call cannot be processed.

| Code                       | Description                                                                                                                           |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `PROTOCOL_ERROR`           | A malformed message, broken framing, a message sent in the wrong direction, a duplicate `req-id`, or an unsupported protocol version. |
| `PROCEDURE_NOT_FOUND`      | No procedure exists with the requested rpc name.                                                                                      |
| `INVALID_INPUT`            | The input failed to decode or failed validation. `data` describes the failures.                                                       |
| `UNSUPPORTED_CONTENT_TYPE` | The input's content type is unknown or unsupported.                                                                                   |
| `NOT_ACCEPTABLE`           | The server cannot produce the content type the client accepts.                                                                        |
| `MESSAGE_TOO_LARGE`        | The message exceeds the maximum allowed size.                                                                                         |
| `OUTPUT_ENCODING_ERROR`    | The server's own output failed to encode or failed validation.                                                                        |

#### General Errors

Intended for use by applications. Arri may also raise them.

| Code                  | Description                                                                                                                              |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `BAD_REQUEST`         | The request is invalid for a reason other than failing input validation.                                                                 |
| `UNAUTHENTICATED`     | The caller is not authenticated.                                                                                                         |
| `PERMISSION_DENIED`   | The caller is authenticated but not allowed to perform the operation.                                                                    |
| `NOT_FOUND`           | A requested resource does not exist.                                                                                                     |
| `CONFLICT`            | The operation conflicts with the current state (e.g. the resource already exists).                                                       |
| `FAILED_PRECONDITION` | The system is not in a state required for the operation.                                                                                 |
| `RATE_LIMITED`        | The caller has sent too many requests.                                                                                                   |
| `INTERNAL`            | An unexpected error occurred on the server.                                                                                              |
| `UNIMPLEMENTED`       | The operation is not implemented, e.g. a procedure kind the transport doesn't carry (see [Choosing a Transport](#choosing-a-transport)). |
| `UNAVAILABLE`         | The server is temporarily unable to handle the call.                                                                                     |
| `TIMEOUT`             | The call did not complete in time.                                                                                                       |
| `UNKNOWN`             | The cause of the error is unknown.                                                                                                       |

#### Client Errors

Created by clients for failures that happen on the client side. They are never sent over the wire. Using the same set of codes allows applications to handle server errors and client side failures in the same way.

| Code               | Description                                                                                    |
| ------------------ | ---------------------------------------------------------------------------------------------- |
| `CANCELLED`        | The call was cancelled by the client.                                                          |
| `CONNECTION_ERROR` | The connection failed or was lost.                                                             |
| `INVALID_RESPONSE` | The server's response could not be decoded.                                                    |
| `STREAM_CLOSED`    | Input was sent after the client ended its input stream, or after the server finished the call. |

Once a call is over, sending more input fails. If the call failed, the send fails with the same error as the call (e.g. `TIMEOUT` or `UNAUTHENTICATED`). If the server finished the call (e.g. an input stream procedure that responded before reading all of its input), or the client already ended its input, it fails with `STREAM_CLOSED`.

#### Retries

The following codes indicate a transient failure, and by default clients may retry calls that fail with them:

- `UNAVAILABLE`
- `TIMEOUT`
- `RATE_LIMITED`
- `CONNECTION_ERROR`

A retryable code only means that the failure is transient. Whether it is safe to retry a call also depends on whether the procedure is idempotent.

### Connection-Level Errors

An `ERROR` without a `req-id` is a connection-level error. This is used when a server receives a message it cannot process and cannot determine which call it belongs to.

- When a message fails to parse, receivers should still try to recover its `req-id` so that the error can be reported for the correct call instead of leaving that call hanging.
- If the transport's framing is intact, a message that fails to parse is not fatal and the connection may continue.
- If the framing itself is broken (e.g. an invalid length prefix), the receiver can no longer locate message boundaries and should close the connection.
- A server that rejects a connection (for example, because the client isn't authenticated) sends a connection-level `ERROR` describing why, then closes the connection. A client whose connection closes right after a connection-level `ERROR` fails that connection's calls with that error, instead of a generic connection failure. How each transport binding rejects connections is described in its own specification.

## Versioning

The protocol version is the major version only and is sent as part of the first line of every message (`ARRIRPC/0`). It is versioned independently from the [app definition](/specifications/arri_app_definition.md) schema version.

- A receiver that does not support the protocol version of a message rejects it.
- Optional features should be signaled through headers rather than by changing the protocol version.

## Transport Bindings

| Binding   | Specification                                                |
| --------- | ------------------------------------------------------------ |
| HTTP      | [Arri RPC HTTP Binding](/specifications/arri_rpc_http.md)    |
| WebSocket | [Arri RPC WebSocket Binding](/specifications/arri_rpc_ws.md) |

Every binding must define:

- how connections are established and closed
- how messages are carried (either directly using the [message format](#message-format) or by translating them into native constructs)
- whether request IDs are carried on the wire or assigned by the binding
- which custom header names collide with names the transport treats specially
- any [binding headers](#binding-headers) it uses

A binding whose connections are assembled from separate requests or datagrams (like the HTTP binding's logical connections), rather than carried by a single underlying connection, must say how a server makes sure they all come from the same requester. Otherwise anyone who learns a connection's identifier can act on it. Bindings over a single connection (WebSocket, TCP, QUIC) get this from the underlying connection.

### Choosing a Transport

A server may offer several transports. The [app definition](/specifications/arri_app_definition.md#transports-object)'s `transports` lists them in the server's order of preference, and each entry's required `supportedKinds` says which kinds of procedure the server serves over it.

**Servers** reject a call whose kind its transport doesn't carry with `UNIMPLEMENTED`, before any middleware or the procedure runs. The error's `data` is:

| Field                 | Type     | Description                                                                 |
| --------------------- | -------- | --------------------------------------------------------------------------- |
| `transport`           | string   | The transport the call was made on                                          |
| `kind`                | string   | The procedure's kind                                                        |
| `availableTransports` | string[] | The server's transports that do carry this kind, in its order of preference |

Its message should say the same in words, e.g. `"chat.send" is an input stream, which the server doesn't serve over "http". It's available over "ws".`

**Clients** choose a transport for each call:

1. If the caller chose one, for the whole client or for this call, the call uses it. If the app definition says that transport doesn't carry the call's kind, the call fails with the `UNIMPLEMENTED` error above, without sending anything. Clients never switch a call to a transport other than the one the caller chose.
2. Otherwise the call uses the first transport in the app definition's order that the client can use (it implements the transport and has what it needs to connect, e.g. a URL) and that carries the call's kind.
3. If the client can use some of the transports but none of them carry the call's kind, the call fails with the `UNIMPLEMENTED` error for the first one it can use, without sending anything.

Clients skip transports they don't implement, so a definition can list custom transports without breaking clients that only know the standard ones.

## Open Questions

The following have been discussed but not yet decided:

- **Framing**: Bindings that carry messages over a byte stream (e.g. TCP, HTTP request/response bodies) need a way to delimit messages. Arri plans to define a standard framing (likely a length prefix) with a maximum frame size.
- **Binary heads**: A compact binary head for high-volume message types (`STREAM_DATA`, `STREAM_END`, `CANCEL`, `HEARTBEAT`), negotiated per connection. Deferred until after v1.
- **Flow control**: Per-stream flow control for bindings where many streams share a single connection, so clients slow down instead of hitting a server's input limit. Deferred until after v1.
- **Trailers**: Allowing custom headers on the server's final `STREAM_END`.
- **Typed error declarations**: Whether error types are declared per procedure, shared across an app, or both.
- **Version negotiation**: What a server sends when it receives a message with an unsupported protocol version.
