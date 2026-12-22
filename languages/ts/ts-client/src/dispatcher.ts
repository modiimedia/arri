import {
    ArriHeaders,
    OkMessage,
    StreamDataMessage,
    StreamStartMessage,
} from '@arrirpc/core';

import { ArriClientError } from './errors';

export type RpcKind = 'unary' | 'out_stream' | 'in_stream' | 'duplex_stream';

/**
 * Everything a dispatcher needs to start a call. Bodies are bytes: dispatchers never encode or
 * decode, so the same dispatcher serves generated clients and raw callers (e.g. the CLI) alike.
 */
export interface CallRequest {
    rpcName: string;
    kind: RpcKind;
    /**
     * HTTP: the procedure's path from the app definition, prefix included, relative to the base URL.
     * When left out the HTTP dispatcher derives one from `rpcName`.
     */
    httpPath?: string;
    /**
     * The INVOCATION body: the encoded input of a unary or output stream call. Calls with a stream
     * input send their items with {@link DispatchedCall.send} instead.
     */
    body?: Uint8Array;
    /**
     * The content type of `body`, and of every input stream item. Defaults to `application/json`.
     */
    contentType?: string;
    /**
     * The content type to receive. Defaults to `contentType`.
     */
    accept?: string;
    /**
     * Custom headers. These are Arri headers, so they mean the same thing on every transport (e.g.
     * `authorization`).
     */
    headers?: ArriHeaders;
    clientVersion?: string;
    /**
     * The id of the last stream item received, to resume an output stream
     */
    lastMsgId?: string;
    /**
     * Aborting cancels the call
     */
    signal?: AbortSignal;
}

/**
 * The messages the server sends for one call, in order:
 *
 * - unary and input stream calls: one `OK`
 * - output and bidirectional streams: `STREAM_START`, then any number of `STREAM_DATA`
 *
 * Iteration ends after `OK` or the server's `STREAM_END`. If the call fails (an `ERROR` from the
 * server, a lost connection, a cancel) iteration throws an `ArriClientError`.
 */
export type CallResponse = OkMessage | StreamStartMessage | StreamDataMessage;

export interface DispatchedCall {
    readonly responses: AsyncIterable<CallResponse>;
    /**
     * Send one input stream item (input and bidirectional streams). Resolves once the transport has
     * accepted it. Items are delivered in the order `send` is called.
     *
     * Rejects with an {@link ArriClientError}. Once the call is over it rejects with the error the
     * call failed with, or `STREAM_CLOSED` if the server finished it. After {@link end} it rejects
     * with `STREAM_CLOSED`.
     */
    send(body: Uint8Array): Promise<void>;
    /**
     * Finish the input stream. Does nothing if it was already ended. Once the call is over it rejects
     * like {@link send}.
     */
    end(): Promise<void>;
    /**
     * Abandon the call. Iterating {@link responses} then throws `CANCELLED`. Does nothing once the
     * call has ended.
     */
    cancel(reason?: string): void;
}

/**
 * Carries calls over one transport. The client side of a server's transport adapter.
 */
export interface RpcDispatcher {
    /**
     * Matches the server's transport adapter name (e.g. `http`, `ws`)
     */
    readonly transport: string;
    dispatch(request: CallRequest): DispatchedCall;
    /**
     * Cancel every call in progress and release connections. The dispatcher can still be used
     * afterwards; it reconnects on the next call.
     */
    close(): Promise<void>;
}

/**
 * A call that failed before anything was sent, e.g. because the transport can't carry it
 */
export function failedCall(error: ArriClientError): DispatchedCall {
    return {
        responses: {
            [Symbol.asyncIterator]: () => ({
                next: () => Promise.reject(error),
            }),
        },
        send: () => Promise.reject(error),
        end: () => Promise.resolve(),
        cancel() {},
    };
}

export function isInputStream(kind: RpcKind): boolean {
    return kind === 'in_stream' || kind === 'duplex_stream';
}

export function isOutputStream(kind: RpcKind): boolean {
    return kind === 'out_stream' || kind === 'duplex_stream';
}
