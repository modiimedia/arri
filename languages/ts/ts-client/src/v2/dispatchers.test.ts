import { createServer, IncomingMessage, ServerResponse } from 'node:http';
import { AddressInfo } from 'node:net';
import { Readable } from 'node:stream';

import { a } from '@arrirpc/schema';
import nodeAdapter from 'crossws/adapters/node';

// TODO: import from @arrirpc/server once v2 is its default export
import { ArriApp } from '../../../ts-server/src/v2/core';
import { defineError } from '../../../ts-server/src/v2/errors';
import {
    defineDuplexStreamRpc,
    defineInStreamRpc,
    defineOutStreamRpc,
    defineRpc,
} from '../../../ts-server/src/v2/rpc';
import { ArriService } from '../../../ts-server/src/v2/service';
import {
    HttpAdapter,
    HttpAdapterOptions,
} from '../../../ts-server/src/v2/transport_http';
import { WebSocketAdapter } from '../../../ts-server/src/v2/transport_ws';
import {
    callDuplexStream,
    callInStream,
    callOutStream,
    callUnary,
    ProcedureCodec,
} from './calls';
import { RpcDispatcher } from './dispatcher';
import { HttpDispatcher } from './dispatcher_http';
import { WsDispatcher } from './dispatcher_ws';
import { ArriClientError } from './errors';
import { textDecoder, textEncoder } from './utils';

interface Num {
    n: number;
}

function json<TIn, TOut>(rpcName: string): ProcedureCodec<TIn, TOut> {
    return {
        rpcName,
        encodeInput: (input) =>
            input === undefined
                ? undefined
                : textEncoder.encode(JSON.stringify(input)),
        decodeOutput: (body) =>
            body ? JSON.parse(textDecoder.decode(body)) : undefined,
    };
}

function sleep(ms: number) {
    return new Promise((res) => setTimeout(res, ms));
}

async function waitFor(predicate: () => boolean, timeoutMs = 1000) {
    const start = Date.now();
    while (!predicate()) {
        if (Date.now() - start > timeoutMs) throw new Error('timed out');
        await sleep(2);
    }
}

async function expectError(
    promise: Promise<unknown>,
    expected: Partial<ArriClientError>,
) {
    const err = await promise.then(
        () => undefined,
        (e: unknown) => e,
    );
    expect(err).toBeInstanceOf(ArriClientError);
    expect(err).toMatchObject(expected);
    return err as ArriClientError;
}

const NumSchema = a.object({ n: a.int32() });

/**
 * A v2 server with HTTP and WebSockets on one port
 */
async function serve(httpOptions?: HttpAdapterOptions) {
    const app = new ArriApp();
    const http = new HttpAdapter(httpOptions);
    const ws = new WebSocketAdapter();
    app.transport(http);
    app.transport(ws);
    const state = { streamsFinished: 0, inputsSeen: [] as number[] };

    app.rpc(
        'echo',
        defineRpc({
            input: NumSchema,
            output: NumSchema,
            handler: (input) => input,
        }),
    );
    app.rpc(
        'ping',
        defineRpc({ input: undefined, output: undefined, handler() {} }),
    );
    app.rpc(
        'whoami',
        defineRpc({
            input: undefined,
            output: a.object({
                authorization: a.nullable(a.string()),
                transport: a.string(),
            }),
            handler: (_, call) => ({
                authorization: call.headers.get('authorization'),
                transport: call.transport,
            }),
        }),
    );
    app.rpc(
        'users.getUser',
        defineRpc({
            input: undefined,
            output: undefined,
            handler() {
                throw defineError('NOT_FOUND', {
                    message: 'no such user',
                    type: 'USER_NOT_FOUND',
                    data: { id: '1' },
                });
            },
        }),
    );
    app.rpc(
        'waitForever',
        defineRpc({
            input: undefined,
            output: undefined,
            handler: (_, call) =>
                new Promise<void>((res) =>
                    call.signal.addEventListener('abort', () => res()),
                ),
        }),
    );
    app.rpc(
        'countTo',
        defineOutStreamRpc({
            input: a.object({ max: a.int32() }),
            output: NumSchema,
            async *handler(input) {
                for (let n = 1; n <= input.max; n++) yield { n };
            },
        }),
    );
    app.rpc(
        'failMidStream',
        defineOutStreamRpc({
            input: undefined,
            output: NumSchema,
            async *handler() {
                yield { n: 1 };
                throw defineError('INTERNAL', { message: 'broke' });
            },
        }),
    );
    app.rpc(
        'tick',
        defineOutStreamRpc({
            input: undefined,
            output: NumSchema,
            async *handler(_, call) {
                try {
                    let n = 0;
                    while (!call.signal.aborted) {
                        yield { n: n++ };
                        await sleep(5);
                    }
                } finally {
                    state.streamsFinished++;
                }
            },
        }),
    );
    app.rpc(
        'sum',
        defineInStreamRpc({
            input: NumSchema,
            output: NumSchema,
            async handler(input) {
                let n = 0;
                for await (const item of input) {
                    state.inputsSeen.push(item.n);
                    n += item.n;
                }
                return { n };
            },
        }),
    );
    app.rpc(
        'first',
        defineInStreamRpc({
            input: NumSchema,
            output: NumSchema,
            async handler(input) {
                for await (const item of input) return item;
                return { n: -1 };
            },
        }),
    );
    app.rpc(
        'times10',
        defineDuplexStreamRpc({
            input: NumSchema,
            output: NumSchema,
            async *handler(input) {
                for await (const item of input) yield { n: item.n * 10 };
            },
        }),
    );
    const secure = new ArriService('secure');
    secure.use((call, next) => {
        if (call.headers.get('authorization') !== 'Bearer ok') {
            throw defineError('UNAUTHENTICATED', { message: 'bad token' });
        }
        return next();
    });
    secure.rpc(
        'sum',
        defineInStreamRpc({
            input: NumSchema,
            output: NumSchema,
            async handler(input) {
                let n = 0;
                for await (const item of input) n += item.n;
                return { n };
            },
        }),
    );
    app.service(secure);

    const wsNode = nodeAdapter({ hooks: ws.hooks });
    const server = createServer(toNodeHandler((req) => http.fetch(req)));
    server.on('upgrade', (req, socket, head) => {
        void wsNode.handleUpgrade(req, socket, head);
    });
    await new Promise<void>((res) => server.listen(0, '127.0.0.1', res));
    const { port } = server.address() as AddressInfo;
    await app.start();
    return {
        app,
        state,
        port,
        async close() {
            await app.stop({ graceful: false });
            await wsNode.closeAll?.();
            server.closeAllConnections();
            await new Promise((res) => server.close(res));
        },
    };
}

/**
 * Bridges Node's HTTP server to a fetch handler, the way srvx and similar libraries do
 */
function toNodeHandler(handler: (request: Request) => Promise<Response>) {
    return async (req: IncomingMessage, res: ServerResponse) => {
        const controller = new AbortController();
        res.on('close', () => {
            if (!res.writableFinished) controller.abort();
        });
        const headers = new Headers();
        for (const [key, value] of Object.entries(req.headers)) {
            if (value === undefined) continue;
            headers.set(key, Array.isArray(value) ? value.join(', ') : value);
        }
        const hasBody = req.method !== 'GET' && req.method !== 'HEAD';
        const response = await handler(
            new Request(`http://${req.headers.host}${req.url}`, {
                method: req.method,
                headers,
                body: hasBody
                    ? (Readable.toWeb(req) as unknown as ReadableStream)
                    : undefined,
                signal: controller.signal,
                duplex: 'half',
            } as RequestInit),
        );
        res.writeHead(response.status, Object.fromEntries(response.headers));
        res.flushHeaders();
        if (!response.body) {
            res.end();
            return;
        }
        const reader = response.body.getReader();
        res.on('close', () => void reader.cancel().catch(() => {}));
        try {
            while (true) {
                const { done, value } = await reader.read();
                if (done) break;
                res.write(value);
            }
        } catch {
            // the client went away
        }
        res.end();
    };
}

let cleanup: (() => Promise<void>)[] = [];
afterEach(async () => {
    for (const fn of cleanup.reverse()) await fn();
    cleanup = [];
});

async function setup(
    transport: 'http' | 'ws',
    httpOptions?: HttpAdapterOptions,
) {
    const server = await serve(httpOptions);
    const dispatcher: RpcDispatcher =
        transport === 'http'
            ? new HttpDispatcher({ baseUrl: `http://127.0.0.1:${server.port}` })
            : new WsDispatcher({ url: `ws://127.0.0.1:${server.port}` });
    cleanup.push(server.close, () => dispatcher.close());
    return { ...server, dispatcher };
}

describe.each(['http', 'ws'] as const)('%s dispatcher', (transport) => {
    test('unary', async () => {
        const { dispatcher } = await setup(transport);
        expect(
            await callUnary(dispatcher, json<Num, Num>('echo'), { n: 5 }),
        ).toEqual({ n: 5 });
        expect(
            await callUnary(dispatcher, json('ping'), undefined),
        ).toBeUndefined();
    });

    test('concurrent calls', async () => {
        const { dispatcher } = await setup(transport);
        const results = await Promise.all(
            Array.from({ length: 20 }, (_, n) =>
                callUnary(dispatcher, json<Num, Num>('echo'), { n }),
            ),
        );
        expect(results.map((r) => r.n)).toEqual(
            Array.from({ length: 20 }, (_, n) => n),
        );
    });

    test('custom headers reach the handler on every transport', async () => {
        const { dispatcher } = await setup(transport);
        expect(
            await callUnary(dispatcher, json('whoami'), undefined, {
                headers: { authorization: 'Bearer abc' },
            }),
        ).toEqual({ authorization: 'Bearer abc', transport });
    });

    test('errors from the server', async () => {
        const { dispatcher } = await setup(transport);
        const err = await expectError(
            callUnary(dispatcher, json('users.getUser'), undefined),
            {
                code: 'NOT_FOUND',
                message: 'no such user',
                type: 'USER_NOT_FOUND',
                data: { id: '1' },
            },
        );
        expect(err.httpStatus).toBe(transport === 'http' ? 404 : undefined);
        await expectError(
            callUnary(dispatcher, json<unknown, Num>('echo'), { n: 'one' }),
            { code: 'INVALID_INPUT' },
        );
        await expectError(callUnary(dispatcher, json('nope'), undefined), {
            code: 'PROCEDURE_NOT_FOUND',
        });
    });

    test('aborting the signal cancels the call', async () => {
        const { dispatcher, app } = await setup(transport);
        const controller = new AbortController();
        const call = callUnary(dispatcher, json('waitForever'), undefined, {
            signal: controller.signal,
        });
        await sleep(20);
        controller.abort();
        await expectError(call, { code: 'CANCELLED' });
        // the server let go of the call too
        await waitFor(() =>
            transport === 'http' ? app.connectionCount === 0 : true,
        );
    });

    describe('output streams', () => {
        test('every item, then the end', async () => {
            const { dispatcher } = await setup(transport);
            const items: Num[] = [];
            for await (const item of callOutStream(
                dispatcher,
                json<{ max: number }, Num>('countTo'),
                { max: 3 },
            )) {
                items.push(item);
            }
            expect(items).toEqual([{ n: 1 }, { n: 2 }, { n: 3 }]);
        });

        test('an empty stream', async () => {
            const { dispatcher } = await setup(transport);
            const items: Num[] = [];
            for await (const item of callOutStream(
                dispatcher,
                json<{ max: number }, Num>('countTo'),
                { max: 0 },
            )) {
                items.push(item);
            }
            expect(items).toEqual([]);
        });

        test('an error mid-stream', async () => {
            const { dispatcher } = await setup(transport);
            const items: Num[] = [];
            const iterate = async () => {
                for await (const item of callOutStream(
                    dispatcher,
                    json<undefined, Num>('failMidStream'),
                    undefined,
                )) {
                    items.push(item);
                }
            };
            await expectError(iterate(), {
                code: 'INTERNAL',
                message: 'broke',
            });
            expect(items).toEqual([{ n: 1 }]);
        });

        test('breaking out of the loop cancels the call', async () => {
            const { dispatcher, state } = await setup(transport);
            for await (const item of callOutStream(
                dispatcher,
                json<undefined, Num>('tick'),
                undefined,
            )) {
                if (item.n === 2) break;
            }
            await waitFor(() => state.streamsFinished === 1);
        });

        test('cancel() ends iteration with CANCELLED', async () => {
            const { dispatcher, state } = await setup(transport);
            const stream = callOutStream(
                dispatcher,
                json<undefined, Num>('tick'),
                undefined,
            );
            const iterate = async () => {
                for await (const item of stream) {
                    if (item.n === 1) stream.cancel();
                }
            };
            await expectError(iterate(), { code: 'CANCELLED' });
            await waitFor(() => state.streamsFinished === 1);
        });
    });

    describe('input streams', () => {
        test('send, end, result', async () => {
            const { dispatcher, state } = await setup(transport);
            const call = callInStream(dispatcher, json<Num, Num>('sum'));
            for (const n of [1, 2, 3, 4]) await call.send({ n });
            expect(await call.end()).toEqual({ n: 10 });
            expect(state.inputsSeen).toEqual([1, 2, 3, 4]);
        });

        test('items sent without waiting arrive in order', async () => {
            const { dispatcher, state } = await setup(transport);
            const call = callInStream(dispatcher, json<Num, Num>('sum'));
            const sends = Array.from({ length: 30 }, (_, n) =>
                call.send({ n }),
            );
            const total = call.end();
            await Promise.all(sends);
            expect(await total).toEqual({ n: 435 });
            expect(state.inputsSeen).toEqual(
                Array.from({ length: 30 }, (_, n) => n),
            );
        });

        test('the server may respond before the input ends', async () => {
            const { dispatcher } = await setup(transport);
            const call = callInStream(dispatcher, json<Num, Num>('first'));
            await call.send({ n: 7 });
            expect(await call.result).toEqual({ n: 7 });
            expect(await call.end()).toEqual({ n: 7 });
        });

        test('middleware rejecting the call', async () => {
            const { dispatcher } = await setup(transport);
            const call = callInStream(dispatcher, json<Num, Num>('secure.sum'));
            await expectError(call.result, {
                code: 'UNAUTHENTICATED',
                message: 'bad token',
            });
            const ok = callInStream(dispatcher, json<Num, Num>('secure.sum'), {
                headers: { authorization: 'Bearer ok' },
            });
            await ok.send({ n: 2 });
            expect(await ok.end()).toEqual({ n: 2 });
        });

        test('cancel', async () => {
            const { dispatcher } = await setup(transport);
            const call = callInStream(dispatcher, json<Num, Num>('sum'));
            await call.send({ n: 1 });
            call.cancel('changed my mind');
            await expectError(call.result, {
                code: 'CANCELLED',
                message: 'changed my mind',
            });
        });
    });

    test('bidirectional stream', async () => {
        const { dispatcher } = await setup(transport);
        const call = callDuplexStream(dispatcher, json<Num, Num>('times10'));
        const iterator = call[Symbol.asyncIterator]();
        await call.send({ n: 1 });
        expect((await iterator.next()).value).toEqual({ n: 10 });
        await call.send({ n: 2 });
        expect((await iterator.next()).value).toEqual({ n: 20 });
        await call.end();
        expect((await iterator.next()).done).toBe(true);
    });

    test('the dispatcher reconnects after close()', async () => {
        const { dispatcher } = await setup(transport);
        const call = callInStream(dispatcher, json<Num, Num>('sum'));
        await call.send({ n: 1 });
        await dispatcher.close();
        await expectError(call.result, { code: 'CANCELLED' });
        expect(
            await callUnary(dispatcher, json<Num, Num>('echo'), { n: 3 }),
        ).toEqual({ n: 3 });
        const again = callInStream(dispatcher, json<Num, Num>('sum'));
        await again.send({ n: 4 });
        expect(await again.end()).toEqual({ n: 4 });
    });

    test('an unreachable server is a CONNECTION_ERROR', async () => {
        const dispatcher: RpcDispatcher =
            transport === 'http'
                ? new HttpDispatcher({ baseUrl: 'http://127.0.0.1:1' })
                : new WsDispatcher({ url: 'ws://127.0.0.1:1' });
        await expectError(
            callUnary(dispatcher, json<Num, Num>('echo'), { n: 1 }),
            { code: 'CONNECTION_ERROR' },
        );
    });
});

describe('http dispatcher', () => {
    test('an expired logical connection is replaced without failing the call', async () => {
        const { dispatcher } = await setup('http', {
            connectionIdleTimeoutMs: 20,
        });
        const first = callInStream(dispatcher, json<Num, Num>('sum'));
        await first.send({ n: 1 });
        expect(await first.end()).toEqual({ n: 1 });
        await sleep(60);
        const second = callInStream(dispatcher, json<Num, Num>('sum'));
        await second.send({ n: 2 });
        expect(await second.end()).toEqual({ n: 2 });
    });

    test('a non-Arri error response is mapped from its status', async () => {
        const dispatcher = new HttpDispatcher({
            baseUrl: 'http://example.test',
            fetch: () =>
                Promise.resolve(
                    new Response('<h1>Bad Gateway</h1>', {
                        status: 502,
                        statusText: 'Bad Gateway',
                    }),
                ),
        });
        const err = await expectError(
            callUnary(dispatcher, json<Num, Num>('echo'), { n: 1 }),
            { code: 'UNAVAILABLE', httpStatus: 502 },
        );
        expect(err.responseBody).toBe('<h1>Bad Gateway</h1>');
    });
});
