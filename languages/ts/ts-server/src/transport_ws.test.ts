import { createServer, request } from 'node:http';
import { AddressInfo, connect as connectTcp, Socket } from 'node:net';

import {
    ArriHeaders,
    ClientMessage,
    encodeMessage,
    parseServerMessage,
    ServerMessage,
    unwrapReqId,
} from '@arrirpc/core';
import { a } from '@arrirpc/schema';
import nodeAdapter from 'crossws/adapters/node';

import { ArriApp } from './core';
import { ErrorContext } from './error_reporting';
import { defineError } from './errors';
import {
    defineDuplexStreamRpc,
    defineInStreamRpc,
    defineOutStreamRpc,
    defineRpc,
} from './rpc';
import {
    WEBSOCKET_SUBPROTOCOL,
    WebSocketAdapter,
    WebSocketAdapterOptions,
} from './transport_ws';
import { textDecoder, textEncoder } from './utils';

const Num = a.object({ n: a.int32() });

function json(input: unknown) {
    return textEncoder.encode(JSON.stringify(input));
}

function decode(msg: ServerMessage | undefined): any {
    if (!msg || !('body' in msg) || !msg.body) return undefined;
    return JSON.parse(textDecoder.decode(msg.body));
}

// how adapters pass data to every call on a connection
declare module './context' {
    interface ConnectionData {
        wsTestUser?: string;
    }
}

function sleep(ms: number) {
    return new Promise((res) => setTimeout(res, ms));
}

async function waitFor(predicate: () => boolean, timeoutMs = 1000) {
    const start = Date.now();
    while (!predicate()) {
        if (Date.now() - start > timeoutMs) {
            throw new Error('timed out waiting for condition');
        }
        await sleep(2);
    }
}

function untilAborted(signal: AbortSignal) {
    return new Promise<void>((res) => {
        if (signal.aborted) return res();
        signal.addEventListener('abort', () => res(), { once: true });
    });
}

/**
 * A real HTTP server with the adapter's hooks mounted on it, the way an app would on Node.
 */
async function serve(options: WebSocketAdapterOptions = {}) {
    const reported: { error: unknown; context: ErrorContext }[] = [];
    const app = new ArriApp({
        onError: (error, context) => reported.push({ error, context }),
    });
    const adapter = new WebSocketAdapter(options);
    app.transport(adapter);
    const ws = nodeAdapter({ hooks: adapter.hooks });
    const server = createServer((_, res) => {
        res.statusCode = 404;
        res.end();
    });
    server.on('upgrade', (req, socket, head) => {
        void ws.handleUpgrade(req, socket, head);
    });
    await new Promise<void>((res) => server.listen(0, '127.0.0.1', res));
    const { port } = server.address() as AddressInfo;
    const clients: WsClient[] = [];
    return {
        app,
        reported,
        adapter,
        url: `ws://127.0.0.1:${port}${adapter.path}`,
        async connect(protocols?: string | string[], query = '') {
            const client = await WsClient.connect(
                `ws://127.0.0.1:${port}${adapter.path}${query}`,
                protocols,
            );
            clients.push(client);
            return client;
        },
        async close() {
            for (const client of clients) client.socket.close();
            await app.stop({ graceful: false });
            await ws.close();
            server.closeAllConnections();
            await new Promise((res) => server.close(res));
        },
    };
}

let cleanup: (() => Promise<void>) | undefined;
afterEach(async () => {
    await cleanup?.();
    cleanup = undefined;
});

async function setup(options?: WebSocketAdapterOptions) {
    const server = await serve(options);
    cleanup = server.close;
    return server;
}

type Waiter = {
    predicate: (msg: ServerMessage) => boolean;
    resolve: (msg: ServerMessage) => void;
};

/**
 * A WebSocket client that speaks the Arri message format
 */
class WsClient {
    readonly messages: ServerMessage[] = [];
    closeEvent: { code: number; reason: string } | undefined;
    readonly closed: Promise<{ code: number; reason: string }>;
    private waiters: Waiter[] = [];

    private constructor(readonly socket: WebSocket) {
        socket.binaryType = 'arraybuffer';
        socket.addEventListener('message', (event) => {
            if (typeof event.data === 'string') {
                throw new Error('server sent a text frame');
            }
            const parsed = parseServerMessage(
                new Uint8Array(event.data as ArrayBuffer),
            );
            if (!parsed.ok) throw new Error(parsed.error.message);
            this.messages.push(parsed.value);
            this.waiters = this.waiters.filter((w) => {
                if (!w.predicate(parsed.value)) return true;
                w.resolve(parsed.value);
                return false;
            });
        });
        this.closed = new Promise((res) => {
            socket.addEventListener('close', (event) => {
                this.closeEvent = { code: event.code, reason: event.reason };
                res(this.closeEvent);
            });
        });
    }

    static connect(url: string, protocols?: string | string[]) {
        return new Promise<WsClient>((resolve, reject) => {
            const socket = new WebSocket(url, protocols);
            const client = new WsClient(socket);
            socket.addEventListener('open', () => resolve(client), {
                once: true,
            });
            socket.addEventListener(
                'error',
                () => reject(new Error('failed to connect')),
                { once: true },
            );
        });
    }

    send(msg: ClientMessage) {
        this.sendRaw(encodeMessage(msg));
    }

    sendRaw(data: string | Uint8Array) {
        // WebSocket.send() wants an ArrayBuffer-backed view. Copying guarantees one
        // (a Uint8Array<ArrayBufferLike> could be backed by a SharedArrayBuffer).
        this.socket.send(
            typeof data === 'string' ? data : new Uint8Array(data),
        );
    }

    invoke(reqId: string, rpcName: string, body?: unknown) {
        this.send({
            type: 'INVOCATION',
            reqId,
            rpcName,
            headers: new ArriHeaders(),
            body: typeof body === 'undefined' ? undefined : json(body),
        });
    }

    messagesFor(reqId: string) {
        return this.messages.filter((m) => unwrapReqId(m) === reqId);
    }

    waitFor(predicate: (msg: ServerMessage) => boolean, timeoutMs = 2000) {
        const existing = this.messages.find(predicate);
        if (existing) return Promise.resolve(existing);
        return new Promise<ServerMessage>((resolve, reject) => {
            const timer = setTimeout(() => {
                this.waiters = this.waiters.filter((w) => w !== waiter);
                reject(new Error(`timed out after ${timeoutMs}ms`));
            }, timeoutMs);
            const waiter: Waiter = {
                predicate,
                resolve: (msg) => {
                    clearTimeout(timer);
                    resolve(msg);
                },
            };
            this.waiters.push(waiter);
        });
    }

    waitForEnd(reqId: string) {
        return this.waitFor(
            (m) =>
                unwrapReqId(m) === reqId &&
                (m.type === 'OK' ||
                    m.type === 'ERROR' ||
                    m.type === 'STREAM_END'),
        );
    }
}

describe('rpc types over websockets', () => {
    test('unary', async () => {
        const server = await setup();
        server.app.rpc(
            'double',
            defineRpc({
                input: Num,
                output: Num,
                handler: ({ n }) => ({ n: n * 2 }),
            }),
        );
        server.app.rpc(
            'fail',
            defineRpc({
                input: undefined,
                output: undefined,
                handler() {
                    throw defineError('NOT_FOUND', { message: 'nope' });
                },
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'double', { n: 21 });
        client.invoke('2', 'fail');
        expect(await client.waitForEnd('1')).toStrictEqual({
            type: 'OK',
            reqId: '1',
            contentType: 'application/json',
            headers: new ArriHeaders(),
            body: json({ n: 42 }),
        } satisfies ServerMessage);
        const err = await client.waitForEnd('2');
        expect(err.type).toBe('ERROR');
        expect(decode(err)).toStrictEqual({
            code: 'NOT_FOUND',
            message: 'nope',
        });
    });

    test('output stream', async () => {
        const server = await setup();
        server.app.rpc(
            'count',
            defineOutStreamRpc({
                input: a.object({ to: a.int32() }),
                output: Num,
                async *handler({ to }) {
                    for (let n = 1; n <= to; n++) {
                        await sleep(1);
                        yield { n };
                    }
                },
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'count', { to: 3 });
        await client.waitForEnd('1');
        expect(client.messagesFor('1').map((m) => m.type)).toStrictEqual([
            'STREAM_START',
            'STREAM_DATA',
            'STREAM_DATA',
            'STREAM_DATA',
            'STREAM_END',
        ]);
        expect(
            client
                .messagesFor('1')
                .filter((m) => m.type === 'STREAM_DATA')
                .map(decode),
        ).toStrictEqual([{ n: 1 }, { n: 2 }, { n: 3 }]);
    });

    test('input stream', async () => {
        const server = await setup();
        server.app.rpc(
            'sum',
            defineInStreamRpc({
                input: Num,
                output: Num,
                async handler(input) {
                    let n = 0;
                    for await (const item of input) n += item.n;
                    return { n };
                },
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'sum');
        client.send({
            type: 'STREAM_START',
            reqId: '1',
            headers: new ArriHeaders(),
        });
        for (const n of [1, 2, 3, 4]) {
            client.send({ type: 'STREAM_DATA', reqId: '1', body: json({ n }) });
        }
        client.send({ type: 'STREAM_END', reqId: '1' });
        expect(decode(await client.waitForEnd('1'))).toStrictEqual({ n: 10 });
    });

    test('bidirectional stream', async () => {
        const server = await setup();
        server.app.rpc(
            'echo',
            defineDuplexStreamRpc({
                input: Num,
                output: Num,
                async *handler(input) {
                    for await (const item of input) yield { n: item.n * 10 };
                },
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'echo');
        client.send({
            type: 'STREAM_START',
            reqId: '1',
            headers: new ArriHeaders(),
        });
        client.send({ type: 'STREAM_DATA', reqId: '1', body: json({ n: 1 }) });
        await client.waitFor((m) => m.type === 'STREAM_DATA');
        client.send({ type: 'STREAM_DATA', reqId: '1', body: json({ n: 2 }) });
        client.send({ type: 'STREAM_END', reqId: '1' });
        await client.waitForEnd('1');
        expect(
            client
                .messagesFor('1')
                .filter((m) => m.type === 'STREAM_DATA')
                .map(decode),
        ).toStrictEqual([{ n: 10 }, { n: 20 }]);
    });
});

describe('connections', () => {
    test('many calls share one socket and finish out of order', async () => {
        const server = await setup();
        server.app.rpc(
            'delayedEcho',
            defineRpc({
                input: a.object({ delayMs: a.int32(), n: a.int32() }),
                output: Num,
                async handler({ delayMs, n }) {
                    await sleep(delayMs);
                    return { n };
                },
            }),
        );
        const client = await server.connect();
        client.invoke('slow', 'delayedEcho', { delayMs: 30, n: 1 });
        client.invoke('fast', 'delayedEcho', { delayMs: 1, n: 2 });
        await client.waitForEnd('slow');
        expect(
            client.messages
                .filter((m) => m.type !== 'CONNECTION_START')
                .map((m) => unwrapReqId(m)),
        ).toStrictEqual(['fast', 'slow']);
        expect(decode(client.messagesFor('slow')[0])).toStrictEqual({ n: 1 });
        expect(decode(client.messagesFor('fast')[0])).toStrictEqual({ n: 2 });
    });

    test('each socket is its own connection', async () => {
        const server = await setup();
        server.app.rpc(
            'whoami',
            defineRpc({
                input: undefined,
                output: a.object({ connectionId: a.string() }),
                handler: (_, call) => ({ connectionId: call.connection.id }),
            }),
        );
        const alice = await server.connect();
        const bob = await server.connect();
        alice.invoke('1', 'whoami');
        bob.invoke('1', 'whoami');
        const aliceId = decode(await alice.waitForEnd('1')).connectionId;
        const bobId = decode(await bob.waitForEnd('1')).connectionId;
        expect(aliceId).not.toBe(bobId);
        expect(server.adapter.socketCount).toBe(2);
        expect(server.app.connectionCount).toBe(2);
    });

    test('cancel', async () => {
        const server = await setup();
        let signal: AbortSignal | undefined;
        server.app.rpc(
            'forever',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                async *handler(_, call) {
                    signal = call.signal;
                    await call.sendStreamStart();
                    await untilAborted(call.signal);
                    yield { n: 0 };
                },
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'forever');
        await client.waitFor((m) => m.type === 'STREAM_START');
        client.send({ type: 'CANCEL', reqId: '1' });
        await vi.waitFor(() => expect(signal?.aborted).toBe(true));
    });

    test('closing the socket terminates its calls', async () => {
        const server = await setup();
        let signal: AbortSignal | undefined;
        const closeReasons: (string | undefined)[] = [];
        server.app.onConnectionClose(({ reason }) => {
            closeReasons.push(reason);
        });
        server.app.rpc(
            'hang',
            defineRpc({
                input: undefined,
                output: undefined,
                handler(_, call) {
                    signal = call.signal;
                    return untilAborted(call.signal);
                },
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'hang');
        await vi.waitFor(() => expect(signal).toBeDefined());
        client.socket.close(1000, 'bye');
        await vi.waitFor(() => expect(signal?.aborted).toBe(true));
        expect(server.adapter.socketCount).toBe(0);
        expect(server.app.connectionCount).toBe(0);
        expect(closeReasons).toStrictEqual([
            'websocket closed (code 1000): bye',
        ]);
    });

    test('stopping the app sends GOAWAY and closes sockets with 1001', async () => {
        const server = await setup();
        const client = await server.connect();
        await server.app.stop();
        const closed = await client.closed;
        expect(client.messages.map((m) => m.type)).toStrictEqual([
            'CONNECTION_START',
            'GOAWAY',
        ]);
        expect(closed.code).toBe(1001);
        expect(closed.reason).toBe('server stopped');
    });
});

describe('heartbeats', () => {
    test('each socket gets CONNECTION_START with the interval, then HEARTBEAT', async () => {
        const server = await setup({ heartbeatIntervalMs: 20 });
        const client = await server.connect();
        await vi.waitFor(() =>
            expect(
                client.messages.filter((m) => m.type === 'HEARTBEAT').length,
            ).toBeGreaterThanOrEqual(2),
        );
        expect(client.messages[0]).toStrictEqual({
            type: 'CONNECTION_START',
            heartbeatInterval: 20,
        });
    });

    test('an interval of 0 turns them off', async () => {
        const server = await setup({ heartbeatIntervalMs: null });
        const client = await server.connect();
        await sleep(50);
        expect(client.messages.map((m) => m.type)).toStrictEqual([
            'CONNECTION_START',
        ]);
        expect(client.messages[0]).toStrictEqual({
            type: 'CONNECTION_START',
            heartbeatInterval: undefined,
        });
    });
});

describe('handshake', () => {
    test('subprotocol negotiation', async () => {
        const server = await setup();
        const withProtocol = await server.connect([
            'something-else',
            WEBSOCKET_SUBPROTOCOL,
        ]);
        expect(withProtocol.socket.protocol).toBe(WEBSOCKET_SUBPROTOCOL);
        const withoutProtocol = await server.connect();
        expect(withoutProtocol.socket.protocol).toBe('');
        await expect(server.connect('graphql-ws')).rejects.toThrow(
            'failed to connect',
        );
    });

    test('onUpgradeRequest can reject the upgrade', async () => {
        const server = await setup({
            onUpgradeRequest(request) {
                const token = new URL(request.url).searchParams.get('token');
                if (token !== 'secret') {
                    return new Response('unauthorized', { status: 401 });
                }
            },
        });
        await expect(server.connect(undefined, '?token=wrong')).rejects.toThrow(
            'failed to connect',
        );
        await server.connect(undefined, '?token=secret');
        expect(server.app.connectionCount).toBe(1);
    });

    /**
     * Sends a raw upgrade request, since WebSocket clients don't let you set the Origin header.
     * Resolves with 101 when the upgrade is accepted, or the status it was rejected with.
     */
    function upgradeStatus(url: string, origin?: string): Promise<number> {
        const { hostname, port, pathname } = new URL(url);
        return new Promise((resolve, reject) => {
            const req = request({
                hostname,
                port,
                path: pathname,
                headers: {
                    connection: 'Upgrade',
                    upgrade: 'websocket',
                    'sec-websocket-version': '13',
                    'sec-websocket-key': 'dGhlIHNhbXBsZSBub25jZQ==',
                    ...(origin ? { origin } : {}),
                },
            });
            req.on('upgrade', (res, socket) => {
                socket.destroy();
                resolve(res.statusCode ?? 0);
            });
            req.on('response', (res) => {
                res.resume();
                resolve(res.statusCode ?? 0);
            });
            req.on('error', reject);
            req.end();
        });
    }

    test('by default only the server origin and non-browser clients can connect', async () => {
        const server = await setup();
        const { host } = new URL(server.url);
        expect(await upgradeStatus(server.url, `http://${host}`)).toBe(101);
        // the scheme isn't compared, since TLS is often terminated by a proxy
        expect(await upgradeStatus(server.url, `https://${host}`)).toBe(101);
        expect(await upgradeStatus(server.url)).toBe(101);
        expect(await upgradeStatus(server.url, 'https://evil.test')).toBe(403);
        expect(await upgradeStatus(server.url, 'null')).toBe(403);
    });

    test('allowedOrigins rejects upgrades from other origins', async () => {
        const server = await setup({
            allowedOrigins: ['https://app.example.com'],
        });
        expect(await upgradeStatus(server.url, 'https://app.example.com')).toBe(
            101,
        );
        expect(await upgradeStatus(server.url, 'https://evil.test')).toBe(403);
        // requests without an Origin don't come from browsers
        expect(await upgradeStatus(server.url)).toBe(101);
    });

    test('upgrades are only accepted at the adapter path', async () => {
        const server = await setup({ path: 'rpcs/arri/ws/' });
        expect(server.adapter.path).toBe('/rpcs/arri/ws');
        expect(server.adapter.describe()).toEqual({ path: '/rpcs/arri/ws' });
        await server.connect();
        for (const path of ['/', '/arri/ws', '/rpcs/arri/ws/extra']) {
            await expect(
                WsClient.connect(server.url.replace('/rpcs/arri/ws', path)),
            ).rejects.toThrow('failed to connect');
        }
        expect(server.app.connectionCount).toBe(1);
    });

    test('onConnectionOpen runs before any call, and its data reaches every call on the socket', async () => {
        const server = await setup({
            async onConnectionOpen({ connection, request }) {
                await sleep(10);
                // e.g. a cookie, which browsers only send with the upgrade request
                connection.data.wsTestUser =
                    new URL(request.url).searchParams.get('user') ?? undefined;
            },
        });
        server.app.rpc(
            'whoami',
            defineRpc({
                input: undefined,
                output: a.object({ user: a.string() }),
                handler: (_, call) => ({
                    user: call.connection.data.wsTestUser ?? 'unknown',
                }),
            }),
        );
        const alice = await server.connect(undefined, '?user=alice');
        const bob = await server.connect(undefined, '?user=bob');
        // sent while onConnectionOpen is still running
        alice.invoke('1', 'whoami');
        alice.invoke('2', 'whoami');
        bob.invoke('1', 'whoami');
        for (const reqId of ['1', '2']) {
            expect(decode(await alice.waitForEnd(reqId))).toStrictEqual({
                user: 'alice',
            });
        }
        expect(decode(await bob.waitForEnd('1'))).toStrictEqual({
            user: 'bob',
        });
    });

    test('a failing onConnectionOpen sends INTERNAL and closes the socket with 1011', async () => {
        const server = await setup({
            onConnectionOpen() {
                throw new Error('database password is hunter2');
            },
        });
        const client = await server.connect();
        const closed = await client.closed;
        expect(closed.code).toBe(1011);
        const errors = client.messages.filter((m) => m.type === 'ERROR');
        expect(errors).toHaveLength(1);
        expect(errors[0]!.reqId).toBe(undefined);
        // the original error isn't sent to the client
        expect(decode(errors[0])).toEqual({
            code: 'INTERNAL',
            message: 'connection setup failed',
        });
        expect(server.app.connectionCount).toBe(0);
        expect(server.reported).toHaveLength(1);
        expect((server.reported[0]!.error as Error).message).toBe(
            'database password is hunter2',
        );
        expect(server.reported[0]!.context).toMatchObject({
            source: 'connection_open',
            transport: 'ws',
        });
    });

    test('an ArriError from onConnectionOpen rejects the connection with that error', async () => {
        const server = await setup({
            onConnectionOpen() {
                throw defineError('UNAUTHENTICATED', {
                    message: 'missing session cookie',
                });
            },
        });
        server.app.rpc(
            'ping',
            defineRpc({ input: undefined, output: undefined, handler() {} }),
        );
        const client = await server.connect();
        // sent while onConnectionOpen is running. It never reaches the procedure
        client.invoke('1', 'ping');
        const closed = await client.closed;
        expect(closed).toEqual({
            code: 1008,
            reason: 'missing session cookie',
        });
        expect(client.messages.map((m) => m.type)).toEqual([
            'CONNECTION_START',
            'ERROR',
        ]);
        expect(decode(client.messages[1])).toMatchObject({
            code: 'UNAUTHENTICATED',
            message: 'missing session cookie',
        });
    });
});

describe('invalid messages', () => {
    test('a message that cannot be parsed gets a connection-level error', async () => {
        const server = await setup();
        server.app.rpc(
            'double',
            defineRpc({
                input: Num,
                output: Num,
                handler: ({ n }) => ({ n: n * 2 }),
            }),
        );
        const client = await server.connect();
        client.sendRaw(new Uint8Array([0xff, 0x00, 0x01]));
        const err = await client.waitFor((m) => m.type === 'ERROR');
        expect(unwrapReqId(err)).toBeUndefined();
        expect(decode(err).code).toBe('PROTOCOL_ERROR');
        // the connection is still usable
        client.invoke('1', 'double', { n: 2 });
        expect(decode(await client.waitForEnd('1'))).toStrictEqual({ n: 4 });
    });

    test('an invalid message for an active call fails that call', async () => {
        const server = await setup();
        let signal: AbortSignal | undefined;
        server.app.rpc(
            'sum',
            defineInStreamRpc({
                input: Num,
                output: Num,
                async handler(input, call) {
                    signal = call.signal;
                    let n = 0;
                    for await (const item of input) n += item.n;
                    return { n };
                },
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'sum');
        client.send({
            type: 'STREAM_START',
            reqId: '1',
            headers: new ArriHeaders(),
        });
        // a head with a control character, but the req-id is still recoverable
        client.sendRaw(
            textEncoder.encode(
                'ARRIRPC/0 STREAM_DATA\nreq-id: 1\nbad\x01\n\n{}',
            ),
        );
        const err = await client.waitForEnd('1');
        expect(err.type).toBe('ERROR');
        expect(decode(err).code).toBe('PROTOCOL_ERROR');
        expect(signal?.aborted).toBe(true);
    });

    test('oversized messages are rejected with MESSAGE_TOO_LARGE', async () => {
        const server = await setup({ maxMessageBytes: 256 });
        server.app.rpc(
            'echo',
            defineRpc({
                input: a.object({ text: a.string() }),
                output: a.object({ text: a.string() }),
                handler: (input) => input,
            }),
        );
        const client = await server.connect();
        client.invoke('1', 'echo', { text: 'x'.repeat(1000) });
        const err = await client.waitForEnd('1');
        expect(decode(err).code).toBe('MESSAGE_TOO_LARGE');
        client.invoke('2', 'echo', { text: 'small' });
        expect(decode(await client.waitForEnd('2'))).toStrictEqual({
            text: 'small',
        });
    });

    test('text frames are accepted', async () => {
        const server = await setup();
        server.app.rpc(
            'double',
            defineRpc({
                input: Num,
                output: Num,
                handler: ({ n }) => ({ n: n * 2 }),
            }),
        );
        const client = await server.connect();
        client.sendRaw(
            textDecoder.decode(
                encodeMessage({
                    type: 'INVOCATION',
                    reqId: '1',
                    rpcName: 'double',
                    headers: new ArriHeaders(),
                    body: json({ n: 5 }),
                }),
            ),
        );
        expect(decode(await client.waitForEnd('1'))).toStrictEqual({ n: 10 });
    });
});

/**
 * Stands in for a crossws peer whose socket the test controls: sent bytes count as buffered until
 * the test calls `flush()`.
 */
class FakePeer {
    readonly id = 'fake-peer';
    readonly request = new Request('http://localhost/arri/ws');
    readonly sent: ServerMessage[] = [];
    bufferedAmount = 0;
    isClosed = false;
    private drainWaiters: { threshold: number; resolve: () => void }[] = [];

    send(data: Uint8Array) {
        const parsed = parseServerMessage(data);
        if (!parsed.ok) throw new Error(parsed.error.message);
        this.sent.push(parsed.value);
        this.bufferedAmount += data.byteLength;
    }

    waitForDrain(opts: { threshold?: number }) {
        const threshold = opts.threshold ?? 0;
        if (this.bufferedAmount <= threshold || this.isClosed) {
            return Promise.resolve();
        }
        return new Promise<void>((resolve) => {
            this.drainWaiters.push({ threshold, resolve });
        });
    }

    /** The client read everything sent so far */
    flush() {
        this.bufferedAmount = 0;
        this.settleWaiters();
    }

    close() {
        this.isClosed = true;
        this.settleWaiters();
    }

    get dataItems() {
        return this.sent.filter((msg) => msg.type === 'STREAM_DATA');
    }

    private settleWaiters() {
        const waiters = this.drainWaiters;
        this.drainWaiters = [];
        for (const waiter of waiters) {
            if (this.bufferedAmount <= waiter.threshold || this.isClosed) {
                waiter.resolve();
            } else {
                this.drainWaiters.push(waiter);
            }
        }
    }
}

describe('output backpressure', () => {
    function setupFake(options: WebSocketAdapterOptions = {}) {
        const app = new ArriApp({ onError: () => {} });
        const adapter = new WebSocketAdapter({
            heartbeatIntervalMs: null,
            ...options,
        });
        app.transport(adapter);
        const state = { produced: 0, finished: false, aborted: false };
        app.rpc(
            'flood',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                async *handler(_, call) {
                    call.signal.addEventListener('abort', () => {
                        state.aborted = true;
                    });
                    try {
                        while (
                            state.produced < 10_000 &&
                            !call.signal.aborted
                        ) {
                            state.produced++;
                            yield { n: state.produced };
                        }
                    } finally {
                        state.finished = true;
                    }
                },
            }),
        );
        const peer = new FakePeer();
        const hooks = adapter.hooks as Required<typeof adapter.hooks>;
        void hooks.open(peer as any);
        const send = (msg: ClientMessage) => {
            const bytes = encodeMessage(msg);
            return hooks.message(
                peer as any,
                {
                    uint8Array: () => bytes,
                } as any,
            );
        };
        const invoke = (reqId: string, rpcName: string) =>
            send({
                type: 'INVOCATION',
                reqId,
                rpcName,
                headers: new ArriHeaders(),
                body: undefined,
            });
        return { app, peer, state, send, invoke, hooks };
    }

    async function untilStalled(state: { produced: number }) {
        let last = -1;
        while (state.produced !== last) {
            last = state.produced;
            await sleep(10);
        }
    }

    test('a socket the client is not reading pauses its calls', async () => {
        const { app, peer, state, invoke } = setupFake({
            maxBufferedOutputBytes: 200,
        });
        await invoke('1', 'flood');
        await untilStalled(state);
        expect(state.produced).toBeGreaterThan(2);
        expect(state.produced).toBeLessThan(20);
        const stalledAt = state.produced;
        peer.flush();
        await untilStalled(state);
        expect(state.produced).toBeGreaterThan(stalledAt);
        expect(state.produced).toBeLessThan(stalledAt + 20);
        expect(peer.dataItems.length).toBe(state.produced);
        await app.stop({ graceful: false });
    });

    test('null turns it off', async () => {
        const { app, peer, invoke } = setupFake({
            maxBufferedOutputBytes: null,
        });
        let produced = 0;
        app.rpc(
            'bigFlood',
            defineOutStreamRpc({
                input: undefined,
                output: a.object({ text: a.string() }),
                async *handler() {
                    // 2 MiB in all, more than the default limit, with nothing read
                    for (; produced < 1024; produced++) {
                        yield { text: 'x'.repeat(2048) };
                    }
                },
            }),
        );
        await invoke('1', 'bigFlood');
        await waitFor(() => produced === 1024);
        expect(peer.bufferedAmount).toBeGreaterThan(2 * 1024 * 1024);
        await app.stop({ graceful: false });
    });

    test('stopping the app still sends GOAWAY and closes a backed up socket', async () => {
        const { app, peer, state, invoke } = setupFake({
            maxBufferedOutputBytes: 200,
        });
        await invoke('1', 'flood');
        await untilStalled(state);
        await app.start();
        await app.stop({ timeoutMs: 20 });
        expect(app.state).toBe('stopped');
        expect(peer.sent.map((msg) => msg.type)).toContain('GOAWAY');
        expect(peer.isClosed).toBe(true);
        await waitFor(() => state.finished);
    });

    test('errors still go out while a socket is backed up', async () => {
        const { app, peer, state, invoke } = setupFake({
            maxBufferedOutputBytes: 200,
        });
        await invoke('1', 'flood');
        await untilStalled(state);
        await invoke('1', 'flood');
        expect(peer.sent[peer.sent.length - 1]).toMatchObject({
            type: 'ERROR',
            reqId: '1',
        });
        await app.stop({ graceful: false });
    });

    test('a cancelled call stops even while the socket is backed up', async () => {
        const { app, peer, state, invoke, send } = setupFake({
            maxBufferedOutputBytes: 200,
        });
        await invoke('1', 'flood');
        await untilStalled(state);
        await send({ type: 'CANCEL', reqId: '1' });
        expect(state.aborted).toBe(true);
        // the handler's pending item is still waiting for room, which closing the socket releases
        peer.close();
        await waitFor(() => state.finished);
        await app.stop({ graceful: false });
    });

    test('heartbeats are skipped while a socket is backed up', async () => {
        const { app, peer, state, invoke, send } = setupFake({
            maxBufferedOutputBytes: 200,
            heartbeatIntervalMs: 5,
        });
        await invoke('1', 'flood');
        await untilStalled(state);
        const sentBefore = peer.sent.length;
        await sleep(30);
        expect(peer.sent.length).toBe(sentBefore);
        // cancel the call so the buffer stays empty once the client catches up
        await send({ type: 'CANCEL', reqId: '1' });
        peer.flush();
        await waitFor(() => state.finished);
        await sleep(30);
        expect(peer.sent.some((msg) => msg.type === 'HEARTBEAT')).toBe(true);
        await app.stop({ graceful: false });
    });

    test('the limit must be positive', () => {
        expect(
            () => new WebSocketAdapter({ maxBufferedOutputBytes: -1 }),
        ).toThrow(
            'maxBufferedOutputBytes must be a positive number, or null for no limit. Got -1.',
        );
    });
});

/**
 * Opens a WebSocket over a raw TCP socket, so the test can stop reading from it
 */
async function openRawSocket(url: string): Promise<{
    socket: Socket;
    sendBinary(bytes: Uint8Array): void;
}> {
    const { port, pathname } = new URL(url);
    const socket = connectTcp(Number(port), '127.0.0.1');
    await new Promise<void>((resolve, reject) => {
        socket.once('connect', resolve);
        socket.once('error', reject);
    });
    socket.write(
        [
            `GET ${pathname} HTTP/1.1`,
            'Host: 127.0.0.1',
            'Upgrade: websocket',
            'Connection: Upgrade',
            'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
            'Sec-WebSocket-Version: 13',
            `Sec-WebSocket-Protocol: ${WEBSOCKET_SUBPROTOCOL}`,
            '',
            '',
        ].join('\r\n'),
    );
    await new Promise<void>((resolve) => {
        let head = '';
        const onData = (chunk: Buffer) => {
            head += chunk.toString('latin1');
            if (head.includes('\r\n\r\n')) {
                socket.off('data', onData);
                expect(head.startsWith('HTTP/1.1 101')).toBe(true);
                resolve();
            }
        };
        socket.on('data', onData);
    });
    return {
        socket,
        sendBinary(bytes) {
            // a masked binary frame, as clients must send. A zero mask leaves the payload as is.
            const header =
                bytes.byteLength < 126
                    ? Buffer.from([0x82, 0x80 | bytes.byteLength])
                    : Buffer.from([
                          0x82,
                          0x80 | 126,
                          bytes.byteLength >> 8,
                          bytes.byteLength & 0xff,
                      ]);
            socket.write(
                Buffer.concat([header, Buffer.alloc(4), Buffer.from(bytes)]),
            );
        },
    };
}

test('[node] a client that stops reading pauses its calls', async () => {
    const { app, url } = await setup({
        maxBufferedOutputBytes: 64 * 1024,
        heartbeatIntervalMs: null,
    });
    const state = { produced: 0, finished: false };
    const cap = 10_000;
    const chunk = 'x'.repeat(16 * 1024);
    app.rpc(
        'floodLarge',
        defineOutStreamRpc({
            input: undefined,
            output: a.object({ text: a.string() }),
            async *handler(_, call) {
                try {
                    while (state.produced < cap && !call.signal.aborted) {
                        state.produced++;
                        yield { text: chunk };
                    }
                } finally {
                    state.finished = true;
                }
            },
        }),
    );
    const raw = await openRawSocket(url);
    raw.socket.pause();
    raw.sendBinary(
        encodeMessage({
            type: 'INVOCATION',
            reqId: '1',
            rpcName: 'floodLarge',
            headers: new ArriHeaders(),
            body: undefined,
        }),
    );
    await waitFor(() => state.produced > 0);
    let last = -1;
    while (state.produced !== last) {
        last = state.produced;
        await sleep(50);
    }
    // what's left is the operating system's socket buffers
    expect(state.produced).toBeLessThan(cap / 10);
    raw.socket.destroy();
    await waitFor(() => state.finished);
});
