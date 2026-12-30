import {
    ArriHeaders,
    ClientMessage,
    DEFAULT_CONTENT_TYPE,
    encodeMessage,
    parseServerMessage,
    PROTOCOL_VERSION,
    ServerMessage,
} from '@arrirpc/core';

import {
    CallRequest,
    CallResponse,
    DispatchedCall,
    DispatcherSetup,
    isInputStream,
    RpcDispatcher,
} from './dispatcher';
import {
    ArriClientError,
    callOverError,
    cancelledError,
    errorFromBody,
    sendAfterEndError,
} from './errors';
import {
    AsyncQueue,
    HeartbeatWatchdog,
    idleTimeoutOption,
    IdleTimer,
    linkSignal,
    MISSED_HEARTBEATS_BEFORE_DEAD,
    trimTrailingSlashes,
} from './utils';

/**
 * The WebSocket subprotocol for this protocol version. See the WebSocket binding spec.
 */
export const WEBSOCKET_SUBPROTOCOL = `arrirpc.${PROTOCOL_VERSION}`;

/**
 * Where servers accept WebSocket upgrades unless the app definition says otherwise
 */
export const DEFAULT_WEBSOCKET_PATH = '/arri/ws';

export interface WsDispatcherOptions {
    /**
     * The full URL of the server's WebSocket endpoint, e.g. `wss://api.example.com/arri/ws`.
     * Defaults to the client's `baseUrl` with a `ws://` or `wss://` scheme, plus the app
     * definition's `transports.ws.path` (`/arri/ws` if it has none). Required when the dispatcher
     * is used on its own.
     */
    url?: string;
    /**
     * Defaults to the global `WebSocket`
     */
    WebSocket?: typeof WebSocket;
    /**
     * Name of the transport, matching the server's WebSocket adapter. Defaults to `ws`.
     */
    name?: string;
    /**
     * How long the socket stays open with no calls in progress. The next call opens a new one.
     * Defaults to the client's `idleTimeoutMs`, or 60 seconds. `null` keeps it open until
     * {@link WsDispatcher.close}.
     */
    idleTimeoutMs?: number | null;
}

interface WsCall {
    readonly queue: AsyncQueue<CallResponse>;
    cancel(reason?: string): void;
}

/**
 * One WebSocket and the calls on it
 */
class Socket {
    readonly calls = new Map<string, WsCall>();
    readonly opened: Promise<void>;
    isGoingAway = false;
    isClosed = false;
    private nextReqId = 1;
    /**
     * A connection-level ERROR that was the last message received. If the socket closes right after
     * one, the server rejected the connection, and its calls fail with that error.
     */
    private rejection: ArriClientError | undefined;
    private readonly ws: WebSocket;
    private readonly watchdog = new HeartbeatWatchdog((silentForMs) =>
        this.close(
            1000,
            `nothing received for ${silentForMs}ms, more than ${MISSED_HEARTBEATS_BEFORE_DEAD} heartbeat intervals`,
        ),
    );

    private readonly idleTimer: IdleTimer;

    constructor(
        url: string,
        WebSocketImpl: typeof WebSocket,
        idleTimeoutMs: number | null,
        private readonly onClosed: (socket: Socket) => void,
    ) {
        this.idleTimer = new IdleTimer(idleTimeoutMs, (idleForMs) =>
            this.close(1000, `no calls for ${idleForMs}ms`),
        );
        this.ws = new WebSocketImpl(url, [WEBSOCKET_SUBPROTOCOL]);
        this.ws.binaryType = 'arraybuffer';
        this.opened = new Promise((resolve, reject) => {
            this.ws.addEventListener('open', () => resolve(), { once: true });
            this.ws.addEventListener(
                'close',
                (event) =>
                    reject(
                        new ArriClientError('CONNECTION_ERROR', {
                            message: `WebSocket closed before it opened (code ${event.code})`,
                            data: {
                                closeCode: event.code,
                                closeReason: event.reason,
                            },
                        }),
                    ),
                { once: true },
            );
        });
        this.opened.catch(() => {});
        this.ws.addEventListener('message', (event) =>
            this.handleMessage(event.data),
        );
        this.ws.addEventListener('close', (event) => {
            const reason = event.reason ? `: ${event.reason}` : '';
            this.handleClosed(
                this.rejection ??
                    new ArriClientError('CONNECTION_ERROR', {
                        message: `WebSocket closed (code ${event.code})${reason}`,
                        data: {
                            closeCode: event.code,
                            closeReason: event.reason,
                        },
                    }),
            );
        });
    }

    get isUsable() {
        return !this.isClosed && !this.isGoingAway;
    }

    allocateReqId(): string {
        return String(this.nextReqId++);
    }

    /** A call has started on this socket */
    track(reqId: string, call: WsCall) {
        this.calls.set(reqId, call);
        this.idleTimer.stop();
    }

    /**
     * Sends once the socket is open. Messages are sent in the order this is called.
     */
    async send(msg: ClientMessage): Promise<void> {
        await this.opened;
        if (this.isClosed) {
            throw new ArriClientError('CONNECTION_ERROR', {
                message: 'WebSocket is closed',
            });
        }
        this.ws.send(encodeMessage(msg) as Uint8Array<ArrayBuffer>);
    }

    /**
     * The call is over. Closes the socket if it's draining after a GOAWAY, and otherwise starts the
     * idle timeout once no calls are left.
     */
    release(reqId: string) {
        if (!this.calls.delete(reqId) || this.calls.size > 0) return;
        if (this.isGoingAway) this.close();
        else this.idleTimer.start();
    }

    close(code = 1000, reason = 'client closed the connection') {
        if (this.isClosed) return;
        this.ws.close(code, reason);
        this.handleClosed(
            new ArriClientError('CONNECTION_ERROR', { message: reason }),
        );
    }

    private handleClosed(error: ArriClientError) {
        if (this.isClosed) return;
        this.isClosed = true;
        this.watchdog.stop();
        this.idleTimer.stop();
        for (const call of this.calls.values()) call.queue.fail(error);
        this.calls.clear();
        this.onClosed(this);
    }

    private handleMessage(data: unknown) {
        this.watchdog.touch();
        const bytes =
            typeof data === 'string'
                ? new TextEncoder().encode(data)
                : new Uint8Array(data as ArrayBuffer);
        const parsed = parseServerMessage(bytes);
        // The server sent something unreadable. Its call (if we can tell) can't continue.
        if (!parsed.ok) {
            const reqId = parsed.error.reqId;
            if (reqId) {
                this.finish(
                    reqId,
                    new ArriClientError('INVALID_RESPONSE', {
                        message: parsed.error.message,
                    }),
                );
            }
            return;
        }
        const msg = parsed.value;
        this.rejection =
            msg.type === 'ERROR' && msg.reqId === undefined
                ? (errorFromBody(msg.body) ??
                  new ArriClientError('INVALID_RESPONSE', {
                      message: 'received an invalid ERROR message',
                  }))
                : undefined;
        this.route(msg);
    }

    private route(msg: ServerMessage) {
        switch (msg.type) {
            case 'GOAWAY':
                this.isGoingAway = true;
                if (this.calls.size === 0) this.close();
                return;
            case 'CONNECTION_START':
                if (msg.heartbeatInterval !== undefined) {
                    this.watchdog.start(msg.heartbeatInterval);
                }
                return;
            case 'HEARTBEAT':
                return;
            case 'ERROR': {
                // Without a req-id it's about the connection, not a call. If the socket closes next,
                // it's why (see `rejection`)
                if (msg.reqId === undefined) return;
                const error =
                    errorFromBody(msg.body) ??
                    new ArriClientError('INVALID_RESPONSE', {
                        message: 'received an invalid ERROR message',
                    });
                return this.finish(msg.reqId, error);
            }
            case 'OK': {
                const call = this.calls.get(msg.reqId);
                call?.queue.push(msg);
                return this.finish(msg.reqId);
            }
            case 'STREAM_START':
            case 'STREAM_DATA':
                this.calls.get(msg.reqId)?.queue.push(msg);
                return;
            case 'STREAM_END':
                return this.finish(msg.reqId);
            default:
                msg satisfies never;
        }
    }

    private finish(reqId: string, error?: ArriClientError) {
        const call = this.calls.get(reqId);
        if (!call) return;
        if (error) call.queue.fail(error);
        else call.queue.end();
        this.release(reqId);
    }
}

/**
 * Sends calls over WebSockets as described in the WebSocket binding spec. Every call shares one
 * socket, opened on the first call and closed once it has had no calls for `idleTimeoutMs`. After
 * a GOAWAY, new calls open a new socket while calls in progress finish on the old one.
 *
 * Browsers can't set headers on a WebSocket handshake, so custom headers are sent with each call's
 * INVOCATION instead.
 */
export class WsDispatcher implements RpcDispatcher {
    readonly transport: string;
    private readonly options: WsDispatcherOptions;
    /** From the options, or else from {@link setup} */
    private url: string | undefined;
    private isSetUp = false;
    private readonly WebSocketImpl: typeof WebSocket;
    private idleTimeoutMs: number | null;
    private current: Socket | undefined;
    private readonly sockets = new Set<Socket>();

    constructor(options: WsDispatcherOptions = {}) {
        this.options = options;
        this.transport = options.name ?? 'ws';
        this.url = options.url;
        this.idleTimeoutMs = idleTimeoutOption(options.idleTimeoutMs);
        const impl = options.WebSocket ?? globalThis.WebSocket;
        if (!impl) {
            throw new Error(
                'No WebSocket implementation found. Pass one with the WebSocket option.',
            );
        }
        this.WebSocketImpl = impl;
    }

    setup({ entry, baseUrl, idleTimeoutMs }: DispatcherSetup): void {
        const entryPath = entry?.['path'];
        const url =
            this.options.url ??
            (baseUrl === undefined
                ? undefined
                : `${trimTrailingSlashes(baseUrl).replace(/^http(s?):\/\//i, 'ws$1://')}${
                      typeof entryPath === 'string'
                          ? entryPath
                          : DEFAULT_WEBSOCKET_PATH
                  }`);
        if (url === undefined) {
            throw new Error(
                `The ${this.transport} transport needs a url, or a baseUrl to derive it from`,
            );
        }
        if (this.isSetUp) {
            if (url !== this.url) {
                throw new Error(
                    `This ${this.transport} dispatcher is already set up for ${this.url}, so it can't also be used for ${url}. Give each client its own dispatcher.`,
                );
            }
            return;
        }
        this.isSetUp = true;
        this.url = url;
        if (this.options.idleTimeoutMs === undefined) {
            this.idleTimeoutMs = idleTimeoutOption(idleTimeoutMs);
        }
    }

    dispatch(request: CallRequest): DispatchedCall {
        if (this.url === undefined) {
            throw new Error(
                `The ${this.transport} transport needs a url. Pass one, or pass the dispatcher to a client that has a baseUrl.`,
            );
        }
        const socket = this.socket(this.url);
        const reqId = socket.allocateReqId();
        const controller = new AbortController();
        const queue = new AsyncQueue<CallResponse>(() =>
            cancel('stopped reading the response'),
        );
        socket.track(reqId, { queue, cancel: (reason) => cancel(reason) });
        const contentType = request.contentType ?? DEFAULT_CONTENT_TYPE;
        let isEnded = false;

        const send = (msg: ClientMessage) =>
            socket.send(msg).catch((err) => {
                queue.fail(err);
                throw err;
            });
        const cancel = (reason?: string) => {
            if (!queue.isOpen) return;
            queue.fail(cancelledError(reason));
            controller.abort();
            socket.release(reqId);
            if (!socket.isClosed) {
                void socket
                    .send({ type: 'CANCEL', reqId, reason })
                    .catch(() => {});
            }
        };
        linkSignal(controller, request.signal, () => cancel('signal aborted'));

        void send({
            type: 'INVOCATION',
            rpcName: request.rpcName,
            reqId,
            contentType: request.contentType,
            accept: request.accept,
            clientVersion: request.clientVersion,
            lastMsgId: request.lastMsgId,
            headers: request.headers ?? new ArriHeaders(),
            body: isInputStream(request.kind) ? undefined : request.body,
        }).catch(() => {});
        if (isInputStream(request.kind)) {
            void send({
                type: 'STREAM_START',
                reqId,
                contentType,
                headers: new ArriHeaders(),
            }).catch(() => {});
        }

        const sendInput = (msg: ClientMessage): Promise<void> => {
            if (!isInputStream(request.kind)) {
                return Promise.reject(
                    new Error(
                        `"${request.rpcName}" does not take a stream of inputs`,
                    ),
                );
            }
            if (!queue.isOpen) return Promise.reject(callOverError(queue));
            return send(msg);
        };

        return {
            responses: queue,
            send: (body) => {
                if (isEnded) return Promise.reject(sendAfterEndError());
                return sendInput({ type: 'STREAM_DATA', reqId, body });
            },
            end: () => {
                if (isEnded) return Promise.resolve();
                isEnded = true;
                return sendInput({ type: 'STREAM_END', reqId });
            },
            cancel,
        };
    }

    close(): Promise<void> {
        for (const socket of [...this.sockets]) {
            for (const call of [...socket.calls.values()]) {
                call.cancel('dispatcher closed');
            }
            socket.close();
        }
        return Promise.resolve();
    }

    private socket(url: string): Socket {
        if (this.current?.isUsable) return this.current;
        const socket = new Socket(
            url,
            this.WebSocketImpl,
            this.idleTimeoutMs,
            (closed) => {
                this.sockets.delete(closed);
                if (this.current === closed) this.current = undefined;
            },
        );
        this.sockets.add(socket);
        this.current = socket;
        return socket;
    }
}
