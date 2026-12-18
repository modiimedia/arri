import { ArriHeaders } from '@arrirpc/core';

export interface RpcCall {
    rpcName: string;
    reqId: string;
    /**
     * The name of the transport the call came in on
     */
    transport: string;
    connectionId: string;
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
    /**
     * Run `listener` when the connection this call came in on closes. Use it to clean up anything
     * stored per connection (e.g. keyed by `connectionId`). If the connection is already closed the
     * listener runs on the next microtask. Returns a function that removes the listener.
     */
    onConnectionClose(listener: ConnectionCloseListener): () => void;
}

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
