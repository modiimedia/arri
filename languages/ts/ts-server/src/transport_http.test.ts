import { connect as connectTcp } from 'node:net';

import { ArriHeaders, ClientMessage, encodeMessage } from '@arrirpc/core';
import { a } from '@arrirpc/schema';
import { serve as srvxServe } from 'srvx';

import { RpcCall } from './context';
import { ArriApp } from './core';
import { ErrorContext } from './error_reporting';
import { defineError } from './errors';
import {
    defineDuplexStreamRpc,
    defineInStreamRpc,
    defineOutStreamRpc,
    defineRpc,
} from './rpc';
import { HttpAdapter, HttpAdapterOptions } from './transport_http';
import { WebSocketAdapter } from './transport_ws';
import { textDecoder, textEncoder } from './utils';

const Num = a.object({ n: a.int32() });

// how adapters pass data to every call on a connection
declare module './context' {
    interface ConnectionData {
        httpTestAuth?: string;
    }
}

function sleep(ms: number) {
    return new Promise((res) => setTimeout(res, ms));
}

function untilAborted(signal: AbortSignal) {
    return new Promise<void>((res) => {
        if (signal.aborted) return res();
        signal.addEventListener('abort', () => res(), { once: true });
    });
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

let cleanup: (() => Promise<void>) | undefined;
afterEach(async () => {
    await cleanup?.();
    cleanup = undefined;
});

/**
 * An app with every kind of procedure, served by an HttpAdapter. Requests go straight to
 * `adapter.fetch`; the "real server" suite at the bottom runs them over a socket.
 */
function setup(options?: HttpAdapterOptions) {
    const reported: { error: unknown; context: ErrorContext }[] = [];
    const app = new ArriApp({
        onError: (error, context) => reported.push({ error, context }),
    });
    const adapter = new HttpAdapter(options);
    app.transport(adapter);
    const state = {
        calls: [] as RpcCall[],
        aborted: [] as string[],
        streamFinished: [] as string[],
    };
    app.rpc(
        'users.getUser',
        defineRpc({
            input: a.object({ id: a.string() }),
            output: a.object({ id: a.string(), name: a.string() }),
            handler(input, call) {
                state.calls.push(call);
                if (input.id === 'missing') {
                    throw defineError('NOT_FOUND', {
                        message: 'user not found',
                    });
                }
                return { id: input.id, name: 'John' };
            },
        }),
    );
    app.rpc(
        'callInfo',
        defineRpc({
            input: undefined,
            output: a.object({
                reqId: a.string(),
                connectionId: a.string(),
                clientVersion: a.nullable(a.string()),
                responseContentType: a.string(),
                authorization: a.nullable(a.string()),
                custom: a.nullable(a.string()),
                host: a.nullable(a.string()),
            }),
            handler(_, call) {
                state.calls.push(call);
                return {
                    reqId: call.reqId,
                    connectionId: call.connection.id,
                    clientVersion: call.clientVersion ?? null,
                    responseContentType: call.responseContentType,
                    authorization: call.headers.get('authorization'),
                    custom: call.headers.get('x-custom'),
                    host: call.headers.get('host'),
                };
            },
        }),
    );
    app.rpc(
        'waitForAbort',
        defineRpc({
            input: undefined,
            output: undefined,
            async handler(_, call) {
                await untilAborted(call.signal);
                state.aborted.push('waitForAbort');
            },
        }),
    );
    app.rpc(
        'countTo',
        defineOutStreamRpc({
            input: a.object({ max: a.int32() }),
            output: Num,
            async *handler(input) {
                for (let n = 1; n <= input.max; n++) yield { n };
            },
        }),
    );
    app.rpc(
        'failBeforeStream',
        defineOutStreamRpc({
            input: undefined,
            output: Num,
            // eslint-disable-next-line require-yield
            async *handler() {
                throw defineError('PERMISSION_DENIED', {
                    message: 'no access to this channel',
                });
            },
        }),
    );
    app.rpc(
        'failMidStream',
        defineOutStreamRpc({
            input: undefined,
            output: Num,
            async *handler() {
                yield { n: 1 };
                throw defineError('INTERNAL', { message: 'broke mid-stream' });
            },
        }),
    );
    app.rpc(
        'tick',
        defineOutStreamRpc({
            input: undefined,
            output: Num,
            async *handler(_, call) {
                try {
                    let n = 0;
                    while (!call.signal.aborted) {
                        yield { n: n++ };
                        await sleep(5);
                    }
                } finally {
                    state.streamFinished.push('tick');
                }
            },
        }),
    );
    app.rpc(
        'sum',
        defineInStreamRpc({
            input: Num,
            output: Num,
            async handler(input, call) {
                state.calls.push(call);
                let total = 0;
                for await (const item of input) total += item.n;
                return { n: total };
            },
        }),
    );
    app.rpc(
        'echo',
        defineDuplexStreamRpc({
            input: Num,
            output: Num,
            async *handler(input) {
                for await (const item of input) yield { n: item.n * 10 };
            },
        }),
    );
    cleanup = () => app.stop({ graceful: false });
    return {
        app,
        adapter,
        state,
        reported,
        post(
            path: string,
            init: {
                body?: unknown;
                rawBody?: BodyInit;
                headers?: Record<string, string>;
                signal?: AbortSignal;
            } = {},
        ) {
            const body =
                init.rawBody ??
                (init.body === undefined
                    ? undefined
                    : JSON.stringify(init.body));
            return adapter.fetch(
                new Request(`http://localhost${path}`, {
                    method: 'POST',
                    body,
                    headers: {
                        ...(body === undefined
                            ? {}
                            : { 'content-type': 'application/json' }),
                        ...init.headers,
                    },
                    signal: init.signal,
                    // required for a stream body
                    ...(body instanceof ReadableStream
                        ? { duplex: 'half' }
                        : {}),
                } as RequestInit),
            );
        },
        async connect(headers?: Record<string, string>): Promise<string> {
            const res = await adapter.fetch(
                new Request(`http://localhost${adapter.paths.connect}`, {
                    method: 'POST',
                    headers,
                }),
            );
            expect(res.status).toBe(200);
            const body = (await res.json()) as { connectionId: string };
            expect(res.headers.get('arri-connection-id')).toBe(
                body.connectionId,
            );
            return body.connectionId;
        },
        sendMessage(
            connectionId: string,
            msg: ClientMessage,
            seq?: number,
            headers?: Record<string, string>,
        ) {
            return adapter.fetch(
                new Request(`http://localhost${adapter.paths.messages}`, {
                    method: 'POST',
                    body: encodeMessage(msg) as Uint8Array<ArrayBuffer>,
                    headers: {
                        'arri-connection-id': connectionId,
                        ...(seq === undefined
                            ? {}
                            : { 'arri-seq': String(seq) }),
                        ...headers,
                    },
                }),
            );
        },
        disconnect(connectionId: string, headers?: Record<string, string>) {
            return adapter.fetch(
                new Request(`http://localhost${adapter.paths.disconnect}`, {
                    method: 'POST',
                    headers: { 'arri-connection-id': connectionId, ...headers },
                }),
            );
        },
    };
}

function streamStart(reqId: string): ClientMessage {
    return {
        type: 'STREAM_START',
        reqId,
        contentType: 'application/json',
        headers: new ArriHeaders(),
    };
}

function streamData(reqId: string, n: number): ClientMessage {
    return {
        type: 'STREAM_DATA',
        reqId,
        body: textEncoder.encode(JSON.stringify({ n })),
    };
}

function streamEnd(reqId: string): ClientMessage {
    return { type: 'STREAM_END', reqId };
}

interface SseEvent {
    event?: string;
    id?: string;
    data: string;
}

/**
 * Reads SSE events as they arrive
 */
class SseReader {
    private readonly reader: ReadableStreamDefaultReader<Uint8Array>;
    private buffer = '';
    private readonly queue: SseEvent[] = [];
    isDone = false;

    constructor(response: Response) {
        expect(response.status).toBe(200);
        expect(response.headers.get('content-type')).toBe('text/event-stream');
        this.reader = response.body!.getReader();
    }

    async next(): Promise<SseEvent | undefined> {
        while (this.queue.length === 0) {
            if (this.isDone) return undefined;
            const { done, value } = await this.reader.read();
            if (done) {
                this.isDone = true;
                continue;
            }
            this.buffer += textDecoder.decode(value, { stream: true });
            let boundary = this.buffer.indexOf('\n\n');
            while (boundary !== -1) {
                this.queue.push(parseSseBlock(this.buffer.slice(0, boundary)));
                this.buffer = this.buffer.slice(boundary + 2);
                boundary = this.buffer.indexOf('\n\n');
            }
        }
        return this.queue.shift();
    }

    async all(): Promise<SseEvent[]> {
        const events: SseEvent[] = [];
        let event = await this.next();
        while (event) {
            events.push(event);
            event = await this.next();
        }
        return events;
    }

    cancel() {
        return this.reader.cancel();
    }
}

function parseSseBlock(block: string): SseEvent {
    const event: SseEvent = { data: '' };
    const data: string[] = [];
    for (const line of block.split('\n')) {
        const colon = line.indexOf(':');
        const field = line.slice(0, colon);
        const value = line.slice(colon + 1).replace(/^ /, '');
        if (field === 'data') data.push(value);
        if (field === 'event') event.event = value;
        if (field === 'id') event.id = value;
    }
    event.data = data.join('\n');
    return event;
}

describe('routing', () => {
    test('rpc names map to kebab case paths', async () => {
        const { post, adapter } = setup();
        const res = await post('/users/get-user', { body: { id: '1' } });
        expect(res.status).toBe(200);
        expect(res.headers.get('content-type')).toBe('application/json');
        expect(await res.json()).toEqual({ id: '1', name: 'John' });
        expect(adapter.getRoutes().get('/users/get-user')).toBe(
            'users.getUser',
        );
    });

    test('a trailing slash is ignored', async () => {
        const { post } = setup();
        const res = await post('/users/get-user/', { body: { id: '1' } });
        expect(res.status).toBe(200);
    });

    test('prefix', async () => {
        const { post } = setup({ prefix: 'rpc/' });
        expect(
            (await post('/rpc/users/get-user', { body: { id: '1' } })).status,
        ).toBe(200);
        expect(
            (await post('/users/get-user', { body: { id: '1' } })).status,
        ).toBe(404);
    });

    test('custom paths', async () => {
        const { post } = setup({
            getRpcPath: (name) => `/${name}`,
        });
        const res = await post('/users.getUser', { body: { id: '1' } });
        expect(res.status).toBe(200);
    });

    test('unknown paths are 404 from fetch() and undefined from handleRequest()', async () => {
        const { post, adapter } = setup();
        const res = await post('/nope');
        expect(res.status).toBe(404);
        expect(await res.json()).toMatchObject({ code: 'PROCEDURE_NOT_FOUND' });
        expect(
            await adapter.handleRequest(
                new Request('http://localhost/nope', { method: 'POST' }),
            ),
        ).toBeUndefined();
    });

    test('other methods are 405 from fetch() and undefined from handleRequest()', async () => {
        const { adapter } = setup();
        const request = () =>
            new Request('http://localhost/users/get-user', { method: 'GET' });
        const res = await adapter.fetch(request());
        expect(res.status).toBe(405);
        expect(res.headers.get('allow')).toBe('POST');
        expect(await adapter.handleRequest(request())).toBeUndefined();
    });

    test('built-in procedures are routed under /arri/', async () => {
        const { post, adapter } = setup();
        expect(adapter.getRoutes().get('/arri/describe')).toBe('arri.describe');
        const res = await post('/arri/describe');
        expect(res.status).toBe(200);
        expect(await res.json()).toMatchObject({ schemaVersion: '0.1.0' });
    });

    test('the /arri/ path space is reserved', async () => {
        const { app, adapter } = setup({
            getRpcPath: (name) =>
                name === 'sneaky' ? '/arri/describe' : `/${name}`,
        });
        app.rpc(
            'sneaky',
            defineRpc({ input: undefined, output: undefined, handler() {} }),
        );
        await expect(app.start()).rejects.toThrow('reserved');
        expect(adapter.paths).toEqual({
            connect: '/arri/connect',
            messages: '/arri/messages',
            disconnect: '/arri/disconnect',
        });
    });

    test('paths that collide fail at start', async () => {
        const { app } = setup();
        app.rpc(
            'users.get_user',
            defineRpc({ input: undefined, output: undefined, handler() {} }),
        );
        await expect(app.start()).rejects.toThrow(
            'rpcs "users.getUser" and "users.get_user" both map to the HTTP path "/users/get-user"',
        );
    });

    test('procedures registered later are routed', async () => {
        const { app, post } = setup();
        expect(
            (await post('/users/get-user', { body: { id: '1' } })).status,
        ).toBe(200);
        app.rpc(
            'late',
            defineRpc({
                input: undefined,
                output: a.object({ ok: a.boolean() }),
                handler: () => ({ ok: true }),
            }),
        );
        const res = await post('/late');
        expect(await res.json()).toEqual({ ok: true });
    });

    test('httpPath includes the prefix', () => {
        const { adapter } = setup({ prefix: '/api/' });
        expect(adapter.getHttpPath('users.getUser')).toBe(
            '/api/users/get-user',
        );
        expect(adapter.getHttpPath('missing')).toBe(undefined);
        expect(adapter.describe()).toEqual({ prefix: '/api' });
    });

    test('with splitCalls off, input streams are UNIMPLEMENTED and the binding endpoints are gone', async () => {
        const { app, adapter, post } = setup({ splitCalls: false });
        expect(adapter.supportedKinds).toEqual(['unary', 'out_stream']);
        expect(app.getAppDefinition().transports?.http).toEqual({
            supportedKinds: ['unary', 'out_stream'],
        });
        const sum = await post('/sum');
        expect(sum.status).toBe(501);
        expect(await sum.json()).toMatchObject({
            code: 'UNIMPLEMENTED',
            message:
                '"sum" is an input stream, which the server doesn\'t serve over "http". None of the server\'s transports carry it.',
            data: {
                transport: 'http',
                kind: 'in_stream',
                availableTransports: [],
            },
        });
        const echo = await post('/echo');
        expect(await echo.json()).toMatchObject({
            code: 'UNIMPLEMENTED',
            data: { kind: 'duplex_stream' },
        });
        expect(app.connectionCount).toBe(0);
        expect((await post('/arri/connect')).status).toBe(404);
        const res = await post('/users/get-user', { body: { id: '1' } });
        expect(res.status).toBe(200);
    });

    test('with splitCalls off, the error names the transports that do carry the kind', async () => {
        const { app, post } = setup({ splitCalls: false });
        app.transport(new WebSocketAdapter());
        const res = await post('/sum');
        expect(await res.json()).toMatchObject({
            message:
                '"sum" is an input stream, which the server doesn\'t serve over "http". It\'s available over "ws".',
            data: { availableTransports: ['ws'] },
        });
    });
});

describe('browser origins', () => {
    const origin = 'https://app.example.com';

    function preflight(
        adapter: HttpAdapter,
        path: string,
        headers: Record<string, string> = {},
    ) {
        return adapter.fetch(
            new Request(`http://localhost${path}`, {
                method: 'OPTIONS',
                headers: {
                    origin,
                    'access-control-request-method': 'POST',
                    ...headers,
                },
            }),
        );
    }

    test('by default only the server origin and non-browser clients can call', async () => {
        const { adapter, post } = setup();
        // no Origin header: not a browser
        expect(
            (await post('/users/get-user', { body: { id: '1' } })).status,
        ).toBe(200);
        // the server's own origin, whatever the scheme
        for (const self of ['http://localhost', 'https://localhost']) {
            const res = await post('/users/get-user', {
                body: { id: '1' },
                headers: { origin: self },
            });
            expect(res.status).toBe(200);
        }
        // another origin. Sent without a preflight (text/plain), so leaving out CORS headers
        // wouldn't stop the handler from running
        const res = await post('/users/get-user', {
            rawBody: JSON.stringify({ id: '1' }),
            headers: { origin, 'content-type': 'text/plain' },
        });
        expect(res.status).toBe(403);
        expect(await res.json()).toMatchObject({ code: 'PERMISSION_DENIED' });
        expect(res.headers.get('access-control-allow-origin')).toBe(null);
        const pre = await preflight(adapter, '/users/get-user');
        expect(pre.status).toBe(204);
        expect(pre.headers.get('access-control-allow-origin')).toBe(null);
    });

    test('rejected origins only apply to Arri routes', async () => {
        const { adapter, post } = setup();
        const res = await post('/somewhere-else', { headers: { origin } });
        expect(await res.json()).toMatchObject({ code: 'PROCEDURE_NOT_FOUND' });
        expect(
            await adapter.handleRequest(
                new Request('http://localhost/somewhere-else', {
                    method: 'POST',
                    headers: { origin },
                }),
            ),
        ).toBe(undefined);
    });

    test('preflight requests from allowed origins are answered', async () => {
        const { adapter } = setup({
            allowedOrigins: [origin],
            cors: { maxAgeSeconds: 60 },
        });
        for (const path of ['/users/get-user', adapter.paths.connect]) {
            const res = await preflight(adapter, path, {
                'access-control-request-headers': 'content-type, x-api-key',
            });
            expect(res.status).toBe(204);
            expect(res.headers.get('access-control-allow-origin')).toBe(origin);
            expect(res.headers.get('access-control-allow-methods')).toBe(
                'POST',
            );
            // custom headers are defined by the app, so the requested ones are allowed
            expect(res.headers.get('access-control-allow-headers')).toBe(
                'content-type, x-api-key',
            );
            expect(res.headers.get('access-control-max-age')).toBe('60');
            expect(res.headers.get('access-control-allow-credentials')).toBe(
                null,
            );
        }
        // other paths are left to whatever the adapter is mounted in
        expect((await preflight(adapter, '/somewhere-else')).status).toBe(404);
        // so are OPTIONS requests that aren't from browsers
        expect(
            await adapter.handleRequest(
                new Request('http://localhost/users/get-user', {
                    method: 'OPTIONS',
                }),
            ),
        ).toBe(undefined);
    });

    test('origins can be matched by a RegExp or a function', async () => {
        for (const allowedOrigins of [
            [/\.example\.com$/],
            (o: string) => o.endsWith('.example.com'),
        ]) {
            const { post } = setup({ allowedOrigins });
            const allowed = await post('/users/get-user', {
                body: { id: '1' },
                headers: { origin },
            });
            expect(allowed.status).toBe(200);
            expect(allowed.headers.get('access-control-allow-origin')).toBe(
                origin,
            );
            const denied = await post('/users/get-user', {
                body: { id: '1' },
                headers: { origin: 'https://evil.test' },
            });
            expect(denied.status).toBe(403);
            expect(denied.headers.get('vary')).toContain('origin');
        }
    });

    test('responses carry CORS headers, including errors and streams', async () => {
        const { adapter, post } = setup({
            allowedOrigins: '*',
            cors: { exposedHeaders: ['x-request-id'] },
        });
        const responses = [
            await post('/users/get-user', {
                body: { id: '1' },
                headers: { origin },
            }),
            await post('/users/get-user', {
                body: { id: 'missing' },
                headers: { origin },
            }),
            await post('/count-to', {
                body: { max: 2 },
                headers: { origin, accept: 'text/event-stream' },
            }),
            await post('/no-such-procedure', { headers: { origin } }),
            await adapter.fetch(
                new Request(`http://localhost${adapter.paths.connect}`, {
                    method: 'POST',
                    headers: { origin },
                }),
            ),
        ];
        expect(responses.map((res) => res.status)).toEqual([
            200, 404, 200, 404, 200,
        ]);
        for (const res of responses) {
            expect(res.headers.get('access-control-allow-origin')).toBe('*');
            expect(res.headers.get('access-control-expose-headers')).toBe(
                'arri-connection-id, heartbeat-interval, x-request-id',
            );
            await res.body?.cancel();
        }
    });

    test('with credentials, the origin is sent back instead of *', async () => {
        const { adapter, post } = setup({
            allowedOrigins: '*',
            cors: {
                allowCredentials: true,
                allowedHeaders: ['X-Api-Key'],
            },
        });
        const pre = await preflight(adapter, '/users/get-user', {
            'access-control-request-headers': 'x-something-else',
        });
        expect(pre.headers.get('access-control-allow-origin')).toBe(origin);
        expect(pre.headers.get('access-control-allow-credentials')).toBe(
            'true',
        );
        // a configured list replaces the requested headers, and always includes Arri's own
        expect(pre.headers.get('access-control-allow-headers')).toBe(
            'content-type, accept, client-version, last-event-id, arri-connection-id, arri-seq, x-api-key',
        );
        const res = await post('/users/get-user', {
            body: { id: '1' },
            headers: { origin },
        });
        expect(res.headers.get('access-control-allow-origin')).toBe(origin);
        expect(res.headers.get('access-control-allow-credentials')).toBe(
            'true',
        );
    });

    test('an empty prefix is left out of the app definition', () => {
        const { adapter } = setup();
        expect(adapter.describe()).toStrictEqual({ prefix: undefined });
        expect(JSON.stringify(adapter.describe())).toBe('{}');
    });
});

describe('unary calls', () => {
    test('errors use the mapped status and an error body', async () => {
        const { post } = setup();
        const res = await post('/users/get-user', { body: { id: 'missing' } });
        expect(res.status).toBe(404);
        expect(res.headers.get('content-type')).toBe('application/json');
        expect(await res.json()).toMatchObject({
            code: 'NOT_FOUND',
            message: 'user not found',
        });
    });

    test('invalid input is 400', async () => {
        const { post } = setup();
        const res = await post('/users/get-user', { body: { id: 1 } });
        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({ code: 'INVALID_INPUT' });
    });

    test('content type parameters are accepted', async () => {
        const { post } = setup();
        const res = await post('/users/get-user', {
            body: { id: '1' },
            headers: { 'content-type': 'application/json; charset=utf-8' },
        });
        expect(res.status).toBe(200);
    });

    test('text/plain is treated as JSON', async () => {
        const { post } = setup();
        const res = await post('/users/get-user', {
            body: { id: '1' },
            headers: { 'content-type': 'text/plain;charset=UTF-8' },
        });
        expect(res.status).toBe(200);
        expect(res.headers.get('content-type')).toBe('application/json');
        expect(await res.json()).toEqual({ id: '1', name: 'John' });
    });

    test('unsupported content types are 415', async () => {
        const { post } = setup();
        const res = await post('/users/get-user', {
            rawBody: 'id=1',
            headers: { 'content-type': 'application/x-www-form-urlencoded' },
        });
        expect(res.status).toBe(415);
        // e.g. what `curl -d` sends by default. The message says what to send instead
        expect(await res.json()).toMatchObject({
            code: 'UNSUPPORTED_CONTENT_TYPE',
            message:
                '"application/x-www-form-urlencoded" is not a supported content type. Supported content types: application/json',
        });
    });

    test('compressed bodies are 415', async () => {
        const { post } = setup();
        const res = await post('/users/get-user', {
            body: { id: '1' },
            headers: { 'content-encoding': 'gzip' },
        });
        expect(res.status).toBe(415);
    });

    test('an Accept the server cannot produce is 406', async () => {
        const { post } = setup();
        const res = await post('/users/get-user', {
            body: { id: '1' },
            headers: { accept: 'application/xml' },
        });
        expect(res.status).toBe(406);
    });

    test('bodies over maxBodyBytes are 413', async () => {
        const { post } = setup({ maxBodyBytes: 16 });
        const res = await post('/users/get-user', {
            body: { id: 'x'.repeat(100) },
        });
        expect(res.status).toBe(413);
        expect(await res.json()).toMatchObject({ code: 'MESSAGE_TOO_LARGE' });
    });

    test('bodies with a content-length are read whole, and checked against maxBodyBytes first', async () => {
        const { post } = setup({ maxBodyBytes: 64 });
        const fits = JSON.stringify({ id: '1' });
        const ok = await post('/users/get-user', {
            rawBody: fits,
            headers: {
                'content-type': 'application/json',
                'content-length': String(fits.length),
            },
        });
        expect(ok.status).toBe(200);
        expect(await ok.json()).toStrictEqual({ id: '1', name: 'John' });

        const tooLarge = JSON.stringify({ id: 'x'.repeat(100) });
        const res = await post('/users/get-user', {
            rawBody: tooLarge,
            headers: {
                'content-type': 'application/json',
                'content-length': String(tooLarge.length),
            },
        });
        expect(res.status).toBe(413);
    });

    test('chunked bodies over maxBodyBytes are 413', async () => {
        const { post } = setup({ maxBodyBytes: 16 });
        const chunk = new TextEncoder().encode('{"id":"' + 'x'.repeat(10));
        const res = await post('/users/get-user', {
            rawBody: new ReadableStream({
                start(controller) {
                    for (let i = 0; i < 5; i++) controller.enqueue(chunk);
                    controller.close();
                },
            }),
            headers: { 'content-type': 'application/json' },
        });
        expect(res.status).toBe(413);
    });

    test('headers', async () => {
        const { post } = setup();
        const res = await post('/call-info', {
            headers: {
                authorization: 'Bearer abc',
                'x-custom': 'hello',
                'client-version': '1.2.3',
                'req-id': 'abc-123',
            },
        });
        expect(await res.json()).toEqual({
            reqId: 'abc-123',
            connectionId: expect.any(String),
            clientVersion: '1.2.3',
            responseContentType: 'application/json',
            authorization: 'Bearer abc',
            custom: 'hello',
            // protected HTTP headers are not passed through
            host: null,
        });
    });

    test('calls without a req-id are assigned one', async () => {
        const { post } = setup();
        const res = await post('/call-info');
        expect(await res.json()).toMatchObject({ reqId: '0' });
    });

    test('an invalid req-id is 400', async () => {
        const { post } = setup();
        const res = await post('/call-info', { headers: { 'req-id': 'a b' } });
        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({ code: 'PROTOCOL_ERROR' });
    });

    test('header values Arri cannot represent are 400', async () => {
        const { post } = setup();
        const res = await post('/call-info', {
            headers: { 'x-custom': 'caf\u00e9' },
        });
        expect(res.status).toBe(400);
    });

    test('each request is its own connection, closed when the call ends', async () => {
        const { app, post } = setup();
        const closed: string[] = [];
        app.onConnectionClose((event) => closed.push(event.connectionId));
        const first = (await (await post('/call-info')).json()) as {
            connectionId: string;
        };
        const second = (await (await post('/call-info')).json()) as {
            connectionId: string;
        };
        expect(first.connectionId).not.toBe(second.connectionId);
        expect(closed).toEqual([first.connectionId, second.connectionId]);
        expect(app.connectionCount).toBe(0);
    });

    test('aborting the request aborts the handler', async () => {
        const { app, post, state } = setup();
        const controller = new AbortController();
        const res = post('/wait-for-abort', { signal: controller.signal });
        await waitFor(() => app.connectionCount === 1);
        controller.abort();
        expect((await res).status).toBe(499);
        await waitFor(() => state.aborted.length === 1);
        expect(app.connectionCount).toBe(0);
    });
});

describe('output streams', () => {
    test('open streams get HEARTBEAT events at the announced interval', async () => {
        const { post } = setup({ heartbeatIntervalMs: 10 });
        const controller = new AbortController();
        const res = await post('/tick', { signal: controller.signal });
        expect(res.headers.get('heartbeat-interval')).toBe('10');
        const sse = new SseReader(res);
        let heartbeats = 0;
        while (heartbeats < 2) {
            const event = await sse.next();
            if (event?.event === 'HEARTBEAT') heartbeats++;
        }
        controller.abort();
    });

    test('heartbeats can be turned off', async () => {
        const { post } = setup({ heartbeatIntervalMs: null });
        const res = await post('/count-to', { body: { max: 1 } });
        expect(res.headers.get('heartbeat-interval')).toBe(null);
    });

    test('are sent as SSE', async () => {
        const { post } = setup();
        const res = await post('/count-to', {
            body: { max: 3 },
            headers: { accept: 'text/event-stream' },
        });
        expect(res.headers.get('cache-control')).toBe('no-cache');
        expect(await new SseReader(res).all()).toEqual([
            { data: '{"n":1}' },
            { data: '{"n":2}' },
            { data: '{"n":3}' },
            { event: 'STREAM_END', data: '' },
        ]);
    });

    test('text/event-stream does not take part in codec negotiation', async () => {
        const { post } = setup();
        const res = await post('/count-to', {
            body: { max: 1 },
            headers: { accept: 'text/event-stream, application/json' },
        });
        expect((await new SseReader(res).all())[0]).toEqual({
            data: '{"n":1}',
        });
    });

    test('an empty stream still opens before it ends', async () => {
        const { post } = setup();
        const res = await post('/count-to', { body: { max: 0 } });
        expect(await new SseReader(res).all()).toEqual([
            { event: 'STREAM_END', data: '' },
        ]);
    });

    test('an error before the first item is a plain error response', async () => {
        const { post } = setup();
        const res = await post('/fail-before-stream', {
            headers: { accept: 'text/event-stream' },
        });
        expect(res.status).toBe(403);
        expect(res.headers.get('content-type')).toBe('application/json');
        expect(await res.json()).toMatchObject({
            code: 'PERMISSION_DENIED',
            message: 'no access to this channel',
        });
    });

    test('middleware rejecting a stream is a plain HTTP error', async () => {
        const { app, post } = setup();
        app.use((call, next) => {
            if (call.headers.get('authorization') !== 'Bearer ok') {
                throw defineError('UNAUTHENTICATED');
            }
            return next();
        });
        const rejected = await post('/count-to', { body: { max: 1 } });
        expect(rejected.status).toBe(401);
        expect(rejected.headers.get('content-type')).toBe('application/json');
        const allowed = await post('/count-to', {
            body: { max: 1 },
            headers: { authorization: 'Bearer ok' },
        });
        expect((await new SseReader(allowed).all())[0]).toEqual({
            data: '{"n":1}',
        });
    });

    test('an error after the stream starts is an ERROR event', async () => {
        const { post } = setup();
        const res = await post('/fail-mid-stream');
        const events = await new SseReader(res).all();
        expect(events).toHaveLength(2);
        expect(events[0]).toEqual({ data: '{"n":1}' });
        expect(events[1]!.event).toBe('ERROR');
        expect(JSON.parse(events[1]!.data)).toMatchObject({
            code: 'INTERNAL',
            message: 'broke mid-stream',
        });
    });

    test('closing the stream stops the handler and closes the connection', async () => {
        const { app, post, state } = setup();
        const reader = new SseReader(await post('/tick'));
        expect(await reader.next()).toEqual({ data: '{"n":0}' });
        await reader.cancel();
        await waitFor(() => state.streamFinished.length === 1);
        expect(app.connectionCount).toBe(0);
    });

    test('stopping the app ends open streams with UNAVAILABLE', async () => {
        const { app, post } = setup();
        await app.start();
        const reader = new SseReader(await post('/tick'));
        await reader.next();
        await app.stop({ timeoutMs: 20 });
        const events = await reader.all();
        const last = events[events.length - 1]!;
        expect(last.event).toBe('ERROR');
        expect(JSON.parse(last.data)).toMatchObject({ code: 'UNAVAILABLE' });
    });
});

describe('lifecycle', () => {
    test('calls after stop are 503', async () => {
        const { app, post } = setup();
        await app.start();
        await app.stop();
        const res = await post('/users/get-user', { body: { id: '1' } });
        expect(res.status).toBe(503);
        expect(await res.json()).toMatchObject({ code: 'UNAVAILABLE' });
        expect(app.connectionCount).toBe(0);
    });

    test('opening a logical connection after stop is 503', async () => {
        const { app, adapter } = setup();
        await app.start();
        await app.stop();
        const res = await adapter.fetch(
            new Request(`http://localhost${adapter.paths.connect}`, {
                method: 'POST',
            }),
        );
        expect(res.status).toBe(503);
        expect(adapter.logicalConnectionCount).toBe(0);
    });
});

describe('onConnectionOpen', () => {
    test('runs once per request with the request', async () => {
        const opened: { id: string; type: string; auth: string | null }[] = [];
        const { post } = setup({
            onConnectionOpen({ connection, request, type }) {
                opened.push({
                    id: connection.id,
                    type,
                    auth: request.headers.get('authorization'),
                });
            },
        });
        const res = await post('/call-info', {
            headers: { authorization: 'Bearer abc' },
        });
        const body = (await res.json()) as { connectionId: string };
        expect(opened).toEqual([
            { id: body.connectionId, type: 'request', auth: 'Bearer abc' },
        ]);
    });

    test('its data reaches the call, and split calls get the data from their connect request', async () => {
        const { app, post, connect, sendMessage } = setup({
            onConnectionOpen({ connection, request }) {
                connection.data.httpTestAuth =
                    request.headers.get('authorization') ?? undefined;
            },
        });
        const seen: (string | undefined)[] = [];
        app.use((call, next) => {
            seen.push(call.connection.data.httpTestAuth);
            return next();
        });
        await post('/users/get-user', {
            body: { id: '1' },
            headers: { authorization: 'Bearer abc' },
        });
        // the connect request carries no authorization header here, so neither does the call's data
        const id = await connect();
        const output = post('/sum', {
            headers: {
                'arri-connection-id': id,
                'req-id': '1',
                authorization: 'Bearer ignored',
            },
        });
        for (const [seq, msg] of [streamStart('1'), streamEnd('1')].entries()) {
            await sendMessage(id, msg, seq);
        }
        expect((await output).status).toBe(200);
        expect(seen).toEqual(['Bearer abc', undefined]);
    });

    test('an ArriError rejects the request with that error', async () => {
        const { post, state, app } = setup({
            onConnectionOpen() {
                throw defineError('UNAUTHENTICATED', {
                    message: 'missing token',
                });
            },
        });
        const res = await post('/users/get-user', { body: { id: '1' } });
        expect(res.status).toBe(401);
        expect(await res.json()).toMatchObject({
            code: 'UNAUTHENTICATED',
            message: 'missing token',
        });
        expect(state.calls).toHaveLength(0);
        expect(app.connectionCount).toBe(0);
    });

    test('any other error is INTERNAL, its message is not sent, and it goes to onError', async () => {
        const { post, reported } = setup({
            onConnectionOpen() {
                throw new Error('database password is hunter2');
            },
        });
        const res = await post('/users/get-user', { body: { id: '1' } });
        expect(res.status).toBe(500);
        expect(await res.json()).toStrictEqual({
            code: 'INTERNAL',
            message: 'connection setup failed',
        });
        expect(reported).toHaveLength(1);
        expect((reported[0]!.error as Error).message).toBe(
            'database password is hunter2',
        );
        expect(reported[0]!.context).toMatchObject({
            source: 'connection_open',
            transport: 'http',
        });
    });

    test('runs once for a logical connection', async () => {
        const types: string[] = [];
        const { connect, post } = setup({
            onConnectionOpen({ type }) {
                types.push(type);
            },
        });
        const id = await connect();
        await post('/call-info', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        await post('/call-info', {
            headers: { 'arri-connection-id': id, 'req-id': '2' },
        });
        expect(types).toEqual(['logical']);
    });
});

describe('getConnectionIdentity', () => {
    // the user is whoever the "user" header names; anonymous without one
    const options: HttpAdapterOptions = {
        getConnectionIdentity: (request) =>
            request.headers.get('user') ?? undefined,
    };
    const alice = { user: 'alice' };
    const mallory = { user: 'mallory' };

    async function expectUnknownConnection(res: Response) {
        expect(res.status).toBe(404);
        expect(await res.json()).toMatchObject({
            code: 'NOT_FOUND',
            type: 'UNKNOWN_CONNECTION',
        });
    }

    test('requests from whoever opened the connection work', async () => {
        const { connect, post, sendMessage } = setup(options);
        const id = await connect(alice);
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1', ...alice },
        });
        const inputs = [streamStart('1'), streamData('1', 4), streamEnd('1')];
        for (const [seq, msg] of inputs.entries()) {
            expect((await sendMessage(id, msg, seq, alice)).status).toBe(204);
        }
        expect(await (await output).json()).toEqual({ n: 4 });
    });

    test("someone else can't start calls on the connection", async () => {
        const { connect, post, state } = setup(options);
        const id = await connect(alice);
        await expectUnknownConnection(
            await post('/users/get-user', {
                body: { id: '1' },
                headers: {
                    'arri-connection-id': id,
                    'req-id': '1',
                    ...mallory,
                },
            }),
        );
        // anonymous isn't alice either
        await expectUnknownConnection(
            await post('/users/get-user', {
                body: { id: '1' },
                headers: { 'arri-connection-id': id, 'req-id': '2' },
            }),
        );
        expect(state.calls).toHaveLength(0);
    });

    test("someone else can't send input, cancel, or disconnect", async () => {
        const { adapter, connect, post, sendMessage, disconnect } =
            setup(options);
        const id = await connect(alice);
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1', ...alice },
        });
        expect((await sendMessage(id, streamStart('1'), 0, alice)).status).toBe(
            204,
        );
        await expectUnknownConnection(
            await sendMessage(id, streamData('1', 100), 1, mallory),
        );
        // an invalid message from someone else doesn't fail the call
        await expectUnknownConnection(
            await adapter.fetch(
                new Request(`http://localhost${adapter.paths.messages}`, {
                    method: 'POST',
                    body: 'not an arri message',
                    headers: { 'arri-connection-id': id, ...mallory },
                }),
            ),
        );
        await expectUnknownConnection(
            await sendMessage(
                id,
                { type: 'CANCEL', reqId: '1', reason: 'mallory' },
                undefined,
                mallory,
            ),
        );
        // 204 like any unknown connection, but the connection stays open
        expect((await disconnect(id, mallory)).status).toBe(204);
        expect(adapter.logicalConnectionCount).toBe(1);
        // alice's call is unaffected
        expect(
            (await sendMessage(id, streamData('1', 2), 1, alice)).status,
        ).toBe(204);
        expect((await sendMessage(id, streamEnd('1'), 2, alice)).status).toBe(
            204,
        );
        expect(await (await output).json()).toEqual({ n: 2 });
        expect((await disconnect(id, alice)).status).toBe(204);
        expect(adapter.logicalConnectionCount).toBe(0);
    });

    test('anonymous connections are bound too', async () => {
        const { connect, post } = setup(options);
        const id = await connect();
        await expectUnknownConnection(
            await post('/users/get-user', {
                body: { id: '1' },
                headers: { 'arri-connection-id': id, 'req-id': '1', ...alice },
            }),
        );
        const res = await post('/users/get-user', {
            body: { id: '1' },
            headers: { 'arri-connection-id': id, 'req-id': '2' },
        });
        expect(res.status).toBe(200);
    });

    test('an ArriError rejects the request with that error', async () => {
        const { adapter, post } = setup({
            getConnectionIdentity(request) {
                if (!request.headers.get('user')) {
                    throw defineError('UNAUTHENTICATED', {
                        message: 'sign in first',
                    });
                }
                return request.headers.get('user')!;
            },
        });
        const res = await adapter.fetch(
            new Request(`http://localhost${adapter.paths.connect}`, {
                method: 'POST',
            }),
        );
        expect(res.status).toBe(401);
        expect(await res.json()).toMatchObject({
            code: 'UNAUTHENTICATED',
            message: 'sign in first',
        });
        expect(adapter.logicalConnectionCount).toBe(0);
        // calls that aren't on a logical connection don't use it
        expect(
            (await post('/users/get-user', { body: { id: '1' } })).status,
        ).toBe(200);
    });

    test('any other error rejects the request with INTERNAL', async () => {
        const { adapter, reported } = setup({
            getConnectionIdentity() {
                throw new Error('session store is down');
            },
        });
        const res = await adapter.fetch(
            new Request(`http://localhost${adapter.paths.connect}`, {
                method: 'POST',
            }),
        );
        expect(res.status).toBe(500);
        expect(await res.json()).toMatchObject({
            code: 'INTERNAL',
            message: 'failed to identify the request',
        });
        expect(reported.map((r) => r.context.source)).toStrictEqual([
            'connection_identity',
        ]);
    });
});

describe('output backpressure', () => {
    /**
     * An output stream that yields as fast as it's allowed to, up to `cap` items
     */
    function flood(app: ArriApp, cap = 10_000) {
        const state = { produced: 0, finished: false };
        app.rpc(
            'flood',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                async *handler(_, call) {
                    try {
                        while (state.produced < cap && !call.signal.aborted) {
                            state.produced++;
                            yield { n: state.produced };
                        }
                    } finally {
                        state.finished = true;
                    }
                },
            }),
        );
        return state;
    }

    /** Resolves once `state.produced` stops changing */
    async function untilStalled(state: { produced: number }) {
        let last = -1;
        while (state.produced !== last) {
            last = state.produced;
            await sleep(10);
        }
    }

    test('a stream the client is not reading pauses its handler', async () => {
        const { app, post } = setup({
            maxBufferedOutputBytes: 100,
            heartbeatIntervalMs: null,
        });
        const state = flood(app);
        const reader = new SseReader(await post('/flood'));
        await untilStalled(state);
        // each event is about 16 bytes, so roughly 100 bytes of them fit
        expect(state.produced).toBeGreaterThan(3);
        expect(state.produced).toBeLessThan(15);
        const stalledAt = state.produced;
        for (let i = 1; i <= 20; i++) {
            expect(await reader.next()).toEqual({ data: `{"n":${i}}` });
        }
        await untilStalled(state);
        expect(state.produced).toBeGreaterThanOrEqual(stalledAt + 20);
        expect(state.produced).toBeLessThan(stalledAt + 35);
        await reader.cancel();
        await waitFor(() => state.finished);
        expect(app.connectionCount).toBe(0);
    });

    test('a stream that is read to the end gets every item', async () => {
        const { app, post } = setup({ maxBufferedOutputBytes: 100 });
        flood(app, 500);
        const events = await new SseReader(await post('/flood')).all();
        expect(events).toHaveLength(501);
        expect(events[499]).toEqual({ data: '{"n":500}' });
        expect(events[500]).toEqual({ event: 'STREAM_END', data: '' });
    });

    test('heartbeats are skipped while a stream is backed up', async () => {
        const { app, post } = setup({
            maxBufferedOutputBytes: 100,
            heartbeatIntervalMs: 5,
        });
        const state = flood(app);
        const reader = new SseReader(await post('/flood'));
        await untilStalled(state);
        await sleep(30);
        const queued = state.produced;
        const events: SseEvent[] = [];
        for (let i = 0; i < queued; i++) events.push((await reader.next())!);
        expect(events.filter((e) => e.event === 'HEARTBEAT')).toEqual([]);
        await reader.cancel();
    });

    test('a stalled stream does not hold up other calls on its logical connection', async () => {
        const { app, connect, post } = setup({
            maxBufferedOutputBytes: 100,
            heartbeatIntervalMs: null,
        });
        const state = flood(app);
        const id = await connect();
        const stalled = new SseReader(
            await post('/flood', {
                headers: { 'arri-connection-id': id, 'req-id': '1' },
            }),
        );
        await untilStalled(state);
        const other = await post('/count-to', {
            body: { max: 50 },
            headers: { 'arri-connection-id': id, 'req-id': '2' },
        });
        const events = await new SseReader(other).all();
        expect(events).toHaveLength(51);
        await stalled.cancel();
        await waitFor(() => state.finished);
    });

    test('stopping the app ends a stalled stream', async () => {
        const { app, post } = setup({
            maxBufferedOutputBytes: 100,
            heartbeatIntervalMs: null,
        });
        const state = flood(app);
        await app.start();
        const reader = new SseReader(await post('/flood'));
        await untilStalled(state);
        await app.stop({ timeoutMs: 20 });
        await waitFor(() => state.finished);
        const events = await reader.all();
        const last = events[events.length - 1]!;
        expect(last.event).toBe('ERROR');
        expect(JSON.parse(last.data)).toMatchObject({ code: 'UNAVAILABLE' });
    });

    test('null turns it off', async () => {
        const { app, post } = setup({
            maxBufferedOutputBytes: null,
            heartbeatIntervalMs: null,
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
        const reader = new SseReader(await post('/big-flood'));
        await waitFor(() => produced === 1024);
        await reader.cancel();
    });

    test('the limit must be positive', () => {
        expect(() => new HttpAdapter({ maxBufferedOutputBytes: 0 })).toThrow(
            'maxBufferedOutputBytes must be a positive number, or null for no limit. Got 0.',
        );
        expect(
            () => new HttpAdapter({ maxBufferedOutputBytes: Infinity }),
        ).toThrow('Got Infinity.');
        expect(() => new HttpAdapter({ heartbeatIntervalMs: 0 })).toThrow(
            'heartbeatIntervalMs must be a positive number, or null to send no heartbeats. Got 0.',
        );
        expect(
            () => new HttpAdapter({ maxBufferedOutputBytes: Number.NaN }),
        ).toThrow();
    });
});

describe('split calls', () => {
    test('input streams need a logical connection', async () => {
        const { post } = setup();
        const res = await post('/sum', { headers: { 'req-id': '1' } });
        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({
            code: 'PROTOCOL_ERROR',
            message: expect.stringContaining('/arri/connect'),
        });
    });

    test('input stream', async () => {
        const { connect, post, sendMessage, state } = setup();
        const id = await connect();
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        const inputs = [
            streamStart('1'),
            streamData('1', 1),
            streamData('1', 2),
            streamData('1', 3),
            streamEnd('1'),
        ];
        for (const [seq, msg] of inputs.entries()) {
            const res = await sendMessage(id, msg, seq);
            expect(res.status).toBe(204);
        }
        const res = await output;
        expect(res.status).toBe(200);
        expect(await res.json()).toEqual({ n: 6 });
        expect(state.calls[0]!.connection.id).toBe(id);
    });

    test('input can arrive out of order and before the call starts', async () => {
        const { connect, post, sendMessage } = setup();
        const id = await connect();
        const inputs = [
            streamStart('1'),
            streamData('1', 1),
            streamData('1', 2),
            streamData('1', 3),
            streamEnd('1'),
        ];
        const sent = [4, 2, 0, 3, 1].map((seq) =>
            sendMessage(id, inputs[seq]!, seq),
        );
        await sleep(5);
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        expect((await Promise.all(sent)).map((r) => r.status)).toEqual([
            204, 204, 204, 204, 204,
        ]);
        expect(await (await output).json()).toEqual({ n: 6 });
    });

    test('bidirectional stream', async () => {
        const { connect, post, sendMessage } = setup();
        const id = await connect();
        // headers arrive with the first item, so don't wait for the response before sending input
        const output = post('/echo', {
            headers: { 'arri-connection-id': id, 'req-id': '7' },
        });
        await sendMessage(id, streamStart('7'), 0);
        await sendMessage(id, streamData('7', 1), 1);
        const reader = new SseReader(await output);
        expect(await reader.next()).toEqual({ data: '{"n":10}' });
        await sendMessage(id, streamData('7', 2), 2);
        expect(await reader.next()).toEqual({ data: '{"n":20}' });
        await sendMessage(id, streamEnd('7'), 3);
        expect(await reader.all()).toEqual([{ event: 'STREAM_END', data: '' }]);
    });

    test('calls on a logical connection run concurrently', async () => {
        const { connect, post, sendMessage } = setup();
        const id = await connect();
        const first = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': 'a' },
        });
        const second = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': 'b' },
        });
        await sendMessage(id, streamStart('b'), 0);
        await sendMessage(id, streamStart('a'), 0);
        await sendMessage(id, streamData('b', 5), 1);
        await sendMessage(id, streamData('a', 1), 1);
        await sendMessage(id, streamEnd('a'), 2);
        expect(await (await first).json()).toEqual({ n: 1 });
        await sendMessage(id, streamEnd('b'), 2);
        expect(await (await second).json()).toEqual({ n: 5 });
    });

    test('unary calls can use a logical connection', async () => {
        const { connect, post } = setup();
        const id = await connect();
        const res = await post('/call-info', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        expect(await res.json()).toMatchObject({
            connectionId: id,
            reqId: '1',
        });
    });

    test('calls on a logical connection need a req-id', async () => {
        const { connect, post } = setup();
        const id = await connect();
        const res = await post('/call-info', {
            headers: { 'arri-connection-id': id },
        });
        expect(res.status).toBe(400);
    });

    test('a req-id that is in use is rejected without affecting its call', async () => {
        const { connect, post, sendMessage } = setup();
        const id = await connect();
        const first = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        await sleep(5);
        const duplicate = await post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        expect(duplicate.status).toBe(400);
        await sendMessage(id, streamStart('1'), 0);
        await sendMessage(id, streamData('1', 4), 1);
        await sendMessage(id, streamEnd('1'), 2);
        expect(await (await first).json()).toEqual({ n: 4 });
    });

    test('req-ids are not reused on a logical connection', async () => {
        const { connect, post } = setup();
        const id = await connect();
        const headers = { 'arri-connection-id': id, 'req-id': '1' };
        expect((await post('/call-info', { headers })).status).toBe(200);
        const reused = await post('/call-info', { headers });
        expect(reused.status).toBe(400);
        expect(await reused.json()).toMatchObject({ code: 'PROTOCOL_ERROR' });
    });

    test('a sequence number that was already received is 409', async () => {
        const { connect, post, sendMessage } = setup();
        const id = await connect();
        void post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        expect((await sendMessage(id, streamStart('1'), 0)).status).toBe(204);
        const res = await sendMessage(id, streamData('1', 1), 0);
        expect(res.status).toBe(409);
        expect(await res.json()).toMatchObject({ code: 'CONFLICT' });
    });

    test('input without a sequence number is 400', async () => {
        const { connect, sendMessage } = setup();
        const id = await connect();
        const res = await sendMessage(id, streamStart('1'));
        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({
            message: expect.stringContaining('arri-seq'),
        });
    });

    test('invocations cannot be sent as input', async () => {
        const { connect, sendMessage } = setup();
        const id = await connect();
        const res = await sendMessage(id, {
            type: 'INVOCATION',
            rpcName: 'sum',
            reqId: '1',
            headers: new ArriHeaders(),
        });
        expect(res.status).toBe(400);
    });

    test('an unknown connection id is 404', async () => {
        const { post, sendMessage } = setup();
        const res = await post('/sum', {
            headers: { 'arri-connection-id': 'nope', 'req-id': '1' },
        });
        expect(res.status).toBe(404);
        expect(await res.json()).toMatchObject({
            code: 'NOT_FOUND',
            type: 'UNKNOWN_CONNECTION',
        });
        expect((await sendMessage('nope', streamStart('1'), 0)).status).toBe(
            404,
        );
    });

    test('a message that cannot be parsed fails the call', async () => {
        const { connect, post, adapter } = setup();
        const id = await connect();
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        await sleep(5);
        const res = await adapter.fetch(
            new Request(`http://localhost${adapter.paths.messages}`, {
                method: 'POST',
                body: 'ARRIRPC/0 STREAM_DATA\nreq-id: 1\nbad header\n\n',
                headers: { 'arri-connection-id': id, 'arri-seq': '0' },
            }),
        );
        expect(res.status).toBe(400);
        const failed = await output;
        expect(failed.status).toBe(400);
        expect(await failed.json()).toMatchObject({ code: 'PROTOCOL_ERROR' });
    });

    test('invalid input fails the call', async () => {
        const { connect, post, sendMessage } = setup();
        const id = await connect();
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        await sendMessage(id, streamStart('1'), 0);
        await sendMessage(
            id,
            {
                type: 'STREAM_DATA',
                reqId: '1',
                body: textEncoder.encode('{"n":"one"}'),
            },
            1,
        );
        const res = await output;
        expect(res.status).toBe(400);
        expect(await res.json()).toMatchObject({ code: 'INVALID_INPUT' });
    });

    test('CANCEL ends the call and its output request', async () => {
        const { connect, post, sendMessage, adapter } = setup();
        const id = await connect();
        const output = post('/echo', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        await sendMessage(id, streamStart('1'), 0);
        await sendMessage(id, streamData('1', 1), 1);
        const reader = new SseReader(await output);
        await reader.next();
        const res = await sendMessage(id, { type: 'CANCEL', reqId: '1' });
        expect(res.status).toBe(204);
        expect(await reader.all()).toEqual([]);
        // the connection stays open for other calls
        expect(adapter.logicalConnectionCount).toBe(1);
        // input that was still in flight is rejected immediately
        const late = await sendMessage(id, streamData('1', 2), 2);
        expect(late.status).toBe(404);
        expect(await late.json()).toMatchObject({
            message: 'the call with req-id "1" has ended',
        });
    });

    test('aborting the output request cancels only that call', async () => {
        const { connect, post, sendMessage, app } = setup();
        const id = await connect();
        const controller = new AbortController();
        const aborted = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
            signal: controller.signal,
        });
        const other = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '2' },
        });
        await sleep(5);
        controller.abort();
        expect((await aborted).status).toBe(499);
        await sendMessage(id, streamStart('2'), 0);
        await sendMessage(id, streamEnd('2'), 1);
        expect(await (await other).json()).toEqual({ n: 0 });
        expect(app.connectionCount).toBe(1);
    });

    test('input for a call that never starts is rejected after pendingInputTimeoutMs', async () => {
        const { connect, sendMessage } = setup({ pendingInputTimeoutMs: 20 });
        const id = await connect();
        const res = await sendMessage(id, streamStart('1'), 0);
        expect(res.status).toBe(404);
        expect(await res.json()).toMatchObject({ code: 'NOT_FOUND' });
    });

    test('input waiting on a call that ends is rejected', async () => {
        const { connect, post, sendMessage } = setup();
        const id = await connect();
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        // seq 1 waits for seq 0, which is invalid and ends the call
        const waiting = sendMessage(id, streamData('1', 1), 1);
        await sendMessage(id, streamData('1', 1), 0);
        expect((await output).status).toBe(400);
        expect((await waiting).status).toBe(404);
    });

    test('maxBufferedInputMessages', async () => {
        const { connect, sendMessage } = setup({
            maxBufferedInputMessages: 2,
        });
        const id = await connect();
        void sendMessage(id, streamData('1', 1), 1);
        void sendMessage(id, streamData('1', 2), 2);
        await sleep(5);
        const res = await sendMessage(id, streamData('1', 3), 3);
        expect(res.status).toBe(429);
        expect(await res.json()).toMatchObject({ code: 'RATE_LIMITED' });
    });

    test('idle logical connections are closed', async () => {
        const { connect, adapter, app } = setup({
            connectionIdleTimeoutMs: 20,
        });
        const closed: (string | undefined)[] = [];
        app.onConnectionClose((event) => closed.push(event.reason));
        await connect();
        expect(adapter.logicalConnectionCount).toBe(1);
        await waitFor(() => adapter.logicalConnectionCount === 0);
        expect(closed).toEqual(['idle timeout']);
    });

    test('a connection with a call in progress is not idle', async () => {
        const { connect, post, sendMessage, adapter } = setup({
            connectionIdleTimeoutMs: 20,
        });
        const id = await connect();
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        await sleep(60);
        expect(adapter.logicalConnectionCount).toBe(1);
        await sendMessage(id, streamStart('1'), 0);
        await sendMessage(id, streamEnd('1'), 1);
        expect((await output).status).toBe(200);
        await waitFor(() => adapter.logicalConnectionCount === 0);
    });

    test('disconnect closes the connection and ends its calls', async () => {
        const { connect, post, adapter, app } = setup();
        const id = await connect();
        const output = post('/sum', {
            headers: { 'arri-connection-id': id, 'req-id': '1' },
        });
        await sleep(5);
        const res = await adapter.fetch(
            new Request(`http://localhost${adapter.paths.disconnect}`, {
                method: 'POST',
                headers: { 'arri-connection-id': id },
            }),
        );
        expect(res.status).toBe(204);
        expect((await output).status).toBe(503);
        expect(adapter.logicalConnectionCount).toBe(0);
        expect(app.connectionCount).toBe(0);
    });

    test('stopping the app closes logical connections', async () => {
        const { connect, adapter, app } = setup();
        await app.start();
        await connect();
        await app.stop();
        expect(adapter.logicalConnectionCount).toBe(0);
        expect(app.connectionCount).toBe(0);
    });
});

describe('over a real server', () => {
    async function serve(options?: HttpAdapterOptions) {
        const ctx = setup(options);
        const server = srvxServe({
            fetch: (request) => ctx.adapter.fetch(request),
            port: 0,
            hostname: '127.0.0.1',
            silent: true,
            gracefulShutdown: false,
        });
        await server.ready();
        const stopApp = cleanup!;
        cleanup = async () => {
            await stopApp();
            await server.close(true);
        };
        return { ...ctx, url: server.url!.replace(/\/$/, '') };
    }

    test('unary', async () => {
        const { url } = await serve();
        const res = await fetch(`${url}/users/get-user`, {
            method: 'POST',
            // no content-type: fetch sends text/plain
            body: JSON.stringify({ id: '5' }),
        });
        expect(res.status).toBe(200);
        expect(await res.json()).toEqual({ id: '5', name: 'John' });
    });

    test('SSE', async () => {
        const { url } = await serve();
        const res = await fetch(`${url}/count-to`, {
            method: 'POST',
            body: JSON.stringify({ max: 2 }),
            headers: {
                'content-type': 'application/json',
                accept: 'text/event-stream',
            },
        });
        expect(await new SseReader(res).all()).toEqual([
            { data: '{"n":1}' },
            { data: '{"n":2}' },
            { event: 'STREAM_END', data: '' },
        ]);
    });

    test('the client going away stops an output stream', async () => {
        const { url, state, app } = await serve();
        const controller = new AbortController();
        const res = await fetch(`${url}/tick`, {
            method: 'POST',
            signal: controller.signal,
        });
        const reader = new SseReader(res);
        await reader.next();
        controller.abort();
        await waitFor(() => state.streamFinished.length === 1);
        await waitFor(() => app.connectionCount === 0);
    });

    test('split call', async () => {
        const { url } = await serve();
        const connected = await fetch(`${url}/arri/connect`, {
            method: 'POST',
        });
        const { connectionId } = (await connected.json()) as {
            connectionId: string;
        };
        const output = fetch(`${url}/sum`, {
            method: 'POST',
            headers: { 'arri-connection-id': connectionId, 'req-id': '1' },
        });
        const inputs = [
            streamStart('1'),
            streamData('1', 20),
            streamData('1', 22),
            streamEnd('1'),
        ];
        const sent = await Promise.all(
            inputs.map((msg, seq) =>
                fetch(`${url}/arri/messages`, {
                    method: 'POST',
                    body: encodeMessage(msg) as Uint8Array<ArrayBuffer>,
                    headers: {
                        'arri-connection-id': connectionId,
                        'arri-seq': String(seq),
                    },
                }),
            ),
        );
        expect(sent.map((r) => r.status)).toEqual([204, 204, 204, 204]);
        expect(await (await output).json()).toEqual({ n: 42 });
    });
    test('a client that stops reading pauses its stream', async () => {
        const { app, url } = await serve({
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
        const { port } = new URL(url);
        const socket = connectTcp(Number(port), '127.0.0.1');
        await new Promise<void>((resolve) => socket.once('connect', resolve));
        socket.pause();
        socket.write(
            [
                'POST /flood-large HTTP/1.1',
                'Host: 127.0.0.1',
                'Content-Length: 0',
                '',
                '',
            ].join('\r\n'),
        );
        await waitFor(() => state.produced > 0);
        let last = -1;
        while (state.produced !== last) {
            last = state.produced;
            await sleep(50);
        }
        // what's left is the operating system's socket buffers
        expect(state.produced).toBeLessThan(cap / 10);
        socket.destroy();
        await waitFor(() => state.finished);
    });
});
