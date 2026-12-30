import { ArriHeaders, unsupportedKindError } from '@arrirpc/core';

import {
    CallRequest,
    CallResponse,
    DispatchedCall,
    failedCall,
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
     * The transport every call uses unless it says otherwise: `http`, `ws`, or the name of one of
     * `dispatchers`. Calls fail rather than switch to another transport if this one can't carry
     * them.
     *
     * Leave it unset to let the app definition decide: each call uses the first of the server's
     * transports, in the order it lists them, that this client can use and that carries the call's
     * kind. Without an app definition, calls use `http`, or `ws` if only `wsUrl` is set.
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
     * How long the built-in transports keep a connection open with no calls in progress: the
     * WebSocket, and the HTTP logical connection that input and bidirectional streams use. The next
     * call opens a new one. Defaults to 60 seconds. `null` keeps connections open until
     * {@link ArriClientContext.close}. Custom dispatchers take their own option.
     *
     * Output streams count as calls in progress, so a client that keeps one open always has its
     * connection.
     */
    idleTimeoutMs?: number | null;
    /**
     * Custom dispatchers. One with the same `transport` name as a built-in one replaces it. A
     * generated client's `transports` holds the app definition's settings for each transport.
     */
    dispatchers?: RpcDispatcher[];
    /**
     * Called with every error a call fails with, before the call reports it. Not called when you
     * cancel a call yourself, or for a lost connection an output stream reconnects after.
     */
    onError?: (error: ArriClientError) => void;
    /**
     * Reconnect output streams that lose their connection (`CONNECTION_ERROR`) or that the server
     * can't continue for now (`UNAVAILABLE`, e.g. while restarting). The stream is called again with
     * the id of the last item received, and headers are resolved again, so a `headers` function can
     * supply fresh credentials. Input and bidirectional streams never reconnect, since the input
     * already sent can't be replayed. Defaults to true.
     */
    autoReconnect?: boolean;
    /**
     * Fail unary calls and input streams that haven't finished after this many milliseconds with
     * `TIMEOUT`. The call is cancelled, so the server stops working on it. A call's own `timeoutMs`
     * overrides this. Output and bidirectional streams have no timeout: they stay open for as long as
     * the server keeps them open, and heartbeats detect lost connections. Defaults to no timeout.
     */
    timeoutMs?: number;
}

/**
 * Options every kind of call takes
 */
export interface CommonCallOptions {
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

/**
 * Options for unary calls and input streams
 */
export interface CallOptions extends CommonCallOptions {
    /**
     * Fail the call with `TIMEOUT` if it hasn't finished after this many milliseconds, cancelling it.
     * Overrides the client's `timeoutMs`. `0` turns the client's timeout off for this call. For an
     * input stream the time runs until its result arrives.
     */
    timeoutMs?: number;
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
     * The server started the stream. Output streams call it again each time they reconnect.
     */
    onOpen?: () => void;
    /**
     * The stream is over, for any reason. Called once.
     */
    onClose?: () => void;
}

export interface OutStreamOptions<TOut>
    extends CommonCallOptions, StreamHooks<TOut> {
    /**
     * Resume a stream after this item
     */
    lastMsgId?: string;
    /**
     * Overrides the client's `autoReconnect` for this stream
     */
    autoReconnect?: boolean;
}

export type DuplexStreamOptions<TOut> = CommonCallOptions & StreamHooks<TOut>;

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
 * The app definition's `transports`: the server's transports in its order of preference, with
 * settings for each one's dispatcher. Generated clients include it.
 */
export interface TransportDefinitions {
    http?: TransportDefinition & { prefix?: string };
    ws?: TransportDefinition & { path?: string };
    [transport: string]: TransportDefinition | undefined;
}

export interface ArriClientContextOptions {
    /**
     * Sent as `client-version`
     */
    clientVersion?: string;
    /**
     * From the app definition. It decides which transport each call uses by default (see
     * {@link ArriClientConfig.transport}), and the built-in dispatchers read their entries. Only the
     * built-in transports listed here are used: a call on one the server doesn't list fails without
     * connecting. Without it (e.g. a hand-written client) any built-in transport is used. Custom
     * `dispatchers` are always used.
     */
    transports?: TransportDefinitions;
}

/**
 * Holds what a generated client and its services share: configuration and connections. Calls are
 * made through it.
 */
export class ArriClientContext {
    private readonly config: ArriClientConfig;
    private readonly dispatchers = new Map<string, RpcDispatcher>();

    readonly clientVersion: string | undefined;
    readonly transports: TransportDefinitions;
    /** Whether {@link transports} came from an app definition, and so limits the built-in transports */
    private readonly hasTransportDefinitions: boolean;

    constructor(
        config: ArriClientConfig = {},
        options: ArriClientContextOptions = {},
    ) {
        this.config = config;
        this.clientVersion = options.clientVersion;
        this.transports = options.transports ?? {};
        this.hasTransportDefinitions = options.transports !== undefined;
        for (const dispatcher of config.dispatchers ?? []) {
            this.dispatchers.set(dispatcher.transport, dispatcher);
        }
    }

    /**
     * The transport a call of `kind` uses: see {@link ArriClientConfig.transport}. Throws if no
     * transport can carry it.
     */
    chooseTransport(
        kind: RpcKind,
        rpcName: string,
        requested?: string,
    ): string {
        const explicit = requested ?? this.config.transport;
        if (explicit !== undefined) {
            if (!this.carries(explicit, kind)) {
                throw this.unsupportedKind(rpcName, explicit, kind);
            }
            return explicit;
        }
        if (!this.hasTransportDefinitions) return this.fallbackTransport();
        const usable = Object.keys(this.transports).filter((t) =>
            this.canUse(t),
        );
        const chosen = usable.find((t) => this.carries(t, kind));
        if (chosen) return chosen;
        if (usable[0] === undefined) throw this.noUsableTransport();
        throw this.unsupportedKind(rpcName, usable[0], kind);
    }

    /**
     * The dispatcher for a transport, created when first needed. Defaults to the transport calls
     * use when they don't say: {@link ArriClientConfig.transport}, or else the first of the app
     * definition's transports that this client can use.
     */
    getDispatcher(transport?: string): RpcDispatcher {
        transport ??= this.config.transport ?? this.firstUsableTransport();
        const existing = this.dispatchers.get(transport);
        if (existing) return existing;
        if (
            this.hasTransportDefinitions &&
            (transport === 'http' || transport === 'ws') &&
            !(transport in this.transports)
        ) {
            const offered = Object.keys(this.transports);
            throw new ArriClientError('UNIMPLEMENTED', {
                message: `The server doesn't offer the "${transport}" transport. Its app definition lists ${
                    offered.length
                        ? offered.map((t) => `"${t}"`).join(', ')
                        : 'none'
                }.`,
            });
        }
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
                    idleTimeoutMs: this.config.idleTimeoutMs,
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
                    idleTimeoutMs: this.config.idleTimeoutMs,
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
     * Whether the server serves `kind` over `transport`, as far as the definition says. Transports
     * it doesn't list, and every transport when there's no definition, aren't restricted here:
     * {@link getDispatcher} decides whether they can be used at all.
     */
    private carries(transport: string, kind: RpcKind): boolean {
        const entry = this.transports[transport];
        if (!entry) return true;
        // an entry without supportedKinds isn't valid. Assume nothing rather than everything
        return entry.supportedKinds?.includes(kind) ?? false;
    }

    /** Whether this client has, or can create, a dispatcher for `transport` */
    private canUse(transport: string): boolean {
        if (this.dispatchers.has(transport)) return true;
        if (transport === 'http') return this.config.baseUrl !== undefined;
        if (transport === 'ws') {
            return (
                this.config.wsUrl !== undefined ||
                this.config.baseUrl !== undefined
            );
        }
        return false;
    }

    private firstUsableTransport(): string {
        if (!this.hasTransportDefinitions) return this.fallbackTransport();
        const usable = Object.keys(this.transports).find((t) => this.canUse(t));
        if (usable === undefined) throw this.noUsableTransport();
        return usable;
    }

    /** Without an app definition there's no order to go by */
    private fallbackTransport(): string {
        return this.config.baseUrl === undefined &&
            this.config.wsUrl !== undefined
            ? 'ws'
            : 'http';
    }

    private unsupportedKind(
        rpcName: string,
        transport: string,
        kind: RpcKind,
    ): ArriClientError {
        return new ArriClientError(
            'UNIMPLEMENTED',
            unsupportedKindError(rpcName, {
                transport,
                kind,
                availableTransports: Object.keys(this.transports).filter((t) =>
                    this.carries(t, kind),
                ),
            }),
        );
    }

    private noUsableTransport(): Error {
        const offered = Object.keys(this.transports);
        return new Error(
            offered.length
                ? `This client can't use any of the server's transports (${offered.map((t) => `"${t}"`).join(', ')}). Set baseUrl, or pass a dispatcher for one of them in the dispatchers option.`
                : "The server's app definition lists no transports",
        );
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
            const call = deferredCall(
                this.dispatch(
                    'unary',
                    codec,
                    options,
                    codec.encodeInput(input),
                ),
            );
            return decode(
                codec,
                await withTimeout(result(call), this.timeoutFor(options), call),
            );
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
        const body = codec.encodeInput(input);
        return new StreamReader({
            start: (lastMsgId) =>
                deferredCall(
                    this.dispatch(
                        'out_stream',
                        codec,
                        {
                            ...options,
                            lastMsgId: lastMsgId ?? options.lastMsgId,
                        },
                        body,
                    ),
                ),
            codec,
            hooks: options,
            onClientError: this.config.onError,
            autoReconnect:
                options.autoReconnect ?? this.config.autoReconnect ?? true,
        });
    }

    inStream<TIn, TOut>(
        codec: ProcedureCodec<TIn, TOut>,
        options?: CallOptions,
    ): InputStreamCall<TIn, TOut> {
        const call = deferredCall(this.dispatch('in_stream', codec, options));
        // The dispatcher only knows the call was cancelled. send() rejects with TIMEOUT, like result
        let timeoutError: ArriClientError | undefined;
        const output = withTimeout(
            result(call),
            this.timeoutFor(options),
            call,
            (error) => (timeoutError = error),
        ).then(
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
            send: (item) =>
                call.send(encodeItem(codec, item)).catch((err: unknown) => {
                    throw timeoutError ?? toClientError(err);
                }),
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
        const reader = new StreamReader({
            start: () => call,
            codec,
            hooks: options,
            onClientError: this.config.onError,
            autoReconnect: false,
        });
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

    private timeoutFor(options: CallOptions | undefined): number | undefined {
        return options?.timeoutMs ?? this.config.timeoutMs;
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
        let dispatcher: RpcDispatcher;
        try {
            dispatcher = this.getDispatcher(
                this.chooseTransport(kind, codec.rpcName, options?.transport),
            );
        } catch (err) {
            // fails like any other call, whichever kind it is
            return failedCall(toClientError(err));
        }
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

interface StreamReaderOptions<TOut> {
    /** Dispatches the call. Called again for each reconnect. */
    start: (lastMsgId: string | undefined) => DispatchedCall;
    codec: ProcedureCodec<any, TOut>;
    hooks: StreamHooks<TOut> & { signal?: AbortSignal };
    onClientError: ((error: ArriClientError) => void) | undefined;
    autoReconnect: boolean;
}

/** Errors an output stream reconnects after */
const RECONNECT_ERROR_CODES: ReadonlySet<string> = new Set([
    'CONNECTION_ERROR',
    'UNAVAILABLE',
]);
const RECONNECT_INITIAL_DELAY_MS = 100;
const RECONNECT_MAX_DELAY_MS = 5_000;

/**
 * How long to wait before reconnect attempt `attempt` (1 for the first). Doubles each time, with
 * jitter so clients that lost the same server don't all come back at once.
 */
function reconnectDelayMs(attempt: number): number {
    const delay = Math.min(
        RECONNECT_INITIAL_DELAY_MS * 2 ** (attempt - 1),
        RECONNECT_MAX_DELAY_MS,
    );
    return delay / 2 + (Math.random() * delay) / 2;
}

/**
 * Reads a stream's outputs, in pull or push mode, reconnecting when allowed
 */
class StreamReader<TOut> implements OutputStream<TOut> {
    lastMsgId: string | undefined;
    private call: DispatchedCall;
    private isConsumed = false;
    private isCancelledLocally = false;
    /** Ends the wait between reconnect attempts early */
    private wakeUp: (() => void) | undefined;

    constructor(private readonly options: StreamReaderOptions<TOut>) {
        this.call = options.start(undefined);
        options.hooks.signal?.addEventListener(
            'abort',
            () => {
                this.isCancelledLocally = true;
                this.wakeUp?.();
            },
            { once: true },
        );
        if (options.hooks.onMessage) void this.push(options.hooks.onMessage);
    }

    cancel(reason?: string): void {
        this.isCancelledLocally = true;
        this.call.cancel(reason);
        this.wakeUp?.();
    }

    [Symbol.asyncIterator](): AsyncIterator<TOut> {
        if (this.isConsumed) {
            throw new Error(
                this.options.hooks.onMessage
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
            if (!this.options.hooks.onError && !this.options.onClientError) {
                // eslint-disable-next-line no-console
                console.error(
                    `[arri] Unhandled error in stream "${this.options.codec.rpcName}". Pass onError to handle it.`,
                    err,
                );
            }
        }
    }

    private async *read(): AsyncGenerator<TOut> {
        const { hooks, codec } = this.options;
        let failedAttempts = 0;
        try {
            while (true) {
                try {
                    for await (const msg of this.call.responses) {
                        if (msg.type === 'STREAM_START') {
                            failedAttempts = 0;
                            hooks.onOpen?.();
                            continue;
                        }
                        if (msg.type !== 'STREAM_DATA') continue;
                        if (msg.msgId !== undefined) this.lastMsgId = msg.msgId;
                        yield decode(codec, msg.body);
                    }
                    return;
                } catch (err) {
                    const error = toClientError(err);
                    if (this.isCancelledLocally) return;
                    if (
                        !this.options.autoReconnect ||
                        !RECONNECT_ERROR_CODES.has(error.code)
                    ) {
                        throw error;
                    }
                    failedAttempts++;
                    await this.wait(reconnectDelayMs(failedAttempts));
                    if (this.isCancelledLocally) return;
                    this.call = this.options.start(this.lastMsgId);
                }
            }
        } catch (err) {
            const error = toClientError(err);
            // a decode failure ends the stream
            this.call.cancel(error.message);
            this.options.onClientError?.(error);
            hooks.onError?.(error);
            throw error;
        } finally {
            hooks.onClose?.();
        }
    }

    private wait(ms: number): Promise<void> {
        return new Promise<void>((resolve) => {
            const timer = setTimeout(done, ms);
            function done() {
                clearTimeout(timer);
                resolve();
            }
            this.wakeUp = done;
        }).finally(() => {
            this.wakeUp = undefined;
        });
    }
}

/**
 * A call that may still be waiting on async headers before it's dispatched
 */
/**
 * Rejects with `TIMEOUT` and cancels `call` if `promise` hasn't settled after `timeoutMs`. No
 * timeout unless `timeoutMs` is above 0.
 */
function withTimeout<T>(
    promise: Promise<T>,
    timeoutMs: number | undefined,
    call: DispatchedCall,
    onTimeout?: (error: ArriClientError) => void,
): Promise<T> {
    if (timeoutMs === undefined || !(timeoutMs > 0)) return promise;
    return new Promise<T>((resolve, reject) => {
        const timer = setTimeout(() => {
            const error = new ArriClientError('TIMEOUT', {
                message: `the call did not finish within ${timeoutMs}ms`,
            });
            onTimeout?.(error);
            call.cancel(`timed out after ${timeoutMs}ms`);
            reject(error);
        }, timeoutMs);
        promise.then(
            (value) => {
                clearTimeout(timer);
                resolve(value);
            },
            (err: unknown) => {
                clearTimeout(timer);
                reject(err);
            },
        );
    });
}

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
