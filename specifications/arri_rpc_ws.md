_This is a work in progress_

# Arri RPC WebSocket Binding

This document defines how [Arri RPC](/specifications/arri_rpc.md) messages are carried over WebSockets.

## Table of Contents

- [Overview](#overview)
- [Connections](#connections)
- [Endpoint](#endpoint)
- [Handshake](#handshake)
- [Origin Checks](#origin-checks)
- [Message Framing](#message-framing)
- [Request IDs](#request-ids)
- [Invalid Messages](#invalid-messages)
- [Closing](#closing)
- [Heartbeats](#heartbeats)
- [Protected Headers](#protected-headers)
- [Binding Headers](#binding-headers)
- [Open Questions](#open-questions)

## Overview

The WebSocket binding carries Arri messages directly, using the [message format](/specifications/arri_rpc.md#message-format). It does not translate them into native constructs. Every kind of call (unary, output stream, input stream, and bidirectional) is supported, and any number of calls may be in flight on a single socket.

## Connections

- Each WebSocket is one connection.
- Every call on the socket belongs to that connection, and request IDs are scoped to it.
- When the socket closes, every call on it is terminated.

## Endpoint

Servers accept upgrades at one path, published in the [app definition](/specifications/arri_app_definition.md) as `transports.ws.path` (`/arri/ws` by default), and reject upgrades to any other path with `404`. Clients connect to the server's base URL with a `ws://` or `wss://` scheme, plus that path.

## Handshake

A connection is established with a standard WebSocket upgrade request (RFC 6455). The server may reject the upgrade with any HTTP status before the socket opens (for example, `401` when credentials are missing).

The binding's subprotocol is `arrirpc.<protocol version>`, which is currently `arrirpc.0`.

- Clients should offer the subprotocol in the `Sec-WebSocket-Protocol` header.
- If the client offers one or more subprotocols and `arrirpc.0` is among them, the server selects it.
- If the client offers subprotocols but not `arrirpc.0`, the server rejects the upgrade with `400`.
- If the client offers no subprotocols, the server accepts the upgrade without selecting one. This allows clients that cannot set subprotocols.

Headers on the upgrade request are not Arri headers. They are available to the server when the connection is established (for example, for authentication) but are not attached to any call.

## Origin Checks

Browsers don't apply CORS to WebSockets. Any page can open a socket to any server, and the browser sends the user's cookies with the upgrade request. If calls are authenticated by cookies, another site could make calls as the user (cross-site WebSocket hijacking). So servers check the origin themselves, following the same rules as the [HTTP binding](/specifications/arri_rpc_http.md#browser-origins):

- By default, only pages on the server's own origin may connect. Servers may allow other origins.
- Requests without an `Origin` header don't come from browsers and are accepted.
- A request is from the server's own origin when the host and port of its `Origin` match the host it was sent to. The scheme isn't compared.
- An upgrade request from any other origin that the server doesn't allow is rejected with `403`.

## Message Framing

- Each WebSocket message contains exactly one Arri message.
- Servers and clients send binary frames.
- Receivers must also accept text frames. The UTF-8 bytes of a text frame are treated as the message.
- Fragmented WebSocket messages are reassembled by the WebSocket layer before being parsed, so a single Arri message may span multiple frames.

## Request IDs

Request IDs are always carried on the wire, because many calls share the socket.

## Invalid Messages

WebSocket framing keeps message boundaries intact, so a message that fails to parse is never fatal to the connection. It is handled as described in [Connection-Level Errors](/specifications/arri_rpc.md#connection-level-errors):

- If the receiver can recover the message's `req-id`, it reports a `PROTOCOL_ERROR` for that call. If the call is active it is terminated.
- Otherwise it sends a connection-level `ERROR` (no `req-id`) with the code `PROTOCOL_ERROR`.

Servers may limit the size of a message. A message over the limit is rejected with `MESSAGE_TOO_LARGE`, following the same rules for recovering the `req-id`. The connection stays open.

## Closing

Either side may close the socket at any time.

| Close code | Used when                                                                                                    |
| ---------- | ------------------------------------------------------------------------------------------------------------ |
| `1000`     | Normal closure.                                                                                              |
| `1001`     | The server is shutting down. Servers send `GOAWAY` first and close the socket once in-flight calls finish.   |
| `1008`     | The server rejected the connection after the handshake. See [Rejecting Connections](#rejecting-connections). |
| `1011`     | The server failed to set up the connection after the handshake.                                              |

Close reasons are informational only and limited to 123 bytes by RFC 6455.

### Rejecting Connections

Browsers don't let pages see why a WebSocket handshake failed: a rejected upgrade and a network failure look the same. So servers should reject clients after the handshake rather than during it, whenever the client should be able to tell why:

1. Complete the handshake and send `CONNECTION_START` as usual.
2. Send a [connection-level](/specifications/arri_rpc.md#connection-level-errors) `ERROR` describing why, e.g. `UNAUTHENTICATED` or `PERMISSION_DENIED`.
3. Close the socket with `1008`, or `1011` if the server failed to set up the connection (with the code `INTERNAL`).

The server ignores any calls the client sent before the socket closed. Clients fail every call on the socket with the error, including ones still waiting for the socket to open. Output streams reconnect only if the error's code is one they reconnect after (e.g. `UNAVAILABLE`); after `UNAUTHENTICATED` or `PERMISSION_DENIED` they stop.

If the socket closes without such an error, clients fail its calls with `CONNECTION_ERROR`. Clients should include the close code and reason in the error, for debugging.

Servers may still reject upgrades during the handshake, e.g. for a disallowed [origin](#origin-checks) or an unknown path. Clients that can see the handshake response should map its status to an error code as described in [HTTP Status Codes to Error Codes](/specifications/arri_rpc_http.md#http-status-codes-to-error-codes); browsers can only report `CONNECTION_ERROR`.

## Heartbeats

When the socket opens, the server sends `CONNECTION_START`. If it sends heartbeats, `CONNECTION_START` carries the interval as `heartbeat-interval`, and the server sends a `HEARTBEAT` message at that interval for as long as the socket is open. See [Connection Liveness](/specifications/arri_rpc.md#connection-liveness) for how clients use them.

These are Arri messages rather than WebSocket ping frames because browsers answer pings without telling the page, so a browser client could not otherwise notice a socket that has silently died. Servers may also use ping frames to detect dead clients.

## Protected Headers

None. Arri headers are carried inside Arri messages, never as WebSocket or HTTP headers, so they cannot collide with names the transport treats specially.

## Binding Headers

None.

## Open Questions
