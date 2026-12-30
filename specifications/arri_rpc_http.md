_This is a work in progress_

# Arri RPC HTTP Binding

This document defines how [Arri RPC](/specifications/arri_rpc.md) messages are carried over HTTP.

## Table of Contents

- [Overview](#overview)
- [Connections](#connections)
- [Routing](#routing)
- [Header Mapping](#header-mapping)
- [Request IDs](#request-ids)
- [Unary Calls](#unary-calls)
- [Output Streams](#output-streams)
- [Input and Bidirectional Streams](#input-and-bidirectional-streams)
- [Cancellation](#cancellation)
- [Errors](#errors)
    - [Error Codes to HTTP Status Codes](#error-codes-to-http-status-codes)
    - [HTTP Status Codes to Error Codes](#http-status-codes-to-error-codes)
- [Browser Origins](#browser-origins)
- [Protected Headers](#protected-headers)
- [Binding Headers](#binding-headers)
- [Open Questions](#open-questions)

## Overview

The HTTP binding does not send Arri messages over the wire as-is. Instead it translates them into native HTTP constructs (methods, status codes, headers, and bodies).

Design goal: **every kind of call that HTTP can naturally express uses plain HTTP.** Unary calls and output streams can be made with any HTTP client (including `curl`) without knowledge of Arri. Only input and bidirectional streams, which HTTP/1.1 cannot express natively, use Arri-specific conventions.

## Connections

Arri connections do not correspond to HTTP connections. Proxies and clients pool and multiplex HTTP connections freely, so the binding never relies on them.

- Each HTTP request is its own Arri connection, which closes when the call ends, unless the request carries an `arri-connection-id`.
- A logical connection spans many HTTP requests and is identified by an [`arri-connection-id`](#binding-headers) that the server issues. [Split calls](#split-calls) require one. Any other call may also use one, so that every call from a client shares a connection id.

## Routing

Every call is a `POST` to the procedure's `httpPath` from the [app definition](/specifications/arri_app_definition.md), relative to the server's base URL (its origin, plus any path a proxy in front of it adds). The server determines the rpc name of an `INVOCATION` from the path of the request.

- `httpPath` includes the server's prefix, if it has one. By default a procedure's path is derived from its name: each dot separated part is kebab-cased and characters outside `[A-Za-z0-9-_~]` are removed (`users.getUser` → `/users/get-user`).
- The binding's own endpoints (`/arri/connect`, `/arri/messages`, `/arri/disconnect`) and reserved procedures such as `arri.describe` are under the prefix. The app definition carries it as `transports.http.prefix`.
- A server may not support split calls (e.g. behind a load balancer without sticky sessions). Its `transports.http.supportedKinds` then lists only `unary` and `out_stream`, so clients use another transport for input and bidirectional streams, and calls of those kinds over HTTP fail with `UNIMPLEMENTED` (see [Choosing a Transport](/specifications/arri_rpc.md#choosing-a-transport)).

## Header Mapping

| Arri                                | HTTP                                                       |
| ----------------------------------- | ---------------------------------------------------------- |
| `content-type`                      | `Content-Type`                                             |
| `accept`                            | `Accept`                                                   |
| `msg-id`                            | the SSE `id` field (see [Output Streams](#output-streams)) |
| `last-msg-id`                       | `Last-Event-ID` request header                             |
| `req-id`                            | `req-id` request header. See [Request IDs](#request-ids).  |
| `client-version`                    | `client-version`                                           |
| Custom headers                      | passed through unchanged                                   |
| [Binding headers](#binding-headers) | `arri-*`                                                   |

Reserved Arri headers with a native HTTP equivalent use that equivalent. Reserved headers without an HTTP equivalent keep their Arri names, which cannot collide with custom headers because they are reserved.

HTTP header names are case-insensitive. HTTP headers that appear more than once are joined with `", "` when converted to Arri headers.

## Request IDs

Each HTTP request carries a single call, so request IDs are optional on the wire:

- If the request includes a `req-id` header, the server uses it as the call's request ID. Otherwise the server assigns one.
- Responses never include a `req-id` header.
- Calls on a [logical connection](#connections) are the exception: they must include `req-id`, and a request ID must not be reused on the same logical connection. Input for a split call travels in separate requests that can arrive late, so the server must be able to tell input for a call that has ended from input for a new call with the same ID. Input requests carry the `req-id` inside their [Arri message](#input-requests) rather than as an HTTP header.

## Unary Calls

```http
POST /users/get-user HTTP/1.1
Content-Type: application/json
Authorization: Bearer abc123

{"id":"12345"}
```

```http
HTTP/1.1 200 OK
Content-Type: application/json

{"id":"12345","name":"John Doe"}
```

- The request body is the `INVOCATION` body.
- A request `Content-Type` of `text/plain` (with any parameters) is treated as `application/json`. `fetch()` sends `text/plain` for string bodies unless told otherwise, and browsers use it to avoid CORS preflight requests. A request without a `Content-Type` is also treated as `application/json`.
- Any other content type the server has no codec for fails with `UNSUPPORTED_CONTENT_TYPE` (`415`), and the error message should list the content types the server supports. `curl -d` sends `application/x-www-form-urlencoded`, which is not read as JSON, so curl users should use `curl --json` or set the header.
- An `OK` message becomes a `200` response. Its body becomes the response body and its custom headers become response headers.
- An `ERROR` message becomes an [error response](#errors).

## Output Streams

Output streams are sent as [Server-Sent Events](https://html.spec.whatwg.org/multipage/server-sent-events.html) (SSE). Clients should send `Accept: text/event-stream`, but servers send SSE whether or not it is present.

`text/event-stream` selects the framing, not the encoding of each item, so servers remove it from `Accept` before negotiating the content type of stream items. Any other media types in `Accept` are negotiated as usual.

```http
POST /users/watch-user HTTP/1.1
Content-Type: application/json
Accept: text/event-stream

{"id":"12345"}
```

```http
HTTP/1.1 200 OK
Content-Type: text/event-stream

id: 1
data: {"id":"12345","name":"John Doe"}

id: 2
data: {"id":"12345","name":"Jane Doe"}

event: STREAM_END
data: no more events

```

| Arri           | SSE                                                                                                    |
| -------------- | ------------------------------------------------------------------------------------------------------ |
| `STREAM_START` | the `200` response status and headers. Custom headers on `STREAM_START` become response headers.       |
| `STREAM_DATA`  | an event with no `event` field, the `msg-id` as its `id` field, and the body as its `data` field       |
| `STREAM_END`   | an event with `event: STREAM_END` and the reason (if any) as its `data` field. The response then ends. |
| `ERROR`        | an event with `event: ERROR` and the error body as its `data` field. The response then ends.           |
| `HEARTBEAT`    | an event with `event: HEARTBEAT`                                                                       |

Servers that send heartbeats announce the interval with a `heartbeat-interval` response header on the event stream, and send a `HEARTBEAT` event at that interval while the stream is open (see [Connection Liveness](/specifications/arri_rpc.md#connection-liveness)). Heartbeats are events rather than SSE comment lines so that clients can observe them. Responses that aren't event streams have no heartbeats.

- Every event has a `data` line, even when it is empty, because `EventSource` does not dispatch events without one.
- `STREAM_DATA` events have no `event` field so that they are dispatched as standard `message` events. This allows third parties to consume Arri streams with any SSE client, including the browser `EventSource` API.
- An `ERROR` that occurs before `STREAM_START` becomes a regular [error response](#errors) instead of an SSE event.
- Clients resume a stream by sending the `Last-Event-ID` header with the `id` of the last event they received.
- SSE is a line based text format, so stream items sent over SSE must not contain `\r` or `\n` bytes. In practice this means SSE streams use `application/json`, since compact JSON never contains raw newlines. Servers write the SSE framing and the body bytes directly without converting the body to a string.

## Input and Bidirectional Streams

HTTP/1.1 (and all browsers) cannot send a request body while simultaneously receiving a response body, so input and bidirectional streams require Arri-specific conventions.

### Split Calls

A split call spreads a single call across multiple HTTP requests on a [logical connection](#connections): one request starts the call and receives its output, and separate input requests carry the client's input.

```txt
1. C → S   POST /arri/connect                      (open a logical connection)
   S → C   200 OK
           Content-Type: application/json
           arri-connection-id: <id>

           {"connectionId":"<id>"}

2. C → S   POST /chat                              (start the call; receives the output)
           arri-connection-id: <id>
           req-id: 1
           Accept: text/event-stream

3. C → S   POST /arri/messages                     (input, one message per request)
           arri-connection-id: <id>
           arri-seq: 0

           ARRIRPC/0 STREAM_START
           req-id: 1
           content-type: application/json

   S → C   204 No Content

4. C → S   POST /arri/messages                     (repeated for each item)
           arri-connection-id: <id>
           arri-seq: 1

           ARRIRPC/0 STREAM_DATA
           req-id: 1

           {"text":"hello"}

5. C → S   POST /arri/messages                     (ends the client's input)
           arri-connection-id: <id>
           arri-seq: 2

           ARRIRPC/0 STREAM_END
           req-id: 1

6. S → C   OK, or SSE ending in STREAM_END, on request 2
```

Paths are relative to the server's base URL and include the server's prefix. Request 2 is a normal call request (see [Unary Calls](#unary-calls) and [Output Streams](#output-streams)) with the two headers that put it on the logical connection.

The response to request 2 may not arrive until the call ends: an input stream's response is its `OK`, and an output stream's headers are sent with its first item. Clients must not wait for it before sending input.

#### Opening a Logical Connection

`POST /arri/connect` with no body. The server responds `200` with the connection id in both the `arri-connection-id` header and a JSON body (`{"connectionId":"<id>"}`). The body lets browsers read the id without CORS exposing the header.

- Connection ids must be unguessable, with at least 122 bits of randomness (a random v4 UUID has 122), since anyone who knows one can send input to its calls.
- A server that is not accepting new calls responds `503`.
- Servers may authenticate this request and associate the result with the connection.

#### Input Requests

`POST /arri/messages` with an `arri-connection-id` header. The body is a single Arri message in the [standard message format](/specifications/arri_rpc.md): `STREAM_START`, `STREAM_DATA`, `STREAM_END`, or `CANCEL`. Its `req-id` identifies the call.

So an input request has two sets of headers: the HTTP headers address the logical connection and order the input, and the Arri message carries its own protocol headers (e.g. `STREAM_START`'s `content-type`).

- `STREAM_START`, `STREAM_DATA`, and `STREAM_END` must include an `arri-seq` header: `0` for the call's first input message, then `1`, `2`, and so on. Clients may send input requests concurrently. The server delivers them to the call in `arri-seq` order.
- `CANCEL` needs no `arri-seq`. It takes effect immediately, ends the call's output request, and does not wait for missing input.
- Input may arrive before the request that starts its call. Servers hold it for a limited time (10 seconds is recommended) and then reject it.
- The response acknowledges delivery only. A `204` means the message was handed to the call. The call's result, including any error caused by this input (e.g. `INVALID_INPUT`), arrives on the call's output request.

| Status | Error code          | Meaning                                                                                                          |
| ------ | ------------------- | ---------------------------------------------------------------------------------------------------------------- |
| 204    |                     | delivered                                                                                                        |
| 400    | `PROTOCOL_ERROR`    | the message could not be parsed (this also fails its call), `arri-seq` is missing, or it is an `INVOCATION`      |
| 404    | `NOT_FOUND`         | the connection is unknown or expired (error `type` `UNKNOWN_CONNECTION`), or the call has ended or never started |
| 409    | `CONFLICT`          | this `arri-seq` was already received for the call                                                                |
| 413    | `MESSAGE_TOO_LARGE` | the message exceeds the server's limit                                                                           |
| 429    | `RATE_LIMITED`      | too much input is waiting on earlier `arri-seq` values. Retry after sending the missing ones                     |

#### Closing a Logical Connection

- `POST /arri/disconnect` with an `arri-connection-id` header closes the connection and ends its calls. The server responds `204` whether or not the connection exists. `POST` (rather than `DELETE`) lets browsers send it with `navigator.sendBeacon` when a page unloads.
- Servers close a logical connection after it has had no call in progress and no requests for an idle timeout (60 seconds is recommended).
- A call request or input request with an unknown or expired connection id gets a `404` with error `type` `UNKNOWN_CONNECTION`. The client should open a new connection.
- Every request of a split call must reach the same server instance. Deployments behind a load balancer need sticky sessions or a shared broker.

#### Connection Identity

The requests of a split call are separate, and only the connection id ties them together. Anyone who learns an id (for example through a cross-site scripting bug, which can read it even when the session cookie is `HttpOnly`) could otherwise start calls on the connection, using any auth data the server attached to it, and send input to or cancel its calls.

So servers should let applications bind a logical connection to whoever opened it:

- The application provides a function that identifies the requester of a request, e.g. by their user or session id, and returns nothing for anonymous requests.
- Anonymous is an identity like any other. An anonymous request can't use a connection opened by a signed-in requester, nor the reverse.
- The server identifies the request that opens the connection, and every later request that uses it: call requests, input requests (before parsing their message), and disconnects.
- A request whose identity differs from the opener's is handled as if the connection didn't exist: `404` with error `type` `UNKNOWN_CONNECTION`, and a disconnect is ignored. This doesn't reveal that the connection exists, and a client whose identity changed (e.g. it signed in as someone else) opens a new connection.
- The identity should be stable for the length of a session. If it changes because a token was refreshed, calls in progress fail.

Clients must send the same headers (including any credentials) on every request of a split call, so the server can identify them.

### Streaming Request Bodies

Clients that can stream a request body while receiving the response (e.g. over HTTP/2, or native clients using chunked transfer encoding) may instead carry the entire call in a single request, with the input stream sent as the request body. This requires the standard [framing](/specifications/arri_rpc.md#open-questions), which is not yet defined.

## Cancellation

A client cancels a call (`CANCEL`) by aborting the HTTP request that receives the call's output. When that request is closed the server terminates the call. Split calls can also be cancelled with a `CANCEL` [input request](#input-requests), which ends the output request as well.

Servers respond to an output request that was cancelled before it got a response with status `499` and no body. Usually nobody reads it. `CANCELLED` is a client error code, so it is never sent as an error body.

## Errors

An `ERROR` message is sent as an HTTP response whose status code is determined by the error's [code](/specifications/arri_rpc.md#error-codes) and whose body is the [error body](/specifications/arri_rpc.md#errors).

```http
HTTP/1.1 404 Not Found
Content-Type: application/json

{"code":"NOT_FOUND","message":"User not found","type":"USER_NOT_FOUND","data":{"userId":"12345"}}
```

- Custom headers on the `ERROR` message become response headers.
- Errors that occur after an output stream has started are sent as SSE events (see [Output Streams](#output-streams)).

### Error Codes to HTTP Status Codes

| Error Code                 | HTTP Status |
| -------------------------- | ----------- |
| `PROTOCOL_ERROR`           | 400         |
| `PROCEDURE_NOT_FOUND`      | 404         |
| `INVALID_INPUT`            | 400         |
| `UNSUPPORTED_CONTENT_TYPE` | 415         |
| `NOT_ACCEPTABLE`           | 406         |
| `MESSAGE_TOO_LARGE`        | 413         |
| `OUTPUT_ENCODING_ERROR`    | 500         |
| `BAD_REQUEST`              | 400         |
| `UNAUTHENTICATED`          | 401         |
| `PERMISSION_DENIED`        | 403         |
| `NOT_FOUND`                | 404         |
| `CONFLICT`                 | 409         |
| `FAILED_PRECONDITION`      | 412         |
| `RATE_LIMITED`             | 429         |
| `INTERNAL`                 | 500         |
| `UNIMPLEMENTED`            | 501         |
| `UNAVAILABLE`              | 503         |
| `TIMEOUT`                  | 504         |
| `UNKNOWN`                  | 500         |

- Any other error code is sent as `500`.
- [Client error codes](/specifications/arri_rpc.md#client-errors) are never sent by servers and have no mapping.
- Several codes share a status code. The error body's `code` is always authoritative.

### HTTP Status Codes to Error Codes

Clients may receive error responses that did not come from an Arri server (for example a `502` page from a proxy, or a `429` from a CDN). When an error response's body is not a valid error body, clients determine the error code from the HTTP status code:

| HTTP Status | Error Code                 |
| ----------- | -------------------------- |
| 400         | `BAD_REQUEST`              |
| 401         | `UNAUTHENTICATED`          |
| 403         | `PERMISSION_DENIED`        |
| 404         | `NOT_FOUND`                |
| 406         | `NOT_ACCEPTABLE`           |
| 408         | `TIMEOUT`                  |
| 409         | `CONFLICT`                 |
| 412         | `FAILED_PRECONDITION`      |
| 413         | `MESSAGE_TOO_LARGE`        |
| 415         | `UNSUPPORTED_CONTENT_TYPE` |
| 429         | `RATE_LIMITED`             |
| 501         | `UNIMPLEMENTED`            |
| 502         | `UNAVAILABLE`              |
| 503         | `UNAVAILABLE`              |
| 504         | `TIMEOUT`                  |
| other       | `UNKNOWN`                  |

The original status code and response body should be made available to application code for debugging.

## Browser Origins

By default, a server only accepts calls from browser pages on its own origin. Servers may allow other origins.

Leaving out [CORS](https://fetch.spec.whatwg.org/#http-cors-protocol) headers isn't enough to keep other origins out. It stops a page from reading the response, but not from sending the call. Browsers send a `POST` with a `text/plain` body and no custom headers without a preflight, and servers read `text/plain` bodies as JSON, so the procedure would still run. Servers therefore check the origin themselves:

- Requests without an `Origin` header don't come from browsers and are accepted.
- A request is from the server's own origin when the host and port of its `Origin` match the host it was sent to. The scheme isn't compared, because proxies that terminate TLS pass `https` requests on as `http`.
- A call from any other origin that the server doesn't allow fails with `PERMISSION_DENIED`, before it reaches the procedure.

For origins it allows, a server:

- answers `OPTIONS` requests to its procedure paths and binding endpoints with `204` and the CORS headers, allowing the method `POST`
- adds `Access-Control-Allow-Origin` (and `Access-Control-Expose-Headers`) to every response from those paths, including errors, so the page can read error bodies
- allows the request headers clients send: `content-type`, `accept`, `client-version`, `last-event-id`, `arri-connection-id`, `arri-seq`, and the application's custom headers
- exposes the response headers clients read: `arri-connection-id`, `heartbeat-interval`, and any custom headers procedures respond with

Preflight requests from origins it doesn't allow get a response without CORS headers, so the browser doesn't send the call.

## Protected Headers

The following header names have special meaning in HTTP or in this binding. Clients and servers using the HTTP binding must reject custom headers with these names:

- `connection`
- `content-encoding`
- `content-length`
- `expect`
- `host`
- `keep-alive`
- `last-event-id` (used for `last-msg-id`)
- `proxy-authenticate`
- `proxy-authorization`
- `proxy-connection`
- `te`
- `trailer`
- `transfer-encoding`
- `upgrade`

## Binding Headers

| Header               | Description                                                   |
| -------------------- | ------------------------------------------------------------- |
| `arri-connection-id` | Identifies a [logical connection](#connections).              |
| `arri-seq`           | Orders the [input requests](#input-requests) of a split call. |

## Open Questions

- **Input batching**: Carrying several input messages in one request body, once the standard framing is defined.
- **Stream item content type**: SSE responses are `text/event-stream`, so the content type of their items is not on the wire. JSON is assumed.
- **Arri framing over HTTP**: Whether output streams can also be sent using the standard Arri framing (e.g. via a dedicated `Accept` value) to support binary content types.
- **GET requests**: How procedures invoked with `GET` receive their input (e.g. as URL query parameters) and how that is represented in an `INVOCATION`.
