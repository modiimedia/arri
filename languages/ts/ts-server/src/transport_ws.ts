import {
    encodeMessage,
    parseClientMessage,
    PROTOCOL_VERSION,
    RPC_KINDS,
} from '@arrirpc/core';
import type { WsTransportDefinition } from '@arrirpc/type-defs';
import type { Hooks, Message, Peer } from 'crossws';

import { type AllowedOrigins, isRequestOriginAllowed } from './cors';
import { ArriError } from './errors';
import { Connection, TransportAdapter, TransportHost } from './transport';
import {
    DEFAULT_HEARTBEAT_INTERVAL_MS,
    DEFAULT_MAX_BUFFERED_OUTPUT_BYTES,
    MaybePromise,
    positiveLimit,
    startHeartbeat,
    textEncoder,
} from './utils';

/** How often a backed up socket is checked for room, in milliseconds */
const DRAIN_POLL_INTERVAL_MS = 10;

/**
 * The WebSocket subprotocol for this protocol version. See the WebSocket binding spec.
 */
export const WEBSOCKET_SUBPROTOCOL = `arrirpc.${PROTOCOL_VERSION}`;

const DEFAULT_MAX_MESSAGE_BYTES = 16 * 1024 * 1024;

export const DEFAULT_WEBSOCKET_PATH = '/arri/ws';

/** RFC 6455: close reasons are limited to 123 bytes of UTF-8 */
const MAX_CLOSE_REASON_BYTES = 123;

/** RFC 6455 close codes */
const CLOSE_CODE_GOING_AWAY = 1001;
const CLOSE_CODE_POLICY_VIOLATION = 1008;
const CLOSE_CODE_INTERNAL_ERROR = 1011;

export interface WebSocketAdapterOptions {
    /**
     * Defaults to `ws`
     */
    name?: string;
    /**
     * The path that accepts upgrades, e.g. `/rpcs/arri/ws`. Upgrades to any other path are rejected
     * with a 404. Published in the app definition so clients find it. Defaults to `/arri/ws`.
     */
    path?: string;
    /**
     * Browser origins that may open a socket, in addition to the server's own. Defaults to none.
     *
     * Browsers don't apply CORS to WebSockets: any page can open one to any server, and the browser
     * sends the user's cookies with it. So the adapter checks the origin itself, and rejects upgrade
     * requests from other origins with a 403. Requests without an `Origin` header don't come from
     * browsers, so they're always accepted.
     *
     * @example
     * new WebSocketAdapter({ allowedOrigins: ['https://example.com'] })
     */
    allowedOrigins?: AllowedOrigins;
    /**
     * Runs for every upgrade request before the connection opens. Return a `Response` to reject the
     * upgrade before any socket opens.
     *
     * Browsers don't let pages see why an upgrade failed, so clients there only get a
     * `CONNECTION_ERROR`. To reject a client in a way it can report (e.g. missing credentials),
     * throw an `ArriError` from {@link onConnectionOpen} instead.
     */
    onUpgradeRequest?: (request: Request) => MaybePromise<Response | void>;
    /**
     * Runs once the connection is open, with the upgrade request that started it. Messages that
     * arrive before this resolves are held until it does, so anything set on `connection.data` here
     * is available to every call on the socket, as `call.connection.data`. Browsers only send cookies
     * and auth headers with the upgrade request, so this is where to keep them for middleware.
     *
     * Throw an `ArriError` to reject the connection (e.g. `UNAUTHENTICATED`): the client receives it
     * as a connection-level ERROR, the socket is closed with 1008, and the client fails its calls with
     * that error. Any other error is sent as `INTERNAL`, and the socket is closed with 1011.
     */
    onConnectionOpen?: (
        event: WebSocketConnectionOpenEvent,
    ) => MaybePromise<void>;
    /**
     * Messages larger than this are rejected with `MESSAGE_TOO_LARGE`. Defaults to 16 MiB.
     */
    maxMessageBytes?: number;
    /**
     * How often each socket gets a HEARTBEAT message, in milliseconds. The interval is announced in
     * the CONNECTION_START message sent when the socket opens, and clients treat a socket that has
     * been silent for two intervals as dead. These are Arri messages rather than WebSocket pings
     * because browsers answer pings without telling the page. Defaults to 20 seconds. 0 turns
     * heartbeats off.
     */
    heartbeatIntervalMs?: number;
    /**
     * How many bytes may wait to be sent on a socket. Once a socket has more than this waiting, its
     * calls stop getting their handlers' next items until half of it has been sent, so a slow
     * client slows the handlers down instead of making the server hold their output in memory. A
     * single message larger than this is still sent. Defaults to 1 MiB.
     *
     * The calls on a socket share it, so a client that reads slowly slows down all of its calls.
     * This relies on the runtime reporting how much is buffered (crossws's `peer.bufferedAmount`),
     * which Node, Bun and Deno do.
     */
    maxBufferedOutputBytes?: number;
}

export interface WebSocketConnectionOpenEvent {
    connection: Connection;
    request: Request;
}

interface OpenSocket {
    connection: Connection;
    stopHeartbeat: () => void;
    /** Resolves once `onConnectionOpen` has finished */
    ready: Promise<void>;
}

/**
 * Carries Arri messages over WebSockets. Each socket is one connection, and each WebSocket message
 * is one Arri message in the standard message format.
 *
 * This adapter never owns a listener and has no runtime specific code. Mount {@link hooks} into the
 * crossws adapter for your runtime, on whatever server already handles your HTTP traffic:
 *
 * ```ts
 * // Node
 * import nodeAdapter from 'crossws/adapters/node';
 * const ws = nodeAdapter({ hooks: wsAdapter.hooks });
 * server.on('upgrade', (req, socket, head) => ws.handleUpgrade(req, socket, head));
 *
 * // Bun
 * import bunAdapter from 'crossws/adapters/bun';
 * const ws = bunAdapter({ hooks: wsAdapter.hooks });
 * Bun.serve({ websocket: ws.websocket, fetch: (req, server) => ws.handleUpgrade(req, server) });
 *
 * // Deno: crossws/adapters/deno, Cloudflare: crossws/adapters/cloudflare
 * ```
 */
export class WebSocketAdapter implements TransportAdapter {
    readonly name: string;
    /**
     * crossws hooks. Pass these to the crossws adapter for your runtime.
     */
    readonly hooks: Partial<Hooks>;
    /** WebSockets carry every kind of procedure */
    readonly supportedKinds = RPC_KINDS;
    private host: TransportHost | undefined;
    private readonly sockets = new Map<string, OpenSocket>();
    private readonly maxMessageBytes: number;
    private readonly heartbeatIntervalMs: number;
    private readonly maxBufferedOutputBytes: number;
    /**
     * The path that accepts upgrades
     */
    readonly path: string;

    constructor(private readonly options: WebSocketAdapterOptions = {}) {
        this.name = options.name ?? 'ws';
        this.path = normalizePath(options.path ?? DEFAULT_WEBSOCKET_PATH);
        this.maxMessageBytes =
            options.maxMessageBytes ?? DEFAULT_MAX_MESSAGE_BYTES;
        this.heartbeatIntervalMs =
            options.heartbeatIntervalMs ?? DEFAULT_HEARTBEAT_INTERVAL_MS;
        this.maxBufferedOutputBytes = positiveLimit(
            'maxBufferedOutputBytes',
            options.maxBufferedOutputBytes ?? DEFAULT_MAX_BUFFERED_OUTPUT_BYTES,
        );
        this.hooks = {
            upgrade: (request) => this.handleUpgrade(request),
            open: (peer) => this.handleOpen(peer),
            message: (peer, message) => this.handleMessage(peer, message),
            close: (peer, details) => this.handleClose(peer, details),
        };
    }

    attach(host: TransportHost): void {
        if (this.host) {
            throw new Error(
                `WebSocketAdapter "${this.name}" is already attached to an app`,
            );
        }
        this.host = host;
    }

    describe(): Omit<WsTransportDefinition, 'supportedKinds'> {
        return { path: this.path };
    }

    /**
     * The number of open sockets
     */
    get socketCount(): number {
        return this.sockets.size;
    }

    private async handleUpgrade(request: Request) {
        if (!this.host) {
            return new Response('WebSocket adapter is not attached to an app', {
                status: 503,
            });
        }
        if (normalizePath(new URL(request.url).pathname) !== this.path) {
            return new Response(
                `WebSocket upgrades are accepted at ${this.path}`,
                { status: 404 },
            );
        }
        if (!isRequestOriginAllowed(request, this.options.allowedOrigins)) {
            return new Response(
                `WebSocket connections from ${request.headers.get('origin')} are not allowed`,
                { status: 403 },
            );
        }
        const offeredProtocols = parseProtocolHeader(
            request.headers.get('sec-websocket-protocol'),
        );
        // Clients that offer subprotocols must offer ours. Clients that offer none are accepted.
        if (
            offeredProtocols.length > 0 &&
            !offeredProtocols.includes(WEBSOCKET_SUBPROTOCOL)
        ) {
            return new Response(
                `Unsupported WebSocket subprotocol. Expected "${WEBSOCKET_SUBPROTOCOL}".`,
                { status: 400 },
            );
        }
        const rejection = await this.options.onUpgradeRequest?.(request);
        if (rejection instanceof Response) return rejection;
        return offeredProtocols.length > 0
            ? { protocol: WEBSOCKET_SUBPROTOCOL }
            : {};
    }

    private handleOpen(peer: Peer) {
        if (!this.host) {
            peer.close(CLOSE_CODE_INTERNAL_ERROR, 'not attached to an app');
            return;
        }
        // shared by every call waiting for this socket to drain
        let drained: Promise<void> | undefined;
        const connection = this.host.openConnection({
            send: (msg) => {
                peer.send(encodeMessage(msg));
                // only the handlers' output waits, so final messages and GOAWAY still go out to a
                // client that has stopped reading
                if (
                    msg.type !== 'STREAM_DATA' ||
                    peer.bufferedAmount <= this.maxBufferedOutputBytes
                ) {
                    return;
                }
                // resolves once enough has been sent, or the socket closes
                drained ??= peer
                    .waitForDrain({
                        threshold: Math.floor(this.maxBufferedOutputBytes / 2),
                        pollInterval: DRAIN_POLL_INTERVAL_MS,
                    })
                    .finally(() => {
                        drained = undefined;
                    });
                return drained;
            },
            close: (reason) => {
                this.removeSocket(peer.id);
                peer.close(
                    CLOSE_CODE_GOING_AWAY,
                    truncateCloseReason(
                        reason ?? 'server closed the connection',
                    ),
                );
            },
        });
        const ready = Promise.resolve()
            .then(() =>
                this.options.onConnectionOpen?.({
                    connection,
                    request: peer.request,
                }),
            )
            .catch((err: unknown) => {
                const isRejection = err instanceof ArriError;
                if (!isRejection) {
                    this.host?.reportError(err, {
                        source: 'connection_open',
                        connection,
                    });
                }
                const error = isRejection
                    ? err
                    : new ArriError('INTERNAL', {
                          message: 'connection setup failed',
                      });
                this.removeSocket(peer.id);
                connection.close(error.message);
                // the client fails its calls with this error, rather than a CONNECTION_ERROR
                peer.send(encodeMessage(error.toMessage(undefined)));
                peer.close(
                    isRejection
                        ? CLOSE_CODE_POLICY_VIOLATION
                        : CLOSE_CODE_INTERNAL_ERROR,
                    truncateCloseReason(error.message),
                );
            });
        peer.send(
            encodeMessage({
                type: 'CONNECTION_START',
                heartbeatInterval:
                    this.heartbeatIntervalMs > 0
                        ? this.heartbeatIntervalMs
                        : undefined,
            }),
        );
        const stopHeartbeat = startHeartbeat(this.heartbeatIntervalMs, () => {
            // skipped while backed up: data is still on its way, which keeps the client's timer alive
            if (peer.bufferedAmount <= this.maxBufferedOutputBytes) {
                peer.send(encodeMessage({ type: 'HEARTBEAT' }));
            }
        });
        this.sockets.set(peer.id, { connection, ready, stopHeartbeat });
    }

    private removeSocket(peerId: string) {
        this.sockets.get(peerId)?.stopHeartbeat();
        this.sockets.delete(peerId);
    }

    private async handleMessage(peer: Peer, message: Message) {
        const socket = this.sockets.get(peer.id);
        if (!socket) return;
        // every message waits on the same promise, so arrival order is kept
        await socket.ready;
        const { connection } = socket;
        // text frames are accepted too. their UTF-8 bytes are the message
        const bytes = message.uint8Array();
        if (bytes.byteLength > this.maxMessageBytes) {
            const parsed = parseClientMessage(bytes);
            await connection.reportInvalidMessage({
                description: `Message is ${bytes.byteLength} bytes. The limit is ${this.maxMessageBytes}.`,
                reqId: parsed.ok
                    ? parsed.value.reqId
                    : (parsed.error.reqId ?? undefined),
                errorCode: 'MESSAGE_TOO_LARGE',
            });
            return;
        }
        const parsed = parseClientMessage(bytes);
        if (!parsed.ok) {
            // WebSocket framing is intact, so a bad message doesn't end the connection
            await connection.reportInvalidMessage({
                description: parsed.error.message,
                reqId: parsed.error.reqId ?? undefined,
            });
            return;
        }
        await connection.receive(parsed.value);
    }

    private handleClose(
        peer: Peer,
        details: { code?: number; reason?: string },
    ) {
        const socket = this.sockets.get(peer.id);
        if (!socket) return;
        this.removeSocket(peer.id);
        const reason = details.reason ? `: ${details.reason}` : '';
        socket.connection.close(
            `websocket closed (code ${details.code ?? 'unknown'})${reason}`,
        );
    }
}

function parseProtocolHeader(header: string | null): string[] {
    if (!header) return [];
    return header
        .split(',')
        .map((part) => part.trim())
        .filter((part) => part.length > 0);
}

function truncateCloseReason(reason: string): string {
    if (textEncoder.encode(reason).byteLength <= MAX_CLOSE_REASON_BYTES) {
        return reason;
    }
    let result = reason;
    while (textEncoder.encode(result).byteLength > MAX_CLOSE_REASON_BYTES - 3) {
        result = result.slice(0, -1);
    }
    return `${result}...`;
}

function normalizePath(path: string): string {
    const withSlash = path.startsWith('/') ? path : `/${path}`;
    return withSlash.length > 1 ? withSlash.replace(/\/+$/, '') : withSlash;
}
