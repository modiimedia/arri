import type { RpcKind } from '@arrirpc/core';
import {
    ArriHeaders,
    OkMessage,
    StreamDataMessage,
    StreamStartMessage,
} from '@arrirpc/core';

import { ArriClientError } from './errors';

export type { RpcKind };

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
 * The fields any transport's entry in the app definition can have
 */
export interface TransportDefinition {
    [key: string]: unknown;
    /**
     * The kinds the server serves over this transport
     */
    supportedKinds: RpcKind[];
}

/**
 * What an {@link ArriClientContext} hands each of its dispatchers in {@link RpcDispatcher.setup}
 */
export interface DispatcherSetup {
    /**
     * This transport's entry in the app definition's `transports`, with the settings the server's
     * adapter published (e.g. the WebSocket path). `undefined` when the definition doesn't list
     * the transport, or the client has no definition.
     */
    entry: TransportDefinition | undefined;
    /**
     * {@link ArriClientConfig.baseUrl}: where the server is. Dispatchers that need an address can
     * start from it, e.g. its hostname.
     */
    baseUrl: string | undefined;
    /**
     * {@link ArriClientConfig.idleTimeoutMs}, for dispatchers that keep connections open. Use it
     * when the dispatcher's own option is left out. `undefined` when the client doesn't set it.
     */
    idleTimeoutMs: number | null | undefined;
}

/**
 * Carries calls over one transport. The client side of a server's transport adapter.
 */
export interface RpcDispatcher {
    /**
     * Matches the server's transport adapter name (e.g. `http`, `ws`)
     */
    readonly transport: string;
    /**
     * Called by each {@link ArriClientContext} the dispatcher is passed to, when the context is
     * created and before any call, with the app definition's entry for this transport and the
     * client's shared settings. Options passed to the dispatcher itself should win over these.
     *
     * Throw if the dispatcher can't work with what it's given (e.g. no address), so the mistake
     * shows when the client is created rather than on the first call.
     *
     * A dispatcher shared by several contexts is set up once by each, and its calls share
     * connections, so each setup should give the same result. The built-in dispatchers throw if a
     * later one would point them somewhere else.
     */
    setup?(setup: DispatcherSetup): void;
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
