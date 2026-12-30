import {
    ArriHeaders,
    ClientMessage,
    DEFAULT_CONTENT_TYPE,
    encodeMessage,
    isBindingHeader,
    isReservedHeader,
} from '@arrirpc/core';
import { kebabCase } from 'scule';

import {
    CallRequest,
    CallResponse,
    DispatchedCall,
    DispatcherSetup,
    isInputStream,
    isOutputStream,
    RpcDispatcher,
} from './dispatcher';
import {
    ArriClientError,
    callOverError,
    cancelledError,
    errorCodeFromHttpStatus,
    errorFromBody,
    sendAfterEndError,
    toClientError,
} from './errors';
import { readSse } from './sse';
import {
    AsyncQueue,
    HeartbeatWatchdog,
    idleTimeoutOption,
    IdleTimer,
    linkSignal,
    MISSED_HEARTBEATS_BEFORE_DEAD,
    textEncoder,
    trimTrailingSlashes,
} from './utils';

const CONNECTION_ID_HEADER = 'arri-connection-id';
const SEQUENCE_HEADER = 'arri-seq';

/** Headers HTTP manages itself. Never copied from response headers into Arri headers. */
const PROTECTED_HTTP_HEADERS: ReadonlySet<string> = new Set([
    'connection',
    'content-encoding',
    'content-length',
    'content-type',
    'expect',
    'host',
    'keep-alive',
    'last-event-id',
    'proxy-authenticate',
    'proxy-authorization',
    'proxy-connection',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
    'cache-control',
    'x-accel-buffering',
    'date',
    'vary',
]);

export interface HttpDispatcherOptions {
    /**
     * The server's origin, plus any path a proxy in front of the server adds (e.g.
     * `https://api.example.com`). Procedure paths from the app definition (`httpPath`) are relative
     * to it. Defaults to the client's `baseUrl`; required when the dispatcher is used on its own.
     */
    baseUrl?: string;
    /**
     * The server's HTTP adapter prefix. The binding's endpoints live under it
     * (`{prefix}/arri/connect`, ...), and so do procedure paths derived from the name when a call
     * has no `httpPath`. Defaults to the app definition's `transports.http.prefix`, or `""`.
     */
    prefix?: string;
    /**
     * Defaults to the global `fetch`
     */
    fetch?: typeof fetch;
    /**
     * Maps an rpc name to its path. Must match the server's. Defaults to the HTTP binding's default
     * mapping: `users.getUser` → `/users/get-user`.
     */
    getRpcPath?: (rpcName: string) => string;
    /**
     * Name of the transport, matching the server's HTTP adapter. Defaults to `http`.
     */
    name?: string;
    /**
     * How long the logical connection that split calls use stays open with no split calls in
     * progress. The dispatcher then disconnects, and the next split call opens a new one. Defaults
     * to the client's `idleTimeoutMs`, or 60 seconds. `null` keeps it until
     * {@link HttpDispatcher.close}, or until the server forgets it.
     */
    idleTimeoutMs?: number | null;
}

/**
 * The HTTP binding's default rpc path: `users.getUser` → `/users/get-user`
 */
export function defaultRpcPath(rpcName: string): string {
    return `/${rpcName
        .split('.')
        .map((part) => kebabCase(part).replace(/[^A-Za-z0-9\-_~]/g, ''))
        .join('/')}`;
}

/**
 * Sends calls over HTTP as described in the HTTP binding spec.
 *
 * - Unary calls and output streams are a single `POST`. Output streams arrive as Server-Sent Events.
 * - Input and bidirectional streams are split calls on a logical connection, which this dispatcher
 *   opens when it first needs one, closes once it has had no split calls for `idleTimeoutMs`, and
 *   reopens if it expires.
 */
export class HttpDispatcher implements RpcDispatcher {
    readonly transport: string;
    private readonly options: HttpDispatcherOptions;
    /** From the options, or else from {@link setup} */
    private baseUrl: string | undefined;
    private prefix: string;
    private isSetUp = false;
    private readonly fetch: typeof fetch;
    private readonly getRpcPath: (rpcName: string) => string;
    private readonly activeCalls = new Set<{ cancel(reason?: string): void }>();
    private logicalConnection: Promise<string> | undefined;
    /**
     * The custom headers of the request that opened {@link logicalConnection}. Sent again when
     * disconnecting, since servers may bind a logical connection to whoever opened it.
     */
    private logicalConnectionHeaders: [string, string][] = [];
    /** Never reused, as split calls require */
    private nextReqId = 1;
    private splitCallsInProgress = 0;
    private idleTimer: IdleTimer;

    constructor(options: HttpDispatcherOptions = {}) {
        this.options = options;
        this.transport = options.name ?? 'http';
        this.baseUrl =
            options.baseUrl === undefined
                ? undefined
                : trimTrailingSlashes(options.baseUrl);
        this.prefix = trimTrailingSlashes(options.prefix ?? '');
        this.fetch = options.fetch ?? ((...args) => fetch(...args));
        this.getRpcPath = options.getRpcPath ?? defaultRpcPath;
        this.idleTimer = this.createIdleTimer(options.idleTimeoutMs);
    }

    setup({ entry, baseUrl, idleTimeoutMs }: DispatcherSetup): void {
        const base = this.options.baseUrl ?? baseUrl;
        if (base === undefined) {
            throw new Error(`The ${this.transport} transport needs a baseUrl`);
        }
        const entryPrefix = entry?.['prefix'];
        const resolvedBase = trimTrailingSlashes(base);
        const prefix = trimTrailingSlashes(
            this.options.prefix ??
                (typeof entryPrefix === 'string' ? entryPrefix : ''),
        );
        if (this.isSetUp) {
            if (resolvedBase !== this.baseUrl || prefix !== this.prefix) {
                throw new Error(
                    `This ${this.transport} dispatcher is already set up for ${this.baseUrl}${this.prefix}, so it can't also be used for ${resolvedBase}${prefix}. Give each client its own dispatcher.`,
                );
            }
            return;
        }
        this.isSetUp = true;
        this.baseUrl = resolvedBase;
        this.prefix = prefix;
        if (this.options.idleTimeoutMs === undefined) {
            this.idleTimer.stop();
            this.idleTimer = this.createIdleTimer(idleTimeoutMs);
        }
    }

    private createIdleTimer(idleTimeoutMs: number | null | undefined) {
        return new IdleTimer(
            idleTimeoutOption(idleTimeoutMs),
            () => void this.disconnect(),
        );
    }

    dispatch(request: CallRequest): DispatchedCall {
        if (this.baseUrl === undefined) {
            throw new Error(
                `The ${this.transport} transport needs a baseUrl. Pass one, or pass the dispatcher to a client that has one.`,
            );
        }
        return isInputStream(request.kind)
            ? this.dispatchSplitCall(request)
            : this.dispatchSingleCall(request);
    }

    async close(): Promise<void> {
        for (const call of [...this.activeCalls]) {
            call.cancel('dispatcher closed');
        }
        this.idleTimer.stop();
        await this.disconnect();
    }

    /**
     * Ends the logical connection, if there is one. The next split call opens a new one.
     */
    private async disconnect(): Promise<void> {
        const connection = this.logicalConnection;
        const openedWith = this.logicalConnectionHeaders;
        this.logicalConnection = undefined;
        if (!connection) return;
        try {
            const connectionId = await connection;
            const headers = new Headers(openedWith);
            headers.set(CONNECTION_ID_HEADER, connectionId);
            await this.fetch(this.bindingUrl('/arri/disconnect'), {
                method: 'POST',
                headers,
            });
        } catch {
            // the server forgets idle connections anyway
        }
    }

    /**
     * Unary calls and output streams: one request carries the call
     */
    private dispatchSingleCall(request: CallRequest): DispatchedCall {
        const controller = new AbortController();
        const queue = new AsyncQueue<CallResponse>(() =>
            call.cancel('stopped reading the response'),
        );
        const call = {
            cancel: (reason?: string) => {
                if (!queue.isOpen) return;
                queue.fail(cancelledError(reason));
                controller.abort();
                this.activeCalls.delete(call);
            },
        };
        this.activeCalls.add(call);
        linkSignal(controller, request.signal, () =>
            call.cancel('signal aborted'),
        );
        const headers = this.callHeaders(request);
        if (request.body && request.body.byteLength > 0) {
            headers.set(
                'content-type',
                request.contentType ?? DEFAULT_CONTENT_TYPE,
            );
        }
        void this.fetch(this.rpcUrl(request), {
            method: 'POST',
            headers,
            body: asBody(request.body),
            signal: controller.signal,
        })
            .then((response) =>
                this.readResponse(request, response, queue, () =>
                    controller.abort(),
                ),
            )
            .catch((err) => queue.fail(toClientError(err)))
            .finally(() => this.activeCalls.delete(call));
        return {
            responses: queue,
            send: () => Promise.reject(notAnInputStream(request.rpcName)),
            end: () => Promise.reject(notAnInputStream(request.rpcName)),
            cancel: call.cancel,
        };
    }

    /**
     * Input and bidirectional streams: the call is started by one request, which receives the output,
     * and its input is sent as separate requests on a logical connection.
     */
    private dispatchSplitCall(request: CallRequest): DispatchedCall {
        const controller = new AbortController();
        const queue = new AsyncQueue<CallResponse>(() =>
            call.cancel('stopped reading the response'),
        );
        const reqId = String(this.nextReqId++);
        const contentType = request.contentType ?? DEFAULT_CONTENT_TYPE;
        // STREAM_START is always 0
        let nextSeq = 1;
        let isEnded = false;
        let connectionId: string | undefined;

        const sendMessage = async (msg: ClientMessage, seq?: number) => {
            const headers = this.callHeaders(request);
            headers.set(CONNECTION_ID_HEADER, connectionId!);
            if (seq !== undefined) headers.set(SEQUENCE_HEADER, String(seq));
            const response = await this.fetch(
                this.bindingUrl('/arri/messages'),
                {
                    method: 'POST',
                    headers,
                    body: asBody(encodeMessage(msg)),
                },
            );
            if (response.status !== 204) throw await readError(response);
        };

        let isDone = false;
        /** The call is over, however it ended */
        const done = () => {
            if (isDone) return;
            isDone = true;
            this.activeCalls.delete(call);
            this.splitCallsInProgress--;
            if (this.splitCallsInProgress === 0) this.idleTimer.start();
        };
        const call = {
            cancel: (reason?: string) => {
                if (!queue.isOpen) return;
                queue.fail(cancelledError(reason));
                controller.abort();
                done();
                if (connectionId) {
                    void sendMessage({ type: 'CANCEL', reqId, reason }).catch(
                        () => {},
                    );
                }
            },
        };
        this.activeCalls.add(call);
        this.splitCallsInProgress++;
        this.idleTimer.stop();
        linkSignal(controller, request.signal, () =>
            call.cancel('signal aborted'),
        );

        /**
         * Starts the call and sends STREAM_START. Resolves once the server has accepted STREAM_START,
         * which also proves the logical connection is alive. If it expired, nothing has run yet, so
         * the call is started again on a new connection.
         */
        const start = async (isRetry = false): Promise<void> => {
            const connection = this.connect(request);
            connectionId = await connection;
            const headers = this.callHeaders(request);
            headers.set(CONNECTION_ID_HEADER, connectionId);
            headers.set('req-id', reqId);
            const attempt = new AbortController();
            linkSignal(attempt, controller.signal, () => attempt.abort());
            const output = this.fetch(this.rpcUrl(request), {
                method: 'POST',
                headers,
                signal: attempt.signal,
            });
            // don't wait for the output request: its response may not come until the call ends
            output.catch(() => {});
            try {
                await sendMessage(
                    {
                        type: 'STREAM_START',
                        reqId,
                        contentType,
                        headers: new ArriHeaders(),
                    },
                    0,
                );
            } catch (err) {
                if (
                    !isRetry &&
                    err instanceof ArriClientError &&
                    err.type === 'UNKNOWN_CONNECTION'
                ) {
                    attempt.abort();
                    if (this.logicalConnection === connection) {
                        this.logicalConnection = undefined;
                    }
                    return start(true);
                }
                if (
                    err instanceof ArriClientError &&
                    err.code === 'NOT_FOUND'
                ) {
                    // The call ended before it got its input, e.g. middleware rejected it. The output
                    // request has the reason, and it is already complete.
                    await output
                        .then((response) =>
                            this.readResponse(request, response, queue, () =>
                                attempt.abort(),
                            ),
                        )
                        .catch((outputErr) =>
                            queue.fail(toClientError(outputErr)),
                        );
                }
                attempt.abort();
                throw err;
            }
            void output
                .then((response) =>
                    this.readResponse(request, response, queue, () =>
                        attempt.abort(),
                    ),
                )
                .catch((err) => queue.fail(toClientError(err)))
                .finally(done);
        };
        const started = start();
        started.catch((err) => {
            queue.fail(toClientError(err));
            done();
        });

        // Sequence numbers are assigned in the order send() is called. The requests themselves go out
        // concurrently once the call has started, and the server puts them back in order.
        const enqueue = (msg: ClientMessage): Promise<void> => {
            const seq = nextSeq++;
            return started.then(
                () => {
                    if (!queue.isOpen) throw callOverError(queue);
                    return sendMessage(msg, seq).catch((err: unknown) => {
                        throw toClientError(err);
                    });
                },
                // the call failed to start, so the queue has the reason
                () => {
                    throw callOverError(queue);
                },
            );
        };

        return {
            responses: queue,
            send: (body) => {
                if (isEnded) return Promise.reject(sendAfterEndError());
                return enqueue({ type: 'STREAM_DATA', reqId, body });
            },
            end: () => {
                if (isEnded) return Promise.resolve();
                isEnded = true;
                return enqueue({ type: 'STREAM_END', reqId });
            },
            cancel: call.cancel,
        };
    }

    private connect(request: CallRequest): Promise<string> {
        this.logicalConnection ??= (async () => {
            this.logicalConnectionHeaders = [...(request.headers ?? [])];
            const response = await this.fetch(
                this.bindingUrl('/arri/connect'),
                {
                    method: 'POST',
                    headers: this.callHeaders(request),
                },
            );
            if (!response.ok) throw await readError(response);
            const body = (await response.json()) as { connectionId?: unknown };
            if (typeof body.connectionId !== 'string') {
                throw new ArriClientError('INVALID_RESPONSE', {
                    message: 'connect response has no connectionId',
                });
            }
            return body.connectionId;
        })();
        const connection = this.logicalConnection;
        connection.catch(() => {
            if (this.logicalConnection === connection) {
                this.logicalConnection = undefined;
            }
        });
        return connection;
    }

    /**
     * Turns the response that carries a call's output into messages
     */
    private async readResponse(
        request: CallRequest,
        response: Response,
        queue: AsyncQueue<CallResponse>,
        /** Abort the request, e.g. because it has gone silent */
        abort: () => void,
    ): Promise<void> {
        if (!response.ok) return queue.fail(await readError(response));
        const contentType = response.headers.get('content-type') ?? '';
        const isEventStream = mediaType(contentType) === 'text/event-stream';
        if (!isOutputStream(request.kind)) {
            if (isEventStream) {
                return queue.fail(
                    new ArriClientError('INVALID_RESPONSE', {
                        message: `expected a single response for "${request.rpcName}" but got an event stream`,
                    }),
                );
            }
            const body = new Uint8Array(await response.arrayBuffer());
            queue.push({
                type: 'OK',
                reqId: '',
                contentType: contentType || undefined,
                headers: toArriHeaders(response.headers),
                body: body.byteLength > 0 ? body : undefined,
            });
            return queue.end();
        }
        if (!isEventStream || !response.body) {
            return queue.fail(
                new ArriClientError('INVALID_RESPONSE', {
                    message: `expected an event stream for "${request.rpcName}" but got "${contentType}"`,
                    httpStatus: response.status,
                }),
            );
        }
        queue.push({
            type: 'STREAM_START',
            reqId: '',
            headers: toArriHeaders(response.headers),
        });
        const watchdog = new HeartbeatWatchdog((silentForMs) => {
            queue.fail(
                new ArriClientError('CONNECTION_ERROR', {
                    message: `nothing received for ${silentForMs}ms, more than ${MISSED_HEARTBEATS_BEFORE_DEAD} heartbeat intervals`,
                }),
            );
            abort();
        });
        watchdog.start(Number(response.headers.get('heartbeat-interval')));
        try {
            await this.readEvents(response.body, queue, watchdog);
        } finally {
            watchdog.stop();
        }
    }

    private async readEvents(
        body: ReadableStream<Uint8Array>,
        queue: AsyncQueue<CallResponse>,
        watchdog: HeartbeatWatchdog,
    ): Promise<void> {
        for await (const event of readSse(body)) {
            if (!queue.isOpen) return;
            watchdog.touch();
            switch (event.event) {
                case undefined:
                case '':
                case 'message':
                    queue.push({
                        type: 'STREAM_DATA',
                        reqId: '',
                        msgId: event.id,
                        body: textEncoder.encode(event.data),
                    });
                    break;
                case 'STREAM_END':
                    return queue.end();
                case 'ERROR':
                    return queue.fail(
                        errorFromBody(event.data) ??
                            new ArriClientError('INVALID_RESPONSE', {
                                message: 'received an invalid ERROR event',
                                responseBody: event.data,
                            }),
                    );
                case 'HEARTBEAT':
                    break;
            }
        }
        queue.fail(
            new ArriClientError('CONNECTION_ERROR', {
                message: 'the stream ended before STREAM_END',
            }),
        );
    }

    private callHeaders(request: CallRequest): Headers {
        const headers = new Headers();
        for (const [key, value] of request.headers ?? []) {
            headers.set(key, value);
        }
        if (request.clientVersion) {
            headers.set('client-version', request.clientVersion);
        }
        if (request.lastMsgId) headers.set('last-event-id', request.lastMsgId);
        const accept = request.accept ?? request.contentType;
        if (isOutputStream(request.kind)) {
            headers.set(
                'accept',
                accept ? `text/event-stream, ${accept}` : 'text/event-stream',
            );
        } else if (accept) {
            headers.set('accept', accept);
        }
        return headers;
    }

    private rpcUrl(request: CallRequest) {
        return this.url(
            request.httpPath ??
                `${this.prefix}${this.getRpcPath(request.rpcName)}`,
        );
    }

    /** One of the binding's own endpoints, e.g. `/arri/connect` */
    private bindingUrl(path: string) {
        return this.url(`${this.prefix}${path}`);
    }

    private url(path: string) {
        return `${this.baseUrl}${path}`;
    }
}

async function readError(response: Response): Promise<ArriClientError> {
    const text = await response.text().catch(() => '');
    return (
        errorFromBody(text, response.status) ??
        new ArriClientError(errorCodeFromHttpStatus(response.status), {
            message: `${response.status} ${response.statusText}`.trim(),
            httpStatus: response.status,
            responseBody: text,
        })
    );
}

function toArriHeaders(headers: Headers): ArriHeaders {
    const result = new ArriHeaders();
    for (const [key, value] of headers) {
        if (
            PROTECTED_HTTP_HEADERS.has(key) ||
            isReservedHeader(key) ||
            isBindingHeader(key)
        ) {
            continue;
        }
        try {
            result.append(key, value);
        } catch {
            // not representable as an Arri header
        }
    }
    return result;
}

function mediaType(contentType: string) {
    return (contentType.split(';')[0] ?? '').trim().toLowerCase();
}

/**
 * `fetch` accepts any `Uint8Array`, but TypeScript's DOM types only accept ones backed by an
 * `ArrayBuffer`
 */
function asBody(body: Uint8Array | undefined): BodyInit | undefined {
    return body && body.byteLength > 0
        ? (body as Uint8Array<ArrayBuffer>)
        : undefined;
}

function notAnInputStream(rpcName: string) {
    return new Error(`"${rpcName}" does not take a stream of inputs`);
}
