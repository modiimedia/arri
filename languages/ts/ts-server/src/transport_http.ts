import {
    ArriHeaders,
    CancelMessage,
    ClientMessage,
    Err,
    InvocationMessage,
    isBindingHeader,
    isReservedHeader,
    isReservedRpcName,
    isValidReqId,
    Ok,
    parseClientMessage,
    Result,
    RPC_KINDS,
    RpcKind,
    ServerMessage,
} from '@arrirpc/core';
import type { HttpTransportDefinition } from '@arrirpc/type-defs';
import { kebabCase } from 'scule';

import {
    type AllowedOrigins,
    Cors,
    type CorsOptions,
    isRequestOriginAllowed,
} from './cors';
import { ArriError } from './errors';
import { Rpc } from './rpc';
import { Connection, TransportAdapter, TransportHost } from './transport';
import {
    errorResponse,
    HttpCallResponse,
    PROTECTED_HTTP_HEADERS,
} from './transport_http_response';
import {
    heartbeatIntervalOption,
    HttpResponse,
    maxBufferedOutputBytesOption,
    MaybePromise,
    requestPathname,
} from './utils';

export {
    ERROR_CODE_TO_HTTP_STATUS,
    httpStatusForErrorCode,
} from './transport_http_response';

/** Issued by the server for split calls. See the HTTP binding spec. */
export const CONNECTION_ID_HEADER = 'arri-connection-id';
/** Orders the input requests of a split call. See the HTTP binding spec. */
export const SEQUENCE_HEADER = 'arri-seq';

const DEFAULT_MAX_BODY_BYTES = 16 * 1024 * 1024;
const DEFAULT_CONNECTION_IDLE_TIMEOUT_MS = 60_000;
const DEFAULT_PENDING_INPUT_TIMEOUT_MS = 10_000;
const DEFAULT_MAX_BUFFERED_INPUT_MESSAGES = 128;
/**
 * How many ended req-ids a logical connection remembers, so late input for them is rejected at once
 * rather than held as input for a call that hasn't started yet.
 */
const MAX_ENDED_REQ_IDS = 1024;

/** Assigned to calls that don't send a `req-id`. Each one is alone on its connection. */
const DEFAULT_REQ_ID = '0';

export interface HttpAdapterOptions {
    /**
     * Defaults to `http`
     */
    name?: string;
    /**
     * Prepended to every path this adapter serves, e.g. `/rpc`. Defaults to none.
     */
    prefix?: string;
    /**
     * Maps an rpc name to its path (before {@link prefix}). Defaults to {@link defaultRpcPath}:
     * `users.getUser` → `/users/get-user`.
     */
    getRpcPath?: (rpcName: string) => string;
    /**
     * Serve input and duplex streams, which take split calls (a logical connection spread over
     * several requests). Defaults to true.
     *
     * Split calls only work when every request of a logical connection reaches the same server
     * instance. Behind a load balancer without sticky sessions, set this to false: the app
     * definition then lists only `unary` and `out_stream` in this transport's `supportedKinds`, so
     * clients use another transport for the rest, and calls of the other kinds over HTTP fail with
     * `UNIMPLEMENTED`.
     */
    splitCalls?: boolean;
    /**
     * How often an open output stream gets a HEARTBEAT event, in milliseconds. The interval is sent in
     * the stream's `heartbeat-interval` response header, and clients treat a stream that has been
     * silent for two intervals as dead. Keeps proxies from closing idle streams. Defaults to 20
     * seconds. `null` turns heartbeats off.
     */
    heartbeatIntervalMs?: number | null;
    /**
     * Runs whenever a connection opens, with the request that opened it: once per request for
     * ordinary calls, and once per logical connection for split calls (on the connect request).
     * Anything set on `connection.data` here is available to the connection's calls, as
     * `call.connection.data` (e.g. a cookie that middleware authenticates).
     *
     * Throw an `ArriError` to reject the request with that error (e.g. `UNAUTHENTICATED`). Any other
     * error rejects it with `INTERNAL`.
     */
    onConnectionOpen?: (event: HttpConnectionOpenEvent) => MaybePromise<void>;
    /**
     * Binds each logical connection (split calls) to whoever opened it. Return what identifies the
     * requester, e.g. their user or session id, or `undefined` for anonymous requests.
     *
     * It runs on the request that opens a logical connection, and on every later request that uses
     * it: starting calls, sending input, cancelling and disconnecting. A request whose identity
     * differs from the opener's is treated as if the connection didn't exist (`404` with error type
     * `UNKNOWN_CONNECTION`), so a leaked connection id can't be used by someone else, and a client
     * whose identity changed (e.g. it signed in as someone else) opens a new connection.
     *
     * `undefined` doesn't skip the check: it's compared like any other identity, so an anonymous
     * request can't use a signed-in user's connection, and a signed-in request can't use an anonymous
     * one. Only anonymous requests can share an anonymous connection.
     *
     * Throw an `ArriError` to reject the request with that error. Without this option there's no
     * binding: anyone with a connection id can use it.
     *
     * Pick something stable for the length of a session: a refreshed token or a changed analytics
     * cookie shouldn't change the identity, or calls fail when it changes.
     *
     * @example
     * new HttpAdapter({
     *     getConnectionIdentity: async (request) => (await getSession(request))?.userId,
     * })
     */
    getConnectionIdentity?: (
        request: Request,
    ) => MaybePromise<string | undefined>;
    /**
     * Browser origins that may call the server, in addition to its own. Defaults to none.
     *
     * Calls from other origins are rejected with `PERMISSION_DENIED`. Browsers send some calls
     * without asking the server first (a CORS preflight), so leaving out CORS headers alone would
     * not stop them. Requests without an `Origin` header don't come from browsers, so they're always
     * accepted.
     *
     * For allowed origins, the adapter answers preflight (`OPTIONS`) requests to its routes and adds
     * CORS headers to every response from them, including errors. See {@link cors} to configure
     * those headers.
     *
     * @example
     * new HttpAdapter({ allowedOrigins: ['https://example.com'] })
     */
    allowedOrigins?: AllowedOrigins;
    /**
     * The CORS headers sent to browsers on {@link allowedOrigins}
     */
    cors?: CorsOptions;
    /**
     * Request bodies larger than this are rejected with `MESSAGE_TOO_LARGE`. Defaults to 16 MiB.
     */
    maxBodyBytes?: number;
    /**
     * How many bytes of an output stream may wait for the client to read them. Once a stream has
     * more than this waiting, its call stops getting the handler's next item until the client
     * catches up, so a slow client slows the handler down instead of making the server hold its
     * output in memory. A single item larger than this is still sent. Defaults to 1 MiB. `null`
     * turns the limit off.
     */
    maxBufferedOutputBytes?: number | null;
    /**
     * A logical connection with no call in progress is closed after this long without a request.
     * Defaults to 60 seconds.
     */
    connectionIdleTimeoutMs?: number;
    /**
     * Input for a split call can arrive before the request that starts the call. It is held this long
     * for the call to start before it is rejected. Defaults to 10 seconds.
     */
    pendingInputTimeoutMs?: number;
    /**
     * The most input messages a logical connection holds while it waits for earlier ones (or for the
     * call to start). Further input is rejected with `RATE_LIMITED` until the gap is filled. Defaults to 128.
     */
    maxBufferedInputMessages?: number;
}

export interface HttpConnectionOpenEvent {
    connection: Connection;
    request: Request;
    /**
     * - `request`: the connection carries a single call and closes when it ends.
     * - `logical`: a logical connection for split calls, opened by the connect endpoint.
     */
    type: 'request' | 'logical';
}

/**
 * `users.getUser` → `/users/get-user`
 */
export function defaultRpcPath(rpcName: string): string {
    const segments = rpcName
        .split('.')
        .map((part) => kebabCase(part).replace(/[^A-Za-z0-9\-_~]/g, ''));
    if (segments.some((segment) => segment.length === 0)) {
        throw new Error(
            `Cannot derive an HTTP path for rpc "${rpcName}". Pass getRpcPath to the HTTP adapter.`,
        );
    }
    return `/${segments.join('/')}`;
}

/**
 * Carries Arri calls over HTTP, as described in the HTTP binding spec.
 *
 * - Unary calls are plain `POST` requests.
 * - Output streams are Server-Sent Events.
 * - Input and bidirectional streams are split calls on a logical connection: the client opens one at
 *   {@link paths}.connect, starts the call at the procedure's path, and sends its input to
 *   {@link paths}.messages.
 *
 * The adapter never owns a listener. It works on web standard `Request`/`Response` objects, so it
 * runs anywhere those exist:
 *
 * ```ts
 * // Bun / Deno / Cloudflare Workers
 * export default { fetch: (request) => httpAdapter.fetch(request) };
 *
 * // Node, using srvx (or any other fetch-style server)
 * import { serve } from 'srvx';
 * serve({ port: 3000, fetch: (request) => httpAdapter.fetch(request) });
 *
 * // inside another router: falls through when the request isn't an Arri route
 * const response = await httpAdapter.handleRequest(request);
 * if (response) return response;
 * ```
 *
 * Wrapping {@link fetch} is also the way to do anything that needs the raw request, such as checking
 * a webhook's signature over the exact bytes it sent:
 *
 * ```ts
 * async function fetchWithSignatures(request: Request) {
 *     if (new URL(request.url).pathname.startsWith('/webhooks/')) {
 *         const body = new Uint8Array(await request.arrayBuffer());
 *         if (!(await verifyHmac(request.headers.get('x-signature'), body))) {
 *             return new Response('invalid signature', { status: 401 });
 *         }
 *         // the body has been read, so hand the adapter a copy with the same bytes
 *         request = new Request(request, { body });
 *     }
 *     return httpAdapter.fetch(request);
 * }
 * ```
 */
export class HttpAdapter implements TransportAdapter {
    readonly name: string;
    /**
     * The endpoints for split calls.
     */
    readonly paths: {
        readonly connect: string;
        readonly messages: string;
        readonly disconnect: string;
    };
    private host: TransportHost | undefined;
    private readonly prefix: string;
    private readonly getRpcPath: (rpcName: string) => string;
    private readonly splitCalls: boolean;
    private readonly heartbeatIntervalMs: number | null;
    private readonly maxBufferedOutputBytes: number | null;
    private readonly maxBodyBytes: number;
    private readonly cors: Cors;
    private routes: Map<string, string> | undefined;
    private readonly logicalConnections = new Map<string, LogicalConnection>();

    constructor(private readonly options: HttpAdapterOptions = {}) {
        this.name = options.name ?? 'http';
        this.prefix = normalizePrefix(options.prefix ?? '');
        this.getRpcPath = options.getRpcPath ?? defaultRpcPath;
        this.splitCalls = options.splitCalls ?? true;
        this.heartbeatIntervalMs = heartbeatIntervalOption(
            options.heartbeatIntervalMs,
        );
        this.maxBodyBytes = options.maxBodyBytes ?? DEFAULT_MAX_BODY_BYTES;
        this.maxBufferedOutputBytes = maxBufferedOutputBytesOption(
            options.maxBufferedOutputBytes,
        );
        this.cors = new Cors(options.allowedOrigins, options.cors);
        this.paths = {
            connect: `${this.prefix}/arri/connect`,
            messages: `${this.prefix}/arri/messages`,
            disconnect: `${this.prefix}/arri/disconnect`,
        };
    }

    attach(host: TransportHost): void {
        if (this.host) {
            throw new Error(
                `HttpAdapter "${this.name}" is already attached to an app`,
            );
        }
        this.host = host;
    }

    /**
     * Builds the routing table so that path collisions fail at startup rather than on the first request.
     */
    start(): void {
        this.routes = this.buildRoutes();
    }

    stop(): void {
        // core has already closed every connection. this only drops what's left of our bookkeeping
        for (const logical of [...this.logicalConnections.values()]) {
            logical.connection.close('transport stopped');
        }
        this.logicalConnections.clear();
    }

    /**
     * The number of open logical connections (split calls)
     */
    get logicalConnectionCount(): number {
        return this.logicalConnections.size;
    }

    /**
     * Every rpc path this adapter serves, mapped to its rpc name
     */
    getRoutes(): ReadonlyMap<string, string> {
        this.routes ??= this.buildRoutes();
        return this.routes;
    }

    /**
     * Handles any request. A `POST` that isn't for an Arri route gets a `PROCEDURE_NOT_FOUND` error,
     * other unknown requests a bare `404`, and the wrong method on an Arri route a `405`.
     */
    async fetch(request: Request): Promise<Response> {
        const response = await this.handleRequest(request);
        if (response) return response;
        return this.withCors(request, this.unhandledResponse(request));
    }

    private unhandledResponse(request: Request): Response {
        const pathname = normalizePathname(requestPathname(request.url));
        if (this.isKnownPath(pathname)) {
            return new HttpResponse(null, {
                status: 405,
                headers: { allow: 'POST' },
            });
        }
        if (request.method === 'POST') {
            // as far as a client can tell, every POST is a call
            return errorResponse(
                new ArriError('PROCEDURE_NOT_FOUND', {
                    message: `no procedure at "${pathname}"`,
                }),
            );
        }
        return new HttpResponse(null, { status: 404 });
    }

    /**
     * Handles a request if it is for an Arri route. Returns `undefined` otherwise, so the adapter can
     * be mounted inside another router. Only `POST` requests are handled, plus CORS preflight
     * (`OPTIONS`) requests from browsers.
     */
    async handleRequest(request: Request): Promise<Response | undefined> {
        if (request.method === 'OPTIONS') {
            if (!request.headers.has('origin')) return undefined;
            const pathname = normalizePathname(requestPathname(request.url));
            return this.isKnownPath(pathname)
                ? this.cors.preflight(request)
                : undefined;
        }
        if (
            request.method === 'POST' &&
            !isRequestOriginAllowed(request, this.options.allowedOrigins) &&
            this.isKnownPath(normalizePathname(requestPathname(request.url)))
        ) {
            return this.withCors(
                request,
                errorResponse(
                    new ArriError('PERMISSION_DENIED', {
                        message: `Calls from ${request.headers.get('origin')} are not allowed`,
                    }),
                ),
            );
        }
        const response = await this.routeRequest(request);
        return response && this.withCors(request, response);
    }

    private withCors(request: Request, response: Response): Response {
        return this.cors.apply(request, response);
    }

    private async routeRequest(
        request: Request,
    ): Promise<Response | undefined> {
        if (request.method !== 'POST') return undefined;
        const pathname = normalizePathname(requestPathname(request.url));
        if (!this.host) {
            return errorResponse(
                new ArriError('UNAVAILABLE', {
                    message: 'HTTP adapter is not attached to an app',
                }),
            );
        }
        if (this.splitCalls) {
            switch (pathname) {
                case this.paths.connect:
                    return this.handleConnect(request, this.host);
                case this.paths.messages:
                    return this.handleMessages(request);
                case this.paths.disconnect:
                    return this.handleDisconnect(request);
            }
        }
        const rpcName = this.resolveRoute(pathname);
        if (rpcName === undefined) return undefined;
        const rpc = this.host.getRpc(rpcName);
        if (!rpc) return undefined;
        return this.handleInvocation(request, this.host, rpcName, rpc);
    }

    private async handleInvocation(
        request: Request,
        host: TransportHost,
        rpcName: string,
        rpc: Rpc<any, any>,
    ): Promise<Response> {
        const body = await readBody(request, this.maxBodyBytes);
        if (!body.ok) return errorResponse(body.error);
        const parsed = toInvocation(request, rpcName, body.value);
        if (!parsed.ok) return errorResponse(parsed.error);
        const { invocation, hasReqId } = parsed.value;

        const connectionId = request.headers.get(CONNECTION_ID_HEADER);
        if (connectionId !== null) {
            if (!hasReqId) {
                return errorResponse(
                    new ArriError('PROTOCOL_ERROR', {
                        message: `Calls on a logical connection must send a "req-id" header`,
                    }),
                );
            }
            const logical = this.logicalConnections.get(connectionId);
            if (!logical) return unknownConnectionResponse();
            const rejection = await this.checkIdentity(logical, request);
            if (rejection) return rejection;
            return logical.invoke(request, invocation);
        }
        // without split calls, core rejects these kinds (see supportedKinds)
        if (
            this.splitCalls &&
            (rpc.type === 'in_stream' || rpc.type === 'duplex_stream')
        ) {
            return errorResponse(
                new ArriError('PROTOCOL_ERROR', {
                    message: `"${rpcName}" takes a stream of inputs, which must be sent as a split call. Open a logical connection at ${this.paths.connect} and send its id in the "${CONNECTION_ID_HEADER}" header.`,
                }),
            );
        }
        return this.handleSingleCall(request, host, invocation);
    }

    /**
     * A call that is alone on its connection. The connection closes when the call ends.
     */
    private async handleSingleCall(
        request: Request,
        host: TransportHost,
        invocation: InvocationMessage,
    ): Promise<Response> {
        // only runs once the call ends, which is after `connection` is assigned
        const output = new HttpCallResponse(
            (abandonReason) => {
                connection.close(abandonReason ?? 'request complete');
            },
            this.heartbeatIntervalMs,
            this.maxBufferedOutputBytes,
        );
        const connection = host.openConnection({
            send: (msg) => output.write(msg),
        });
        connection.onClose((event) => {
            // usually the call is over and its response sent, so there's nothing to fail
            if (output.isDone) return;
            output.abort(
                new ArriError('UNAVAILABLE', {
                    message: event.reason ?? 'connection closed',
                }),
            );
        });
        const rejection = await this.runConnectionOpen(
            connection,
            request,
            'request',
        );
        if (rejection) return rejection;
        onAbort(request.signal, () => output.abandon('client disconnected'));
        void connection.receive(invocation);
        return output.response;
    }

    private async handleConnect(
        request: Request,
        host: TransportHost,
    ): Promise<Response> {
        const identity = await this.identify(request);
        if (!identity.ok) return errorResponse(identity.error);
        const logical = new LogicalConnection(identity.value, host, {
            idleTimeoutMs:
                this.options.connectionIdleTimeoutMs ??
                DEFAULT_CONNECTION_IDLE_TIMEOUT_MS,
            pendingInputTimeoutMs:
                this.options.pendingInputTimeoutMs ??
                DEFAULT_PENDING_INPUT_TIMEOUT_MS,
            maxBufferedInputMessages:
                this.options.maxBufferedInputMessages ??
                DEFAULT_MAX_BUFFERED_INPUT_MESSAGES,
            heartbeatIntervalMs: this.heartbeatIntervalMs,
            maxBufferedOutputBytes: this.maxBufferedOutputBytes,
        });
        const { connection } = logical;
        // core sends GOAWAY on a new connection when the app isn't accepting calls
        if (logical.isGoingAway) {
            connection.close('server is not accepting new connections');
            return errorResponse(
                new ArriError('UNAVAILABLE', {
                    message: 'server is not accepting new connections',
                }),
            );
        }
        this.logicalConnections.set(connection.id, logical);
        connection.onClose(() => {
            this.logicalConnections.delete(connection.id);
        });
        const rejection = await this.runConnectionOpen(
            connection,
            request,
            'logical',
        );
        if (rejection) return rejection;
        return new HttpResponse(
            JSON.stringify({ connectionId: connection.id }),
            {
                status: 200,
                headers: {
                    'content-type': 'application/json',
                    [CONNECTION_ID_HEADER]: connection.id,
                },
            },
        );
    }

    private async handleMessages(request: Request): Promise<Response> {
        const connectionId = request.headers.get(CONNECTION_ID_HEADER);
        if (connectionId === null) {
            return errorResponse(
                new ArriError('PROTOCOL_ERROR', {
                    message: `Missing "${CONNECTION_ID_HEADER}" header`,
                }),
            );
        }
        const logical = this.logicalConnections.get(connectionId);
        if (!logical) return unknownConnectionResponse();
        // before reading the message, so someone else's invalid message can't fail a call
        const rejection = await this.checkIdentity(logical, request);
        if (rejection) return rejection;
        const body = await readBody(request, this.maxBodyBytes);
        if (!body.ok) return errorResponse(body.error);
        const parsed = parseClientMessage(body.value ?? new Uint8Array());
        if (!parsed.ok) {
            const reqId = parsed.error.reqId ?? undefined;
            // fail the call (if there is one) so it doesn't wait forever on input that will never arrive
            await logical.connection.reportInvalidMessage({
                description: parsed.error.message,
                reqId,
            });
            return errorResponse(
                new ArriError('PROTOCOL_ERROR', {
                    message: parsed.error.message,
                }),
            );
        }
        const msg = parsed.value;
        if (msg.type === 'INVOCATION') {
            return errorResponse(
                new ArriError('PROTOCOL_ERROR', {
                    message: `Calls are started by sending a request to the procedure's path, not to ${this.paths.messages}`,
                }),
            );
        }
        if (msg.type === 'CANCEL') return logical.cancel(msg);
        const seq = parseSequence(request.headers.get(SEQUENCE_HEADER));
        if (seq === undefined) {
            return errorResponse(
                new ArriError('PROTOCOL_ERROR', {
                    message: `"${msg.type}" messages must send a "${SEQUENCE_HEADER}" header: 0 for the call's first input message, then 1, 2, ...`,
                }),
            );
        }
        return logical.input(msg, seq);
    }

    private async handleDisconnect(request: Request): Promise<Response> {
        const connectionId = request.headers.get(CONNECTION_ID_HEADER);
        const logical =
            connectionId === null
                ? undefined
                : this.logicalConnections.get(connectionId);
        // 204 either way, like an unknown connection
        if (logical && !(await this.checkIdentity(logical, request))) {
            logical.connection.close('client disconnected');
        }
        return new HttpResponse(null, { status: 204 });
    }

    private async identify(
        request: Request,
    ): Promise<Result<string | undefined, ArriError>> {
        if (!this.options.getConnectionIdentity) return Ok(undefined);
        try {
            return Ok(await this.options.getConnectionIdentity(request));
        } catch (err) {
            if (!(err instanceof ArriError)) {
                this.host?.reportError(err, { source: 'connection_identity' });
            }
            return Err(
                err instanceof ArriError
                    ? err
                    : new ArriError('INTERNAL', {
                          message: 'failed to identify the request',
                      }),
            );
        }
    }

    /**
     * Returns the response to send if `request` doesn't come from whoever opened `logical`
     */
    private async checkIdentity(
        logical: LogicalConnection,
        request: Request,
    ): Promise<Response | undefined> {
        if (!this.options.getConnectionIdentity) return undefined;
        const identity = await this.identify(request);
        if (!identity.ok) return errorResponse(identity.error);
        if (identity.value !== logical.identity) {
            return unknownConnectionResponse();
        }
        return undefined;
    }

    /**
     * Runs `onConnectionOpen`. Returns the response to send if it rejected the connection.
     */
    private async runConnectionOpen(
        connection: Connection,
        request: Request,
        type: HttpConnectionOpenEvent['type'],
    ): Promise<Response | undefined> {
        if (!this.options.onConnectionOpen) return undefined;
        try {
            await this.options.onConnectionOpen({ connection, request, type });
            return undefined;
        } catch (err) {
            if (!(err instanceof ArriError)) {
                this.host?.reportError(err, {
                    source: 'connection_open',
                    connection,
                });
            }
            connection.close('connection setup failed');
            return errorResponse(
                err instanceof ArriError
                    ? err
                    : new ArriError('INTERNAL', {
                          message: 'connection setup failed',
                      }),
            );
        }
    }

    private resolveRoute(pathname: string): string | undefined {
        const name = this.getRoutes().get(pathname);
        if (name !== undefined) return name;
        // procedures may have been registered since the table was built
        this.routes = this.buildRoutes();
        return this.routes.get(pathname);
    }

    /**
     * A procedure's path, including the prefix, as it appears in the app definition's `httpPath`.
     * `undefined` if no such procedure is registered.
     */
    getHttpPath(rpcName: string): string | undefined {
        if (!this.host?.getRpc(rpcName)) return undefined;
        return normalizePathname(`${this.prefix}${this.getRpcPath(rpcName)}`);
    }

    /**
     * Input and bidirectional streams take split calls, so they're left out when those are off
     */
    get supportedKinds(): readonly RpcKind[] {
        return this.splitCalls ? RPC_KINDS : ['unary', 'out_stream'];
    }

    describe(): Omit<HttpTransportDefinition, 'supportedKinds'> {
        return { prefix: this.prefix || undefined };
    }

    private buildRoutes(): Map<string, string> {
        const routes = new Map<string, string>();
        if (!this.host) return routes;
        // the path space of the reserved `arri.` rpc names. Built-in procedures and this binding's own
        // endpoints live here
        const reserved = `${this.prefix}/arri/`;
        for (const rpcName of this.host.getRpcs().keys()) {
            const path = normalizePathname(
                `${this.prefix}${this.getRpcPath(rpcName)}`,
            );
            if (path.startsWith(reserved) && !isReservedRpcName(rpcName)) {
                throw new Error(
                    `rpc "${rpcName}" maps to "${path}", which is reserved by the HTTP adapter`,
                );
            }
            const existing = routes.get(path);
            if (existing !== undefined) {
                throw new Error(
                    `rpcs "${existing}" and "${rpcName}" both map to the HTTP path "${path}"`,
                );
            }
            routes.set(path, rpcName);
        }
        return routes;
    }

    private isKnownPath(pathname: string): boolean {
        return (
            (this.splitCalls &&
                (pathname === this.paths.connect ||
                    pathname === this.paths.messages ||
                    pathname === this.paths.disconnect)) ||
            this.getRoutes().has(pathname)
        );
    }
}

interface LogicalConnectionOptions {
    heartbeatIntervalMs: number | null;
    maxBufferedOutputBytes: number | null;
    idleTimeoutMs: number;
    pendingInputTimeoutMs: number;
    maxBufferedInputMessages: number;
}

interface BufferedInput {
    msg: ClientMessage;
    resolve: (response: Response) => void;
}

/**
 * The input side of one split call
 */
interface InputQueue {
    /** The sequence number of the next message to hand to core */
    nextSeq: number;
    /** The call has started, so its input can be handed to core */
    isCallStarted: boolean;
    isDraining: boolean;
    readonly buffered: Map<number, BufferedInput>;
    /** Rejects the buffered input if the call never starts */
    pendingTimer: ReturnType<typeof setTimeout> | undefined;
}

/**
 * A core connection that spans many HTTP requests. Each call's output goes to the request that
 * started it, and its input arrives in separate requests that may arrive in any order.
 */
class LogicalConnection {
    readonly connection: Connection;
    isGoingAway = false;
    private readonly outputs = new Map<string, HttpCallResponse>();
    private readonly inputs = new Map<string, InputQueue>();
    /** Oldest first. req-ids can't be reused on a logical connection. */
    private readonly endedReqIds = new Set<string>();
    private bufferedCount = 0;
    private idleTimer: ReturnType<typeof setTimeout> | undefined;

    /**
     * @param identity what `getConnectionIdentity` returned for the request that opened it
     */
    constructor(
        readonly identity: string | undefined,
        host: TransportHost,
        private readonly options: LogicalConnectionOptions,
    ) {
        this.connection = host.openConnection({
            send: (msg) => this.route(msg),
        });
        this.connection.onClose((event) => this.cleanUp(event.reason));
        this.scheduleIdleTimeout();
    }

    invoke(request: Request, invocation: InvocationMessage): Promise<Response> {
        const { reqId } = invocation;
        if (this.endedReqIds.has(reqId)) {
            return Promise.resolve(
                errorResponse(
                    new ArriError('PROTOCOL_ERROR', {
                        message: `req-id "${reqId}" was already used on this connection. Calls on a logical connection need a new req-id each time.`,
                    }),
                ),
            );
        }
        if (this.outputs.has(reqId)) {
            // core would reject this too, but its error would be routed to the call already using the id
            return Promise.resolve(
                errorResponse(
                    new ArriError('PROTOCOL_ERROR', {
                        message: `req-id "${reqId}" is already in use on this connection`,
                    }),
                ),
            );
        }
        const output = new HttpCallResponse(
            (abandonReason) => {
                this.outputs.delete(reqId);
                this.markEnded(reqId);
                this.endInput(reqId, 'the call has ended');
                if (abandonReason !== undefined) {
                    void this.connection.receive({
                        type: 'CANCEL',
                        reqId,
                        reason: abandonReason,
                    });
                }
                this.scheduleIdleTimeout();
            },
            this.options.heartbeatIntervalMs,
            this.options.maxBufferedOutputBytes,
        );
        this.outputs.set(reqId, output);
        this.clearIdleTimer();
        onAbort(request.signal, () => output.abandon('client disconnected'));
        void this.connection.receive(invocation).then(() => {
            // the INVOCATION may have been rejected, in which case the call is already over
            if (this.outputs.get(reqId) === output) this.startInput(reqId);
        });
        return output.response;
    }

    /**
     * Cancellation skips the input queue: it shouldn't wait for input that may never arrive.
     */
    cancel(msg: CancelMessage): Response {
        this.scheduleIdleTimeout();
        const reason = msg.reason ?? 'cancelled by client';
        const output = this.outputs.get(msg.reqId);
        if (output) {
            // ends the output request and sends the CANCEL to core
            output.abandon(reason);
        } else {
            // input sent ahead of a call that hasn't started
            this.endInput(msg.reqId, reason);
            this.markEnded(msg.reqId);
        }
        return new HttpResponse(null, { status: 204 });
    }

    input(msg: ClientMessage, seq: number): Promise<Response> {
        this.scheduleIdleTimeout();
        const { reqId } = msg;
        if (this.endedReqIds.has(reqId)) {
            return Promise.resolve(
                errorResponse(
                    new ArriError('NOT_FOUND', {
                        message: `the call with req-id "${reqId}" has ended`,
                    }),
                ),
            );
        }
        let queue = this.inputs.get(reqId);
        if (!queue) {
            queue = this.createQueue(false);
            const created = queue;
            created.pendingTimer = setTimeout(() => {
                if (
                    !created.isCallStarted &&
                    this.inputs.get(reqId) === created
                ) {
                    this.endInput(
                        reqId,
                        `no call with req-id "${reqId}" was started on this connection`,
                    );
                }
            }, this.options.pendingInputTimeoutMs);
            unrefTimer(created.pendingTimer);
            this.inputs.set(reqId, queue);
        }
        if (seq < queue.nextSeq || queue.buffered.has(seq)) {
            return Promise.resolve(
                errorResponse(
                    new ArriError('CONFLICT', {
                        message: `${SEQUENCE_HEADER} ${seq} was already received for req-id "${reqId}"`,
                    }),
                ),
            );
        }
        if (this.bufferedCount >= this.options.maxBufferedInputMessages) {
            return Promise.resolve(
                errorResponse(
                    new ArriError('RATE_LIMITED', {
                        message: `Too many input messages are waiting on earlier ones. Retry once ${SEQUENCE_HEADER} ${queue.nextSeq} for req-id "${reqId}" has been sent.`,
                    }),
                ),
            );
        }
        const target = queue;
        return new Promise((resolve) => {
            target.buffered.set(seq, { msg, resolve });
            this.bufferedCount++;
            void this.drain(target);
        });
    }

    private markEnded(reqId: string) {
        this.endedReqIds.add(reqId);
        if (this.endedReqIds.size > MAX_ENDED_REQ_IDS) {
            const oldest = this.endedReqIds.values().next().value;
            if (oldest !== undefined) this.endedReqIds.delete(oldest);
        }
    }

    private createQueue(isCallStarted: boolean): InputQueue {
        return {
            nextSeq: 0,
            isCallStarted,
            isDraining: false,
            buffered: new Map(),
            pendingTimer: undefined,
        };
    }

    private startInput(reqId: string) {
        let queue = this.inputs.get(reqId);
        if (!queue) {
            queue = this.createQueue(true);
            this.inputs.set(reqId, queue);
        }
        queue.isCallStarted = true;
        clearTimeout(queue.pendingTimer);
        void this.drain(queue);
    }

    /**
     * Hands buffered input to core in sequence order, stopping at the first gap.
     */
    private async drain(queue: InputQueue) {
        if (!queue.isCallStarted || queue.isDraining) return;
        queue.isDraining = true;
        try {
            let next = queue.buffered.get(queue.nextSeq);
            while (queue.isCallStarted && next) {
                queue.buffered.delete(queue.nextSeq);
                this.bufferedCount--;
                queue.nextSeq++;
                await this.connection.receive(next.msg);
                next.resolve(new HttpResponse(null, { status: 204 }));
                next = queue.buffered.get(queue.nextSeq);
            }
        } finally {
            queue.isDraining = false;
        }
    }

    /**
     * The call is over, or never started. Rejects any input still waiting.
     */
    private endInput(
        reqId: string,
        reason: string,
        code: 'NOT_FOUND' | 'UNAVAILABLE' = 'NOT_FOUND',
    ) {
        const queue = this.inputs.get(reqId);
        if (!queue) return;
        this.inputs.delete(reqId);
        queue.isCallStarted = false;
        clearTimeout(queue.pendingTimer);
        for (const { resolve } of queue.buffered.values()) {
            resolve(errorResponse(new ArriError(code, { message: reason })));
        }
        this.bufferedCount -= queue.buffered.size;
        queue.buffered.clear();
    }

    /**
     * Sends a message from core to the request waiting on its call
     */
    private route(msg: ServerMessage) {
        switch (msg.type) {
            case 'GOAWAY':
                this.isGoingAway = true;
                return;
            case 'CONNECTION_START':
                return;
            case 'HEARTBEAT':
                for (const output of this.outputs.values()) output.write(msg);
                return;
        }
        // an ERROR without a req-id is connection-level. HTTP has nowhere to put it.
        if (msg.reqId === undefined) return;
        // only this call waits for its client: each call has its own response
        return this.outputs.get(msg.reqId)?.write(msg);
    }

    private cleanUp(reason: string | undefined) {
        this.clearIdleTimer();
        const message = reason ?? 'connection closed';
        for (const output of [...this.outputs.values()]) {
            output.abort(new ArriError('UNAVAILABLE', { message }));
        }
        this.outputs.clear();
        for (const reqId of [...this.inputs.keys()]) {
            this.endInput(reqId, message, 'UNAVAILABLE');
        }
    }

    /**
     * Restarts the idle timer, unless a call is in progress
     */
    private scheduleIdleTimeout() {
        this.clearIdleTimer();
        if (this.connection?.isClosed || this.outputs.size > 0) return;
        this.idleTimer = setTimeout(() => {
            this.connection.close('idle timeout');
        }, this.options.idleTimeoutMs);
        unrefTimer(this.idleTimer);
    }

    private clearIdleTimer() {
        clearTimeout(this.idleTimer);
        this.idleTimer = undefined;
    }
}

/**
 * Converts the request for a call into an INVOCATION
 */
function toInvocation(
    request: Request,
    rpcName: string,
    body: Uint8Array | undefined,
): Result<{ invocation: InvocationMessage; hasReqId: boolean }, ArriError> {
    const reqIdHeader = request.headers.get('req-id');
    if (reqIdHeader !== null && !isValidReqId(reqIdHeader)) {
        return Err(
            new ArriError('PROTOCOL_ERROR', {
                message: `Invalid req-id "${reqIdHeader.slice(0, 128)}"`,
            }),
        );
    }
    const headers = new ArriHeaders();
    for (const [key, value] of request.headers) {
        // `key` is already lowercase. reserved and binding headers are mapped below, not passed through
        if (
            PROTECTED_HTTP_HEADERS.has(key) ||
            isReservedHeader(key) ||
            isBindingHeader(key)
        ) {
            continue;
        }
        try {
            headers.append(key, value);
        } catch (err) {
            return Err(
                new ArriError('PROTOCOL_ERROR', {
                    message: err instanceof Error ? err.message : `${err}`,
                }),
            );
        }
    }
    return Ok({
        hasReqId: reqIdHeader !== null,
        invocation: {
            type: 'INVOCATION',
            rpcName,
            reqId: reqIdHeader ?? DEFAULT_REQ_ID,
            contentType: requestContentType(
                request.headers.get('content-type'),
            ),
            accept: codecAccept(request.headers.get('accept')),
            clientVersion: request.headers.get('client-version') ?? undefined,
            lastMsgId: request.headers.get('last-event-id') ?? undefined,
            headers,
            body,
        },
    });
}

/**
 * `text/event-stream` asks for SSE framing. It says nothing about how each item is encoded, so it's
 * removed before codec negotiation.
 */
/**
 * `fetch()` labels a string body `text/plain` unless told otherwise, and browsers send `text/plain`
 * to avoid CORS preflight requests. Both mean JSON here.
 */
function requestContentType(contentType: string | null): string | undefined {
    if (contentType === null) return undefined;
    const mediaType = (contentType.split(';')[0] ?? '').trim().toLowerCase();
    return mediaType === 'text/plain' ? undefined : contentType;
}

function codecAccept(accept: string | null): string | undefined {
    if (accept === null) return undefined;
    const parts = accept
        .split(',')
        .filter(
            (part) =>
                (part.split(';')[0] ?? '').trim().toLowerCase() !==
                'text/event-stream',
        );
    return parts.length > 0 ? parts.join(',') : undefined;
}

async function readBody(
    request: Request,
    maxBytes: number,
): Promise<Result<Uint8Array | undefined, ArriError>> {
    const tooLarge = () =>
        Err(
            new ArriError('MESSAGE_TOO_LARGE', {
                message: `Request body exceeds the limit of ${maxBytes} bytes`,
            }),
        );
    const encoding = request.headers.get('content-encoding');
    if (encoding !== null && encoding.trim().toLowerCase() !== 'identity') {
        return Err(
            new ArriError('UNSUPPORTED_CONTENT_TYPE', {
                message: `Content-Encoding "${encoding}" is not supported`,
            }),
        );
    }
    const lengthHeader = request.headers.get('content-length');
    const declaredLength = lengthHeader === null ? NaN : Number(lengthHeader);
    if (declaredLength > maxBytes) return tooLarge();
    if (Number.isInteger(declaredLength) && declaredLength >= 0) {
        // The runtime's HTTP parser reads exactly the declared length, so the limit is already
        // enforced, and reading it all at once skips making a web stream for the body, which
        // on Node is a large part of a small call's cost.
        if (declaredLength === 0) return Ok(undefined);
        const body = new Uint8Array(await request.arrayBuffer());
        return Ok(body.byteLength === 0 ? undefined : body);
    }
    if (!request.body) return Ok(undefined);
    const reader = request.body.getReader();
    const chunks: Uint8Array[] = [];
    let length = 0;
    while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        length += value.byteLength;
        if (length > maxBytes) {
            await reader.cancel().catch(() => {});
            return tooLarge();
        }
        chunks.push(value);
    }
    if (length === 0) return Ok(undefined);
    if (chunks.length === 1) return Ok(chunks[0]);
    const body = new Uint8Array(length);
    let offset = 0;
    for (const chunk of chunks) {
        body.set(chunk, offset);
        offset += chunk.byteLength;
    }
    return Ok(body);
}

function parseSequence(value: string | null): number | undefined {
    if (value === null || !/^\d{1,15}$/.test(value)) return undefined;
    return Number(value);
}

function unknownConnectionResponse() {
    return errorResponse(
        new ArriError('NOT_FOUND', {
            type: 'UNKNOWN_CONNECTION',
            message: `Unknown or expired ${CONNECTION_ID_HEADER}. Open a new connection.`,
        }),
    );
}

function onAbort(signal: AbortSignal | undefined, listener: () => void) {
    if (!signal) return;
    if (signal.aborted) {
        queueMicrotask(listener);
        return;
    }
    signal.addEventListener('abort', listener, { once: true });
}

function normalizePrefix(prefix: string): string {
    const trimmed = prefix.replace(/\/+$/, '');
    if (trimmed === '') return '';
    return trimmed.startsWith('/') ? trimmed : `/${trimmed}`;
}

function normalizePathname(pathname: string): string {
    return pathname.length > 1 ? pathname.replace(/\/+$/, '') : pathname;
}

function unrefTimer(timer: ReturnType<typeof setTimeout> | undefined) {
    if (timer && typeof timer === 'object' && 'unref' in timer) {
        timer.unref();
    }
}
