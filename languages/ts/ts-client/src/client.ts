import { ArriHeaders } from '@arrirpc/core';

import {
    CallRequest,
    CallResponse,
    DispatchedCall,
    RpcDispatcher,
    RpcKind,
} from './dispatcher';
import { HttpDispatcher } from './dispatcher_http';
import { DEFAULT_WEBSOCKET_PATH, WsDispatcher } from './dispatcher_ws';
import { ArriClientError, toClientError } from './errors';
import { textDecoder, textEncoder } from './utils';

type MaybePromise<T> = T | Promise<T>;

export type HeaderInput = ArriHeaders | Record<string, string | undefined>;

export interface ArriClientConfig {
    /**
     * The server's origin (e.g. `https://api.example.com`), plus any path a proxy in front of the
     * server adds. Paths from the app definition are relative to it.
     */
    baseUrl?: string;
    /**
     * The full URL of the server's WebSocket endpoint. Defaults to `baseUrl` with a `ws://` or
     * `wss://` scheme, plus the app definition's WebSocket path (`/arri/ws` if it has none).
     */
    wsUrl?: string;
    /**
     * The transport calls use unless a call says otherwise: `http` (default), `ws`, or the name of
     * one of `dispatchers`
     */
    transport?: string;
    /**
     * Headers sent with every call. Pass a function to compute them per call, e.g. to read a fresh
     * access token.
     */
    headers?: HeaderInput | (() => MaybePromise<HeaderInput>);
    /**
     * Used by the HTTP transport. Defaults to the global `fetch`.
     */
    fetch?: typeof fetch;
    /**
     * Used by the WebSocket transport. Defaults to the global `WebSocket`.
     */
    WebSocket?: typeof WebSocket;
    /**
     * Custom dispatchers. One with the same `transport` name as a built-in one replaces it. A
     * generated client's `transports` holds the app definition's settings for each transport.
     */
    dispatchers?: RpcDispatcher[];
    /**
     * Called with every error a call fails with, before the call reports it. Not called when you
     * cancel a call yourself.
     */
    onError?: (error: ArriClientError) => void;
}

export interface CallOptions {
    /**
     * Merged over the client's headers
     */
    headers?: HeaderInput;
    /**
     * Abort to cancel the call
     */
    signal?: AbortSignal;
    /**
     * Override the client's transport for this call
     */
    transport?: string;
}

export interface StreamHooks<TOut> {
    /**
     * Receive items as they arrive. Passing this consumes the stream, so it can't also be iterated.
     */
    onMessage?: (item: TOut) => void;
    /**
     * The stream failed. Not called when you cancel the stream yourself.
     */
    onError?: (error: ArriClientError) => void;
    /**
     * The server started the stream
     */
    onOpen?: () => void;
    /**
     * The stream is over, for any reason. Called once.
     */
    onClose?: () => void;
}

export interface OutStreamOptions<TOut> extends CallOptions, StreamHooks<TOut> {
    /**
     * Resume a stream after this item
     */
    lastMsgId?: string;
}

export type DuplexStreamOptions<TOut> = CallOptions & StreamHooks<TOut>;

/**
 * How a generated client encodes one procedure's input and decodes its output
 */
export interface ProcedureCodec<TIn, TOut> {
    rpcName: string;
    /** HTTP: the procedure's path from the app definition */
    httpPath?: string;
    /** Returns `undefined` for procedures without an input */
    encodeInput(input: TIn): Uint8Array | undefined;
    /** `body` is `undefined` for procedures without an output */
    decodeOutput(body: Uint8Array | undefined): TOut;
    /** Defaults to `application/json` */
    contentType?: string;
}

export interface JsonProcedureCodecOptions<TIn, TOut> {
    rpcName: string;
    /** HTTP: the procedure's path from the app definition */
    httpPath?: string;
    /** Leave out if the procedure has no input */
    inputToJsonString?: (input: TIn) => string;
    /** Leave out if the procedure has no output */
    outputFromJsonString?: (json: string) => TOut;
}

/**
 * A {@link ProcedureCodec} for JSON, built from a generated model's `toJsonString` and
 * `fromJsonString` functions
 */
export function jsonProcedureCodec<TIn = undefined, TOut = undefined>(
    options: JsonProcedureCodecOptions<TIn, TOut>,
): ProcedureCodec<TIn, TOut> {
    const { rpcName, httpPath, inputToJsonString, outputFromJsonString } =
        options;
    return {
        rpcName,
        httpPath,
        encodeInput: inputToJsonString
            ? (input) => textEncoder.encode(inputToJsonString(input))
            : () => undefined,
        decodeOutput: outputFromJsonString
            ? (body) =>
                  outputFromJsonString(body ? textDecoder.decode(body) : '')
            : () => undefined as TOut,
    };
}

/**
 * A stream of outputs. Consume it one of two ways:
 *
 * - **pull:** iterate it with `for await`. Breaking out of the loop cancels the call.
 * - **push:** pass `onMessage` when making the call.
 *
 * Cancelling the stream yourself (`cancel()`, `break`, or aborting the call's signal) ends it quietly.
 */
export interface OutputStream<TOut> extends AsyncIterable<TOut> {
    /** The id of the last item received. Pass it as `lastMsgId` to resume. */
    readonly lastMsgId: string | undefined;
    cancel(reason?: string): void;
}

/**
 * A call with a stream of inputs and one output
 */
export interface InputStreamCall<TIn, TOut> {
    /** Resolves once the item has been handed to the transport */
    send(item: TIn): Promise<void>;
    /** Finish the input and wait for the output */
    end(): Promise<TOut>;
    /** The output. The server may respond before the input is finished. */
    readonly result: Promise<TOut>;
    cancel(reason?: string): void;
}

/**
 * A call with a stream of inputs and a stream of outputs
 */
export interface DuplexStreamCall<TIn, TOut> extends OutputStream<TOut> {
    /** Resolves once the item has been handed to the transport */
    send(item: TIn): Promise<void>;
    /** Finish the input. Outputs may keep arriving. */
    end(): Promise<void>;
}

/**
 * The app definition's `transports`: settings for each transport's dispatcher, keyed by transport
 * name. Generated clients include it.
 */
export interface TransportDefinitions {
    http?: {
        prefix?: string;
        unsupportedKinds?: RpcKind[];
        [key: string]: unknown;
    };
    ws?: {
        path?: string;
        [key: string]: unknown;
    };
    [transport: string]: Record<string, unknown> | undefined;
}

export interface ArriClientContextOptions {
    /**
     * Sent as `client-version`
     */
    clientVersion?: string;
    /**
     * From the app definition. The built-in dispatchers read their entries.
     */
    transports?: TransportDefinitions;
}

/**
 * Holds what a generated client and its services share: configuration and connections. Calls are
 * made through it.
 */
export class ArriClientContext {
    private readonly config: ArriClientConfig;
    private readonly defaultTransport: string;
    private readonly dispatchers = new Map<string, RpcDispatcher>();

    readonly clientVersion: string | undefined;
    readonly transports: TransportDefinitions;

    constructor(
        config: ArriClientConfig = {},
        options: ArriClientContextOptions = {},
    ) {
        this.config = config;
        this.clientVersion = options.clientVersion;
        this.transports = options.transports ?? {};
        this.defaultTransport =
            config.transport ??
            (!config.baseUrl && config.wsUrl ? 'ws' : 'http');
        for (const dispatcher of config.dispatchers ?? []) {
            this.dispatchers.set(dispatcher.transport, dispatcher);
        }
    }

    /**
     * The dispatcher for a transport, created when first needed
     */
    getDispatcher(transport: string = this.defaultTransport): RpcDispatcher {
        const existing = this.dispatchers.get(transport);
        if (existing) return existing;
        let dispatcher: RpcDispatcher;
        switch (transport) {
            case 'http':
                if (this.config.baseUrl === undefined) {
                    throw new Error('The http transport needs a baseUrl');
                }
                dispatcher = new HttpDispatcher({
                    baseUrl: this.config.baseUrl,
                    fetch: this.config.fetch,
                    prefix: this.transports.http?.prefix,
                    unsupportedKinds: this.transports.http?.unsupportedKinds,
                });
                break;
            case 'ws': {
                const url =
                    this.config.wsUrl ??
                    (this.config.baseUrl === undefined
                        ? undefined
                        : `${this.config.baseUrl
                              .replace(/^http(s?):\/\//i, 'ws$1://')
                              .replace(/\/+$/, '')}${
                              this.transports.ws?.path ?? DEFAULT_WEBSOCKET_PATH
                          }`);
                if (!url) {
                    throw new Error(
                        'The ws transport needs a wsUrl or baseUrl',
                    );
                }
                dispatcher = new WsDispatcher({
                    url,
                    WebSocket: this.config.WebSocket,
                });
                break;
            }
            default:
                throw new Error(
                    `No dispatcher for transport "${transport}". Pass one in the dispatchers option.`,
                );
        }
        this.dispatchers.set(transport, dispatcher);
        return dispatcher;
    }

    /**
     * Cancel every call in progress and close connections. The client can still be used afterwards.
     */
    async close(): Promise<void> {
        await Promise.all([...this.dispatchers.values()].map((d) => d.close()));
    }

    async unary<TIn, TOut>(
        codec: ProcedureCodec<TIn, TOut>,
        input: TIn,
        options?: CallOptions,
    ): Promise<TOut> {
        try {
            const call = await this.dispatch(
                'unary',
                codec,
                options,
                codec.encodeInput(input),
            );
            return decode(codec, await result(call));
        } catch (err) {
            const error = toClientError(err);
            this.config.onError?.(error);
            throw error;
        }
    }

    outStream<TIn, TOut>(
        codec: ProcedureCodec<TIn, TOut>,
        input: TIn,
        options: OutStreamOptions<TOut> = {},
    ): OutputStream<TOut> {
        const call = deferredCall(
            this.dispatch(
                'out_stream',
                codec,
                options,
                codec.encodeInput(input),
            ),
        );
        return new StreamReader(call, codec, options, this.config.onError);
    }

    inStream<TIn, TOut>(
        codec: ProcedureCodec<TIn, TOut>,
        options?: CallOptions,
    ): InputStreamCall<TIn, TOut> {
        const call = deferredCall(this.dispatch('in_stream', codec, options));
        const output = result(call).then(
            (body) => decode(codec, body),
            (err) => {
                const error = toClientError(err);
                this.config.onError?.(error);
                throw error;
            },
        );
        // callers may only look at end(); don't report the failure as unhandled too
        output.catch(() => {});
        return {
            send: (item) => call.send(encodeItem(codec, item)),
            end: async () => {
                try {
                    await call.end();
                } catch (err) {
                    // If the server already responded (e.g. it stopped reading early), that
                    // response is the answer
                    return Promise.race([output, Promise.reject(err)]);
                }
                return output;
            },
            result: output,
            cancel: (reason) => call.cancel(reason),
        };
    }

    duplexStream<TIn, TOut>(
        codec: ProcedureCodec<TIn, TOut>,
        options: DuplexStreamOptions<TOut> = {},
    ): DuplexStreamCall<TIn, TOut> {
        const call = deferredCall(
            this.dispatch('duplex_stream', codec, options),
        );
        const reader = new StreamReader(
            call,
            codec,
            options,
            this.config.onError,
        );
        return {
            get lastMsgId() {
                return reader.lastMsgId;
            },
            cancel: (reason) => reader.cancel(reason),
            [Symbol.asyncIterator]: () => reader[Symbol.asyncIterator](),
            send: (item) => call.send(encodeItem(codec, item)),
            end: () => call.end(),
        };
    }

    /**
     * Resolves the headers (which may be async), then dispatches the call
     */
    private dispatch(
        kind: RpcKind,
        codec: ProcedureCodec<any, any>,
        options: (CallOptions & { lastMsgId?: string }) | undefined,
        body?: Uint8Array,
    ): DispatchedCall | Promise<DispatchedCall> {
        const dispatcher = this.getDispatcher(options?.transport);
        const start = (headers: ArriHeaders): DispatchedCall => {
            if (options?.headers) mergeHeaders(headers, options.headers);
            const request: CallRequest = {
                rpcName: codec.rpcName,
                httpPath: codec.httpPath,
                kind,
                body,
                contentType: codec.contentType,
                headers,
                clientVersion: this.clientVersion || undefined,
                lastMsgId: options?.lastMsgId,
                signal: options?.signal,
            };
            return dispatcher.dispatch(request);
        };
        const headers = this.config.headers;
        if (typeof headers !== 'function') {
            return start(toArriHeaders(headers));
        }
        const resolved = headers();
        if (resolved instanceof Promise) {
            return resolved.then((value) => start(toArriHeaders(value)));
        }
        return start(toArriHeaders(resolved));
    }
}

/**
 * Reads a stream's outputs, in pull or push mode
 */
class StreamReader<TOut> implements OutputStream<TOut> {
    lastMsgId: string | undefined;
    private isConsumed = false;
    private isCancelledLocally = false;

    constructor(
        private readonly call: DispatchedCall,
        private readonly codec: ProcedureCodec<any, TOut>,
        private readonly hooks: StreamHooks<TOut> & { signal?: AbortSignal },
        private readonly onClientError:
            | ((error: ArriClientError) => void)
            | undefined,
    ) {
        hooks.signal?.addEventListener(
            'abort',
            () => (this.isCancelledLocally = true),
            { once: true },
        );
        if (hooks.onMessage) void this.push(hooks.onMessage);
    }

    cancel(reason?: string): void {
        this.isCancelledLocally = true;
        this.call.cancel(reason);
    }

    [Symbol.asyncIterator](): AsyncIterator<TOut> {
        if (this.isConsumed) {
            throw new Error(
                this.hooks.onMessage
                    ? 'This stream is consumed by onMessage, so it cannot be iterated'
                    : 'This stream can only be iterated once',
            );
        }
        this.isConsumed = true;
        return this.read();
    }

    private async push(onMessage: (item: TOut) => void) {
        this.isConsumed = true;
        try {
            for await (const item of this.read()) onMessage(item);
        } catch (err) {
            // read() has already reported it, unless nobody was listening
            if (!this.hooks.onError && !this.onClientError) {
                // eslint-disable-next-line no-console
                console.error(
                    `[arri] Unhandled error in stream "${this.codec.rpcName}". Pass onError to handle it.`,
                    err,
                );
            }
        }
    }

    private async *read(): AsyncGenerator<TOut> {
        try {
            for await (const msg of this.call.responses) {
                if (msg.type === 'STREAM_START') {
                    this.hooks.onOpen?.();
                    continue;
                }
                if (msg.type !== 'STREAM_DATA') continue;
                if (msg.msgId !== undefined) this.lastMsgId = msg.msgId;
                yield decode(this.codec, msg.body);
            }
        } catch (err) {
            const error = toClientError(err);
            if (this.isCancelledLocally && error.code === 'CANCELLED') return;
            // a decode failure ends the stream
            this.call.cancel(error.message);
            this.onClientError?.(error);
            this.hooks.onError?.(error);
            throw error;
        } finally {
            this.hooks.onClose?.();
        }
    }
}

/**
 * A call that may still be waiting on async headers before it's dispatched
 */
function deferredCall(
    call: DispatchedCall | Promise<DispatchedCall>,
): DispatchedCall {
    if (!(call instanceof Promise)) return call;
    let cancelReason: { reason?: string } | undefined;
    const ready = call.then((started) => {
        if (cancelReason) started.cancel(cancelReason.reason);
        return started;
    });
    ready.catch(() => {});
    return {
        responses: {
            [Symbol.asyncIterator]() {
                let inner: AsyncIterator<CallResponse> | undefined;
                return {
                    async next() {
                        inner ??= (await ready).responses[
                            Symbol.asyncIterator
                        ]();
                        return inner.next();
                    },
                    async return() {
                        if (inner?.return) return inner.return();
                        cancelReason ??= {
                            reason: 'stopped reading the response',
                        };
                        void ready.then(
                            (started) => started.cancel(cancelReason?.reason),
                            () => {},
                        );
                        return { done: true, value: undefined };
                    },
                };
            },
        },
        send: (body) => ready.then((started) => started.send(body)),
        end: () => ready.then((started) => started.end()),
        cancel(reason) {
            cancelReason ??= { reason };
            void ready.then(
                (started) => started.cancel(reason),
                () => {},
            );
        },
    };
}

async function result(call: DispatchedCall | Promise<DispatchedCall>) {
    for await (const msg of (await call).responses) {
        if (msg.type === 'OK') return msg.body;
    }
    throw new ArriClientError('INVALID_RESPONSE', {
        message: 'the call ended without a result',
    });
}

function decode<TOut>(
    codec: ProcedureCodec<any, TOut>,
    body: Uint8Array | undefined,
): TOut {
    try {
        return codec.decodeOutput(body);
    } catch (err) {
        throw new ArriClientError('INVALID_RESPONSE', {
            message: `could not decode the output of "${codec.rpcName}": ${err instanceof Error ? err.message : err}`,
            cause: err,
        });
    }
}

function encodeItem<TIn>(codec: ProcedureCodec<TIn, any>, item: TIn) {
    return codec.encodeInput(item) ?? new Uint8Array();
}

function toArriHeaders(input: HeaderInput | undefined): ArriHeaders {
    const headers = new ArriHeaders();
    if (input) mergeHeaders(headers, input);
    return headers;
}

function mergeHeaders(target: ArriHeaders, input: HeaderInput) {
    const entries =
        input instanceof ArriHeaders ? [...input] : Object.entries(input);
    for (const [key, value] of entries) {
        if (value === undefined) continue;
        target.set(key, value);
    }
}
