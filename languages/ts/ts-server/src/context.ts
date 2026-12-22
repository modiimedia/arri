import { ArriHeaders } from '@arrirpc/core';

export interface RpcCall {
    rpcName: string;
    reqId: string;
    /**
     * The connection the call came in on
     */
    connection: CallConnection;
    clientVersion?: string;
    /**
     * The content type of the input
     */
    contentType: string;
    /**
     * The content type the output will be sent as
     */
    responseContentType: string;
    headers: ArriHeaders;
    /**
     * Output streams: the id of the last item the client received, sent when it reconnects to resume
     * the stream. `undefined` on a fresh call. Items get ids from `defineStreamItem`.
     */
    lastMsgId: string | undefined;
    /**
     * Aborted when the call is terminated before the handler is done: the client cancelled, the
     * connection closed, the client sent invalid stream input, or the app was stopped.
     */
    signal: AbortSignal;
    meta: RpcMeta;
}

/**
 * The connection a call came in on, as handlers and middleware see it
 */
export interface CallConnection {
    /**
     * A random, unguessable id, unique to the connection
     */
    readonly id: string;
    /**
     * The name of the transport the connection is on, e.g. `http` or `ws`
     */
    readonly transport: string;
    /**
     * Set by the transport when the connection opens (see each adapter's `onConnectionOpen`), and
     * shared by every call on the connection. See {@link ConnectionData}.
     */
    readonly data: ConnectionData;
    /**
     * Run `listener` when the connection closes. Use it to clean up anything stored per connection.
     * If the connection is already closed the listener runs on the next microtask. Returns a function
     * that removes the listener.
     */
    onClose(listener: ConnectionCloseListener): () => void;
}

/**
 * Data a transport attaches to a connection, shared by every call on it. Use it to pass what
 * middleware needs from the transport, so the middleware works the same on every transport:
 *
 * ```ts
 * declare module '@arrirpc/server' {
 *     interface ConnectionData {
 *         cookie?: string;
 *     }
 * }
 *
 * // over WebSockets, the cookie is only sent with the upgrade request, so keep it for the socket
 * new WebSocketAdapter({
 *     onConnectionOpen({ connection, request }) {
 *         connection.data.cookie = request.headers.get('cookie') ?? undefined;
 *     },
 * });
 *
 * app.use(async (call, next) => {
 *     call.user = await getSessionUser(call.connection.data.cookie);
 *     return next();
 * });
 * ```
 *
 * Empty by default. Declare its fields with module augmentation.
 */
// eslint-disable-next-line @typescript-eslint/no-empty-object-type
export interface ConnectionData {}

/**
 * The call passed to output stream and bidirectional stream handlers.
 */
export interface RpcStreamingCall extends RpcCall {
    /**
     * Send STREAM_START now.
     *
     * By default STREAM_START is sent lazily, just before the first item (or just before STREAM_END
     * if the stream is empty). Anything the handler throws before then is sent as a plain ERROR, which
     * lets transports like HTTP respond with a proper error status. Call this when a stream may be idle
     * for a while before its first item so the client knows the stream is open.
     *
     * Idempotent. Resolves once the message has been handed to the transport.
     */
    sendStreamStart(): Promise<void>;
}

export interface ConnectionCloseEvent {
    connectionId: string;
    transport: string;
    reason: string | undefined;
}

/**
 * Typed as returning `void` so any function fits, including ones that return a value
 * (`() => map.delete(id)`) and async functions. A returned promise that rejects is reported.
 */
export type ConnectionCloseListener = (event: ConnectionCloseEvent) => void;

// eslint-disable-next-line @typescript-eslint/no-empty-object-type
export interface RpcMeta extends Record<string, any> {}
