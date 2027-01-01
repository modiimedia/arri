import { createServer } from 'node:http';
import type { AddressInfo } from 'node:net';

import { encodeMessage, RPC_KINDS } from '@arrirpc/core';
import { a } from '@arrirpc/schema';
import {
    ArriApp,
    ArriService,
    defineDuplexStreamRpc,
    defineError,
    defineInStreamRpc,
    defineOutStreamRpc,
    defineRpc,
    defineStreamItem,
    HttpAdapter,
    HttpAdapterOptions,
    WebSocketAdapter,
    WebSocketAdapterOptions,
} from '@arrirpc/server';
import { serve as serveApp } from '@arrirpc/server/serve';
import nodeAdapter from 'crossws/adapters/node';

import { ArriClientConfig, ArriClientContext, ProcedureCodec } from './client';
import { DispatcherSetup, failedCall, RpcDispatcher } from './dispatcher';
import { HttpDispatcher } from './dispatcher_http';
import { WEBSOCKET_SUBPROTOCOL, WsDispatcher } from './dispatcher_ws';
import { ArriClientError } from './errors';
import { textDecoder, textEncoder } from './utils';

interface Num {
    n: number;
}

const everyKind = { supportedKinds: [...RPC_KINDS] };

/** The test servers' transports, in the order their app definitions list them */
const servedTransports = { http: everyKind, ws: everyKind };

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
async function serve(
    httpOptions?: HttpAdapterOptions,
    wsOptions?: WebSocketAdapterOptions,
) {
    const app = new ArriApp();
    const http = new HttpAdapter(httpOptions);
    const ws = new WebSocketAdapter(wsOptions);
    app.transport(http);
    app.transport(ws);
    const state = {
        streamsFinished: 0,
        inputsSeen: [] as number[],
        resumeAttempts: [] as {
            lastMsgId: string | undefined;
            attempt: string | undefined;
        }[],
        forbiddenAttempts: 0,
        slowPairAttempts: 0,
        waitForeverAborted: 0,
    };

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
                transport: call.connection.transport,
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
                    call.signal.addEventListener('abort', () => {
                        state.waitForeverAborted++;
                        res();
                    }),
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
        'first10',
        defineDuplexStreamRpc({
            input: NumSchema,
            output: NumSchema,
            async *handler(input) {
                for await (const item of input) {
                    yield { n: item.n * 10 };
                    return;
                }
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
    app.rpc(
        'resumable',
        defineOutStreamRpc({
            input: a.object({ total: a.int32(), perConnection: a.int32() }),
            output: NumSchema,
            async *handler(input, call) {
                state.resumeAttempts.push({
                    lastMsgId: call.lastMsgId,
                    attempt: call.headers.get('x-attempt') ?? undefined,
                });
                let n =
                    call.lastMsgId === undefined
                        ? 0
                        : Number(call.lastMsgId) + 1;
                for (let sent = 0; n < input.total; n++, sent++) {
                    if (sent === input.perConnection) {
                        throw defineError('UNAVAILABLE', {
                            message: 'try another server',
                        });
                    }
                    yield defineStreamItem({ n }, { msgId: String(n) });
                }
            },
        }),
    );
    app.rpc(
        'forbiddenStream',
        defineOutStreamRpc({
            input: undefined,
            output: NumSchema,
            async *handler() {
                state.forbiddenAttempts++;
                yield { n: 1 };
                throw defineError('PERMISSION_DENIED', { message: 'no' });
            },
        }),
    );
    app.rpc(
        'slowPair',
        defineOutStreamRpc({
            input: a.object({ pauseMs: a.int32() }),
            output: NumSchema,
            async *handler(input) {
                state.slowPairAttempts++;
                yield { n: 1 };
                await sleep(input.pauseMs);
                yield { n: 2 };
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

    const server = serveApp(app, {
        port: 0,
        hostname: '127.0.0.1',
        silent: true,
        gracefulShutdown: false,
    });
    await server.ready();
    const port = Number(new URL(server.url!).port);
    await app.start();
    return {
        app,
        http,
        state,
        port,
        async close() {
            await app.stop({ graceful: false });
            await server.close(true);
        },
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
    config: ArriClientConfig = {},
) {
    const server = await serve(httpOptions);
    const ctx = new ArriClientContext(
        {
            baseUrl: `http://127.0.0.1:${server.port}`,
            transport,
            ...config,
        },
        { transports: servedTransports },
    );
    cleanup.push(server.close, () => ctx.close());
    return { ...server, ctx };
}

describe.each(['http', 'ws'] as const)('%s timeouts', (transport) => {
    test('a unary call that takes too long fails with TIMEOUT and is cancelled on the server', async () => {
        const errors: string[] = [];
        const { ctx, state } = await setup(transport, undefined, {
            onError: (err) => errors.push(err.code),
        });
        const started = Date.now();
        await expect(
            ctx.unary(json('waitForever'), undefined, { timeoutMs: 50 }),
        ).rejects.toMatchObject({
            code: 'TIMEOUT',
            message: 'the call did not finish within 50ms',
        });
        expect(Date.now() - started).toBeGreaterThanOrEqual(45);
        await waitFor(() => state.waitForeverAborted === 1);
        expect(errors).toEqual(['TIMEOUT']);
    });

    test('the client timeout applies to every call, and a call can override it', async () => {
        const { ctx } = await setup(transport, undefined, { timeoutMs: 50 });
        await expect(
            ctx.unary(json('waitForever'), undefined),
        ).rejects.toMatchObject({ code: 'TIMEOUT' });
        // calls that finish in time are unaffected
        expect(await ctx.unary(json<Num, Num>('echo'), { n: 1 })).toEqual({
            n: 1,
        });
        // null turns the client's timeout off for this call
        const controller = new AbortController();
        const untimed = ctx.unary(json('waitForever'), undefined, {
            timeoutMs: null,
            signal: controller.signal,
        });
        await sleep(120);
        controller.abort();
        await expect(untimed).rejects.toMatchObject({ code: 'CANCELLED' });
        // a longer timeout for one call
        const longer = ctx.unary(json('waitForever'), undefined, {
            timeoutMs: 150,
        });
        const started = Date.now();
        await expect(longer).rejects.toMatchObject({ code: 'TIMEOUT' });
        expect(Date.now() - started).toBeGreaterThanOrEqual(140);
    });

    test('an input stream times out if its result has not arrived', async () => {
        const { ctx } = await setup(transport);
        const call = ctx.inStream(json<Num, Num>('sum'), { timeoutMs: 50 });
        await call.send({ n: 1 });
        // never ended
        await expect(call.result).rejects.toMatchObject({ code: 'TIMEOUT' });
        const timeout = await call.result.catch((err: unknown) => err);
        // the call is over, so more input gets the error the call failed with
        await expect(call.send({ n: 2 })).rejects.toBe(timeout);
    });

    test('an input stream that finishes in time is unaffected', async () => {
        const { ctx } = await setup(transport, undefined, { timeoutMs: 500 });
        const call = ctx.inStream(json<Num, Num>('sum'));
        await call.send({ n: 1 });
        await call.send({ n: 2 });
        expect(await call.end()).toEqual({ n: 3 });
    });

    test('output streams have no timeout', async () => {
        const { ctx } = await setup(transport, undefined, { timeoutMs: 20 });
        const items: number[] = [];
        for await (const item of ctx.outStream(
            json<{ max: number }, Num>('countTo'),
            {
                max: 3,
            },
        )) {
            items.push(item.n);
            await sleep(30);
        }
        expect(items).toEqual([1, 2, 3]);
    });
});

describe.each(['http', 'ws'] as const)(
    '%s sending once a call is over',
    (transport) => {
        test('send() after end() fails with STREAM_CLOSED', async () => {
            const { ctx } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('sum'));
            await call.send({ n: 1 });
            expect(await call.end()).toEqual({ n: 1 });
            await expectError(call.send({ n: 2 }), {
                code: 'STREAM_CLOSED',
                message: 'send() was called after end()',
            });
            // ending again does nothing
            await call.end();
        });

        test('send() after the server responded fails with STREAM_CLOSED', async () => {
            const { ctx } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('first'));
            await call.send({ n: 7 });
            expect(await call.result).toEqual({ n: 7 });
            await expectError(call.send({ n: 8 }), {
                code: 'STREAM_CLOSED',
                message: 'the server already finished the call',
            });
            // end() still gives the result
            expect(await call.end()).toEqual({ n: 7 });
        });

        test('send() after the call failed rejects with the same error', async () => {
            const { ctx } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('secure.sum'));
            const failure = await call.result.catch((err: unknown) => err);
            expect(failure).toMatchObject({ code: 'UNAUTHENTICATED' });
            await expect(call.send({ n: 1 })).rejects.toBe(failure);
            await expect(call.end()).rejects.toBe(failure);
        });

        test('send() after cancel() rejects with CANCELLED', async () => {
            const { ctx } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('sum'));
            await call.send({ n: 1 });
            call.cancel('changed my mind');
            const failure = await call.result.catch((err: unknown) => err);
            expect(failure).toMatchObject({ code: 'CANCELLED' });
            await expect(call.send({ n: 2 })).rejects.toBe(failure);
        });

        test('a bidirectional stream the server finished rejects input with STREAM_CLOSED', async () => {
            const { ctx } = await setup(transport);
            const call = ctx.duplexStream(json<Num, Num>('first10'));
            await call.send({ n: 1 });
            const items: number[] = [];
            for await (const item of call) items.push(item.n);
            expect(items).toEqual([10]);
            await expectError(call.send({ n: 2 }), { code: 'STREAM_CLOSED' });
        });
    },
);

describe.each(['http', 'ws'] as const)('%s dispatcher', (transport) => {
    test('unary', async () => {
        const { ctx } = await setup(transport);
        expect(await ctx.unary(json<Num, Num>('echo'), { n: 5 })).toEqual({
            n: 5,
        });
        expect(await ctx.unary(json('ping'), undefined)).toBeUndefined();
    });

    test('concurrent calls', async () => {
        const { ctx } = await setup(transport);
        const results = await Promise.all(
            Array.from({ length: 20 }, (_, n) =>
                ctx.unary(json<Num, Num>('echo'), { n }),
            ),
        );
        expect(results.map((r) => r.n)).toEqual(
            Array.from({ length: 20 }, (_, n) => n),
        );
    });

    test('custom headers reach the handler on every transport', async () => {
        const { ctx } = await setup(transport);
        expect(
            await ctx.unary(json('whoami'), undefined, {
                headers: { authorization: 'Bearer abc' },
            }),
        ).toEqual({ authorization: 'Bearer abc', transport });
    });

    test('errors from the server', async () => {
        const { ctx } = await setup(transport);
        const err = await expectError(
            ctx.unary(json('users.getUser'), undefined),
            {
                code: 'NOT_FOUND',
                message: 'no such user',
                type: 'USER_NOT_FOUND',
                data: { id: '1' },
            },
        );
        expect(err.httpStatus).toBe(transport === 'http' ? 404 : undefined);
        await expectError(ctx.unary(json<unknown, Num>('echo'), { n: 'one' }), {
            code: 'INVALID_INPUT',
        });
        await expectError(ctx.unary(json('nope'), undefined), {
            code: 'PROCEDURE_NOT_FOUND',
        });
    });

    test('aborting the signal cancels the call', async () => {
        const { ctx, app } = await setup(transport);
        const controller = new AbortController();
        const call = ctx.unary(json('waitForever'), undefined, {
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
            const { ctx } = await setup(transport);
            const items: Num[] = [];
            for await (const item of ctx.outStream(
                json<{ max: number }, Num>('countTo'),
                { max: 3 },
            )) {
                items.push(item);
            }
            expect(items).toEqual([{ n: 1 }, { n: 2 }, { n: 3 }]);
        });

        test('an empty stream', async () => {
            const { ctx } = await setup(transport);
            const items: Num[] = [];
            for await (const item of ctx.outStream(
                json<{ max: number }, Num>('countTo'),
                { max: 0 },
            )) {
                items.push(item);
            }
            expect(items).toEqual([]);
        });

        test('an error mid-stream', async () => {
            const { ctx } = await setup(transport);
            const items: Num[] = [];
            const iterate = async () => {
                for await (const item of ctx.outStream(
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
            const { ctx, state } = await setup(transport);
            for await (const item of ctx.outStream(
                json<undefined, Num>('tick'),
                undefined,
            )) {
                if (item.n === 2) break;
            }
            await waitFor(() => state.streamsFinished === 1);
        });

        test('cancel() ends iteration quietly', async () => {
            const { ctx, state } = await setup(transport);
            const onError = vi.fn();
            const stream = ctx.outStream(
                json<undefined, Num>('tick'),
                undefined,
                { onError },
            );
            const items: number[] = [];
            for await (const item of stream) {
                items.push(item.n);
                if (item.n === 1) stream.cancel();
            }
            expect(items).toEqual([0, 1]);
            expect(onError).not.toHaveBeenCalled();
            await waitFor(() => state.streamsFinished === 1);
        });

        test('push mode: onMessage, onOpen, onClose', async () => {
            const { ctx } = await setup(transport);
            const events: string[] = [];
            const closed = new Promise<void>((resolve) => {
                ctx.outStream(
                    json<{ max: number }, Num>('countTo'),
                    { max: 2 },
                    {
                        onOpen: () => events.push('open'),
                        onMessage: (item) => events.push(`item ${item.n}`),
                        onError: (err) => events.push(`error ${err.code}`),
                        onClose: () => {
                            events.push('close');
                            resolve();
                        },
                    },
                );
            });
            await closed;
            expect(events).toEqual(['open', 'item 1', 'item 2', 'close']);
        });

        test('push mode: errors go to onError and the client onError', async () => {
            const clientOnError = vi.fn();
            const { ctx } = await setup(transport, undefined, {
                onError: clientOnError,
            });
            const err = await new Promise<ArriClientError>((resolve) => {
                ctx.outStream(
                    json<undefined, Num>('failMidStream'),
                    undefined,
                    {
                        onMessage: () => {},
                        onError: resolve,
                    },
                );
            });
            expect(err.code).toBe('INTERNAL');
            expect(clientOnError).toHaveBeenCalledWith(err);
        });

        test('push mode: a stream consumed by onMessage cannot be iterated', async () => {
            const { ctx } = await setup(transport);
            const stream = ctx.outStream(
                json<undefined, Num>('tick'),
                undefined,
                { onMessage: () => {} },
            );
            expect(() => stream[Symbol.asyncIterator]()).toThrow(
                /consumed by onMessage/,
            );
            stream.cancel();
        });

        test('aborting the signal ends the stream quietly', async () => {
            const { ctx, state } = await setup(transport);
            const controller = new AbortController();
            const items: number[] = [];
            for await (const item of ctx.outStream(
                json<undefined, Num>('tick'),
                undefined,
                { signal: controller.signal },
            )) {
                items.push(item.n);
                if (item.n === 1) controller.abort();
            }
            expect(items).toEqual([0, 1]);
            await waitFor(() => state.streamsFinished === 1);
        });
    });

    describe('input streams', () => {
        test('send, end, result', async () => {
            const { ctx, state } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('sum'));
            for (const n of [1, 2, 3, 4]) await call.send({ n });
            expect(await call.end()).toEqual({ n: 10 });
            expect(state.inputsSeen).toEqual([1, 2, 3, 4]);
        });

        test('items sent without waiting arrive in order', async () => {
            const { ctx, state } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('sum'));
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
            const { ctx } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('first'));
            await call.send({ n: 7 });
            expect(await call.result).toEqual({ n: 7 });
            expect(await call.end()).toEqual({ n: 7 });
        });

        test('middleware rejecting the call', async () => {
            const { ctx } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('secure.sum'));
            await expectError(call.result, {
                code: 'UNAUTHENTICATED',
                message: 'bad token',
            });
            const ok = ctx.inStream(json<Num, Num>('secure.sum'), {
                headers: { authorization: 'Bearer ok' },
            });
            await ok.send({ n: 2 });
            expect(await ok.end()).toEqual({ n: 2 });
        });

        test('cancel', async () => {
            const { ctx } = await setup(transport);
            const call = ctx.inStream(json<Num, Num>('sum'));
            await call.send({ n: 1 });
            call.cancel('changed my mind');
            await expectError(call.result, {
                code: 'CANCELLED',
                message: 'changed my mind',
            });
        });
    });

    test('bidirectional stream', async () => {
        const { ctx } = await setup(transport);
        const call = ctx.duplexStream(json<Num, Num>('times10'));
        const iterator = call[Symbol.asyncIterator]();
        await call.send({ n: 1 });
        expect((await iterator.next()).value).toEqual({ n: 10 });
        await call.send({ n: 2 });
        expect((await iterator.next()).value).toEqual({ n: 20 });
        await call.end();
        expect((await iterator.next()).done).toBe(true);
    });

    test('the dispatcher reconnects after close()', async () => {
        const { ctx } = await setup(transport);
        const call = ctx.inStream(json<Num, Num>('sum'));
        await call.send({ n: 1 });
        await ctx.close();
        await expectError(call.result, { code: 'CANCELLED' });
        expect(await ctx.unary(json<Num, Num>('echo'), { n: 3 })).toEqual({
            n: 3,
        });
        const again = ctx.inStream(json<Num, Num>('sum'));
        await again.send({ n: 4 });
        expect(await again.end()).toEqual({ n: 4 });
    });

    test('headers can come from an async function', async () => {
        const { ctx: base, port } = await setup(transport);
        await base.close();
        let token = 0;
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${port}`,
                transport,
                headers: async () => {
                    await sleep(1);
                    token++;
                    return { authorization: `Bearer ${token}` };
                },
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());
        expect(await ctx.unary(json('whoami'), undefined)).toMatchObject({
            authorization: 'Bearer 1',
        });
        // per-call headers win
        expect(
            await ctx.unary(json('whoami'), undefined, {
                headers: { authorization: 'Bearer override' },
            }),
        ).toMatchObject({ authorization: 'Bearer override' });
        const sum = ctx.inStream(json<Num, Num>('secure.sum'), {
            headers: { authorization: 'Bearer ok' },
        });
        await sum.send({ n: 5 });
        expect(await sum.end()).toEqual({ n: 5 });
    });

    test('the client onError hook sees every failed call', async () => {
        const onError = vi.fn();
        const { ctx } = await setup(transport, undefined, { onError });
        await expectError(ctx.unary(json('users.getUser'), undefined), {
            code: 'NOT_FOUND',
        });
        expect(onError).toHaveBeenCalledTimes(1);
        expect(onError.mock.calls[0]![0]).toMatchObject({ code: 'NOT_FOUND' });
    });

    test('the client onError hook is not called for cancelled calls', async () => {
        const onError = vi.fn();
        const { ctx } = await setup(transport, undefined, { onError });
        const controller = new AbortController();
        const call = ctx.unary(json('waitForever'), undefined, {
            signal: controller.signal,
        });
        await sleep(20);
        controller.abort();
        await expectError(call, { code: 'CANCELLED' });
        const input = ctx.inStream(json<Num, Num>('sum'));
        await input.send({ n: 1 });
        input.cancel();
        await expectError(input.result, { code: 'CANCELLED' });
        const streamOnError = vi.fn();
        const stream = ctx.outStream(json<undefined, Num>('tick'), undefined, {
            signal: controller.signal,
            onError: streamOnError,
        });
        await expectError(
            (async () => {
                for await (const _ of stream) {
                    // nothing
                }
            })(),
            { code: 'CANCELLED' },
        );
        expect(streamOnError).not.toHaveBeenCalled();
        expect(onError).not.toHaveBeenCalled();
    });

    test('a headers function that throws fails the call with CONNECTION_ERROR', async () => {
        const { ctx: base, port } = await setup(transport);
        await base.close();
        const onError = vi.fn();
        const cause = new Error('no token');
        for (const headers of [
            () => {
                throw cause;
            },
            () => Promise.reject(cause),
        ]) {
            const ctx = new ArriClientContext(
                {
                    baseUrl: `http://127.0.0.1:${port}`,
                    transport,
                    headers,
                    onError,
                },
                { transports: servedTransports },
            );
            cleanup.push(() => ctx.close());
            const err = await ctx
                .unary(json('whoami'), undefined)
                .catch((e: unknown) => e as ArriClientError);
            expect(err).toMatchObject({
                code: 'CONNECTION_ERROR',
                message: 'no token',
            });
            expect((err as ArriClientError).cause).toBe(cause);
        }
        expect(onError).toHaveBeenCalledTimes(2);
        // An ArriClientError picks its own code
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${port}`,
                transport,
                headers: () => {
                    throw new ArriClientError('UNAUTHENTICATED', {
                        message: 'log in again',
                    });
                },
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());
        await expectError(ctx.unary(json('whoami'), undefined), {
            code: 'UNAUTHENTICATED',
            message: 'log in again',
        });
    });

    test('an unreachable server is a CONNECTION_ERROR', async () => {
        const ctx = new ArriClientContext(
            {
                baseUrl: 'http://127.0.0.1:1',
                transport,
            },
            { transports: servedTransports },
        );
        await expectError(ctx.unary(json<Num, Num>('echo'), { n: 1 }), {
            code: 'CONNECTION_ERROR',
        });
    });
});

interface ResumableInput {
    total: number;
    perConnection: number;
}

describe.each(['http', 'ws'] as const)(
    '%s output stream reconnects',
    (transport) => {
        test('after UNAVAILABLE, resuming after the last item with fresh headers', async () => {
            let attempt = 0;
            const { ctx, state } = await setup(transport, undefined, {
                headers: () => ({ 'x-attempt': String(++attempt) }),
            });
            let opens = 0;
            const items: number[] = [];
            const stream = ctx.outStream(
                json<ResumableInput, Num>('resumable'),
                { total: 7, perConnection: 3 },
                { onOpen: () => opens++ },
            );
            for await (const { n } of stream) items.push(n);
            expect(items).toEqual([0, 1, 2, 3, 4, 5, 6]);
            expect(opens).toBe(3);
            expect(stream.lastMsgId).toBe('6');
            expect(state.resumeAttempts).toEqual([
                { lastMsgId: undefined, attempt: '1' },
                { lastMsgId: '2', attempt: '2' },
                { lastMsgId: '5', attempt: '3' },
            ]);
        });

        test('push mode reconnects too, and onClose fires once', async () => {
            const { ctx } = await setup(transport);
            const events: string[] = [];
            await new Promise<void>((resolve, reject) => {
                ctx.outStream(
                    json<ResumableInput, Num>('resumable'),
                    { total: 4, perConnection: 2 },
                    {
                        onOpen: () => events.push('open'),
                        onMessage: ({ n }) => events.push(String(n)),
                        onError: reject,
                        onClose: () => {
                            events.push('close');
                            resolve();
                        },
                    },
                );
            });
            expect(events).toEqual([
                'open',
                '0',
                '1',
                'open',
                '2',
                '3',
                'close',
            ]);
        });

        test('autoReconnect: false fails with the error', async () => {
            const { ctx, state } = await setup(transport, undefined, {
                autoReconnect: false,
            });
            const items: number[] = [];
            await expectError(
                (async () => {
                    for await (const { n } of ctx.outStream(
                        json<ResumableInput, Num>('resumable'),
                        { total: 7, perConnection: 3 },
                    )) {
                        items.push(n);
                    }
                })(),
                { code: 'UNAVAILABLE' },
            );
            expect(items).toEqual([0, 1, 2]);
            expect(state.resumeAttempts.length).toBe(1);
        });

        test('other errors end the stream without reconnecting', async () => {
            const errors: string[] = [];
            const { ctx, state } = await setup(transport, undefined, {
                onError: (err) => errors.push(err.code),
            });
            await expectError(
                (async () => {
                    for await (const _ of ctx.outStream(
                        json<undefined, Num>('forbiddenStream'),
                        undefined,
                    )) {
                        // nothing
                    }
                })(),
                { code: 'PERMISSION_DENIED' },
            );
            expect(state.forbiddenAttempts).toBe(1);
            // reconnects aren't reported, the final error is
            expect(errors).toEqual(['PERMISSION_DENIED']);
        });

        test('heartbeats keep an idle stream open', async () => {
            const server = await serve(
                { heartbeatIntervalMs: 20 },
                { heartbeatIntervalMs: 20 },
            );
            cleanup.push(server.close);
            const ctx = new ArriClientContext(
                {
                    baseUrl: `http://127.0.0.1:${server.port}`,
                    transport,
                },
                { transports: servedTransports },
            );
            cleanup.push(() => ctx.close());
            const items: number[] = [];
            // the pause is several times longer than a client waits for a heartbeat
            for await (const { n } of ctx.outStream(
                json<{ pauseMs: number }, Num>('slowPair'),
                { pauseMs: 150 },
            )) {
                items.push(n);
            }
            expect(items).toEqual([1, 2]);
            expect(server.state.slowPairAttempts).toBe(1);
        });
    },
);

describe('http connection identity', () => {
    test('split calls send the same headers on every request, including disconnecting', async () => {
        const identities: (string | null)[] = [];
        const { ctx, http } = await setup(
            'http',
            {
                getConnectionIdentity(request) {
                    identities.push(request.headers.get('authorization'));
                    return request.headers.get('authorization') ?? undefined;
                },
            },
            { headers: { authorization: 'Bearer alice' } },
        );
        const call = ctx.inStream(json<Num, Num>('sum'));
        await call.send({ n: 1 });
        await call.send({ n: 2 });
        expect(await call.end()).toEqual({ n: 3 });
        expect(http.logicalConnectionCount).toBe(1);
        await ctx.close();
        expect(http.logicalConnectionCount).toBe(0);
        // connect, the call, 4 input messages and the disconnect
        expect(identities).toEqual(Array(7).fill('Bearer alice'));
    });
});

describe('rejected WebSocket connections', () => {
    async function rejectingServer() {
        const server = await serve(undefined, {
            onConnectionOpen({ request }) {
                if (!new URL(request.url).searchParams.get('token')) {
                    throw defineError('UNAUTHENTICATED', {
                        message: 'missing token',
                    });
                }
            },
        });
        cleanup.push(server.close);
        return server;
    }

    function client(port: number, query = '') {
        const ctx = new ArriClientContext(
            {
                transport: 'ws',
                dispatchers: [
                    new WsDispatcher({
                        url: `ws://127.0.0.1:${port}/arri/ws${query}`,
                    }),
                ],
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());
        return ctx;
    }

    test("calls fail with the server's error instead of CONNECTION_ERROR", async () => {
        const { port } = await rejectingServer();
        const ctx = client(port);
        await expectError(ctx.unary(json('ping'), undefined), {
            code: 'UNAUTHENTICATED',
            message: 'missing token',
        });
        // a new socket for the next call, rejected the same way
        await expectError(ctx.unary(json('ping'), undefined), {
            code: 'UNAUTHENTICATED',
        });
        const accepted = client(port, '?token=abc');
        expect(await accepted.unary(json('ping'), undefined)).toBeUndefined();
    });

    test('output streams do not reconnect after a rejection', async () => {
        const { port } = await rejectingServer();
        const ctx = client(port);
        let opens = 0;
        const stream = ctx.outStream(
            json<{ max: number }, Num>('countTo'),
            { max: 3 },
            { onOpen: () => opens++ },
        );
        await expectError(
            (async () => {
                for await (const _ of stream) {
                    // nothing arrives
                }
            })(),
            { code: 'UNAUTHENTICATED' },
        );
        expect(opens).toBe(0);
    });

    test('a socket the server closes without a reason gets CONNECTION_ERROR with the close details', async () => {
        const ws = nodeAdapter({
            hooks: {
                upgrade: () => ({ protocol: WEBSOCKET_SUBPROTOCOL }) as never,
                open(peer) {
                    peer.send(encodeMessage({ type: 'CONNECTION_START' }));
                    setTimeout(() => peer.close(4000, 'bye'), 20);
                },
            },
        });
        const httpServer = createServer();
        httpServer.on('upgrade', (req, socket, head) => {
            void ws.handleUpgrade(req, socket, head);
        });
        await new Promise<void>((res) =>
            httpServer.listen(0, '127.0.0.1', res),
        );
        cleanup.push(async () => {
            await ws.closeAll?.();
            httpServer.closeAllConnections();
            await new Promise((res) => httpServer.close(res));
        });
        const { port } = httpServer.address() as AddressInfo;
        const err = await expectError(
            client(port).unary(json('ping'), undefined),
            { code: 'CONNECTION_ERROR' },
        );
        expect(err.data).toEqual({ closeCode: 4000, closeReason: 'bye' });
    });
});

describe('missed heartbeats', () => {
    test('[http] a stream silent for two intervals is lost, and reconnects', async () => {
        let requests = 0;
        const ctx = new ArriClientContext(
            {
                baseUrl: 'http://example.test',
                dispatchers: [
                    new HttpDispatcher({
                        fetch: () => {
                            requests++;
                            const body = new ReadableStream<Uint8Array>({
                                start(controller) {
                                    // one item, then silence
                                    controller.enqueue(
                                        textEncoder.encode(
                                            `data: {"n":${requests}}\n\n`,
                                        ),
                                    );
                                },
                            });
                            return Promise.resolve(
                                new Response(body, {
                                    headers: {
                                        'content-type': 'text/event-stream',
                                        'heartbeat-interval': '20',
                                    },
                                }),
                            );
                        },
                    }),
                ],
            },
            { transports: servedTransports },
        );
        const items: number[] = [];
        for await (const { n } of ctx.outStream(
            json<undefined, Num>('silent'),
            undefined,
        )) {
            items.push(n);
            if (items.length === 2) break;
        }
        expect(items).toEqual([1, 2]);
        expect(requests).toBe(2);

        const noReconnect = ctx.outStream(
            json<undefined, Num>('silent'),
            undefined,
            {
                autoReconnect: false,
            },
        );
        const err = await expectError(
            (async () => {
                for await (const _ of noReconnect) {
                    // nothing
                }
            })(),
            { code: 'CONNECTION_ERROR' },
        );
        expect(err.message).toContain('heartbeat');
    });

    test('[ws] a socket silent for two intervals is closed and its calls fail', async () => {
        const opened: string[] = [];
        const ws = nodeAdapter({
            hooks: {
                upgrade: () => ({ protocol: WEBSOCKET_SUBPROTOCOL }) as never,
                open(peer) {
                    opened.push(peer.id);
                    // announce heartbeats, then never send anything
                    peer.send(
                        encodeMessage({
                            type: 'CONNECTION_START',
                            heartbeatInterval: 20,
                        }),
                    );
                },
            },
        });
        const httpServer = createServer();
        httpServer.on('upgrade', (req, socket, head) => {
            void ws.handleUpgrade(req, socket, head);
        });
        await new Promise<void>((res) =>
            httpServer.listen(0, '127.0.0.1', res),
        );
        cleanup.push(async () => {
            await ws.closeAll?.();
            httpServer.closeAllConnections();
            await new Promise((res) => httpServer.close(res));
        });
        const { port } = httpServer.address() as AddressInfo;
        const ctx = new ArriClientContext(
            {
                dispatchers: [
                    new WsDispatcher({ url: `ws://127.0.0.1:${port}/arri/ws` }),
                ],
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());
        const err = await expectError(
            ctx.unary(json<Num, Num>('echo'), { n: 1 }),
            { code: 'CONNECTION_ERROR' },
        );
        expect(err.message).toContain('heartbeat');
        // the next call gets a new socket
        await expectError(ctx.unary(json<Num, Num>('echo'), { n: 1 }), {
            code: 'CONNECTION_ERROR',
        });
        expect(opened.length).toBe(2);
    });
});

/** A transport entry for a transport that carries every kind */

describe('idle connections', () => {
    /** A WebSocket that counts the sockets opened and closed */
    function recordingWebSocket() {
        const counts = { opened: 0, closed: 0 };
        class RecordingWebSocket extends WebSocket {
            constructor(url: string | URL, protocols?: string | string[]) {
                super(url, protocols);
                counts.opened++;
                this.addEventListener('close', () => counts.closed++);
            }
        }
        return { counts, WebSocket: RecordingWebSocket };
    }

    test('[ws] a socket with no calls closes after idleTimeoutMs, and the next call opens one', async () => {
        const server = await serve();
        cleanup.push(server.close);
        const { counts, WebSocket } = recordingWebSocket();
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${server.port}`,
                transport: 'ws',
                dispatchers: [new WsDispatcher({ WebSocket })],
                idleTimeoutMs: 50,
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());

        // a call in progress keeps the socket open past the timeout
        const call = ctx.inStream(json<Num, Num>('sum'));
        await call.send({ n: 2 });
        expect(await ctx.unary(json<Num, Num>('echo'), { n: 1 })).toEqual({
            n: 1,
        });
        await sleep(120);
        expect(counts).toEqual({ opened: 1, closed: 0 });
        expect(await call.end()).toEqual({ n: 2 });

        await waitFor(() => counts.closed === 1);
        expect(await ctx.unary(json<Num, Num>('echo'), { n: 3 })).toEqual({
            n: 3,
        });
        expect(counts).toEqual({ opened: 2, closed: 1 });
    });

    test('[ws] a call that starts before the timeout keeps the socket', async () => {
        const server = await serve();
        cleanup.push(server.close);
        const { counts, WebSocket } = recordingWebSocket();
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${server.port}`,
                transport: 'ws',
                dispatchers: [new WsDispatcher({ WebSocket })],
                idleTimeoutMs: 80,
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());
        for (let i = 0; i < 4; i++) {
            await ctx.unary(json<Num, Num>('echo'), { n: i });
            await sleep(30);
        }
        expect(counts).toEqual({ opened: 1, closed: 0 });
    });

    test('[ws] with idleTimeoutMs: null the socket stays open', async () => {
        const server = await serve();
        cleanup.push(server.close);
        const { counts, WebSocket } = recordingWebSocket();
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${server.port}`,
                transport: 'ws',
                dispatchers: [new WsDispatcher({ WebSocket })],
                idleTimeoutMs: null,
            },
            { transports: servedTransports },
        );
        // the default is 60 seconds, so check null wasn't replaced on its way to the dispatcher
        expect(
            (ctx.getDispatcher('ws') as unknown as { idleTimeoutMs: unknown })
                .idleTimeoutMs,
        ).toBe(null);
        await ctx.unary(json<Num, Num>('echo'), { n: 1 });
        await sleep(100);
        expect(counts).toEqual({ opened: 1, closed: 0 });
        await ctx.close();
        await waitFor(() => counts.closed === 1);
    });

    test('[http] the logical connection is disconnected once split calls are idle', async () => {
        const server = await serve();
        cleanup.push(server.close);
        const paths: string[] = [];
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${server.port}`,
                idleTimeoutMs: 50,
                dispatchers: [
                    new HttpDispatcher({
                        fetch: (input, init) => {
                            const path = new URL(String(input)).pathname;
                            if (path.startsWith('/arri/')) paths.push(path);
                            return fetch(input, init);
                        },
                    }),
                ],
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());

        const sum = async (...items: number[]) => {
            const call = ctx.inStream(json<Num, Num>('sum'));
            for (const n of items) await call.send({ n });
            return call.end();
        };
        expect(await sum(1, 2)).toEqual({ n: 3 });
        expect(await sum(4)).toEqual({ n: 4 });
        // single calls don't use the logical connection
        await ctx.unary(json<Num, Num>('echo'), { n: 1 });
        await waitFor(() => paths.includes('/arri/disconnect'));
        expect(paths.filter((p) => p !== '/arri/messages')).toEqual([
            '/arri/connect',
            '/arri/disconnect',
        ]);

        expect(await sum(5)).toEqual({ n: 5 });
        expect(paths.filter((p) => p === '/arri/connect')).toHaveLength(2);
    });

    test('[http] a failed split call still counts as ended', async () => {
        const paths: string[] = [];
        const ctx = new ArriClientContext(
            {
                baseUrl: 'http://example.test',
                idleTimeoutMs: 20,
                dispatchers: [
                    new HttpDispatcher({
                        fetch: (input) => {
                            paths.push(new URL(String(input)).pathname);
                            if (paths.length === 1) {
                                return Promise.resolve(
                                    Response.json({ connectionId: 'c1' }),
                                );
                            }
                            return Promise.reject(
                                new TypeError('fetch failed'),
                            );
                        },
                    }),
                ],
            },
            { transports: servedTransports },
        );
        await expect(
            ctx.inStream(json<Num, Num>('sum')).result,
        ).rejects.toBeInstanceOf(ArriClientError);
        await waitFor(() => paths.includes('/arri/disconnect'));
    });

    test('idleTimeoutMs must be zero or more, or null', () => {
        for (const idleTimeoutMs of [-1, NaN, Infinity]) {
            expect(
                () =>
                    new WsDispatcher({
                        url: 'ws://example.test/arri/ws',
                        WebSocket: globalThis.WebSocket,
                        idleTimeoutMs,
                    }),
            ).toThrow(
                `idleTimeoutMs must be zero or more, or null to keep idle connections open. Got ${idleTimeoutMs}.`,
            );
            expect(
                () =>
                    new HttpDispatcher({
                        baseUrl: 'http://example.test',
                        idleTimeoutMs,
                    }),
            ).toThrow(
                `idleTimeoutMs must be zero or more, or null to keep idle connections open. Got ${idleTimeoutMs}.`,
            );
        }
    });
});

describe('app definition transports', () => {
    test('a context built from the app definition reaches every endpoint', async () => {
        const server = await serve(
            { prefix: '/rpcs' },
            { path: '/rpcs/socket' },
        );
        cleanup.push(server.close);
        const def = server.app.getAppDefinition();
        expect(def.transports).toEqual({
            http: { prefix: '/rpcs', ...everyKind },
            ws: { path: '/rpcs/socket', ...everyKind },
        });
        const ctx = new ArriClientContext(
            { baseUrl: `http://127.0.0.1:${server.port}` },
            { transports: def.transports! },
        );
        cleanup.push(() => ctx.close());
        const echo = {
            ...json<Num, Num>('echo'),
            httpPath: def.procedures['echo']!.httpPath,
        };
        expect(echo.httpPath).toBe('/rpcs/echo');
        for (const transport of ['http', 'ws']) {
            expect(await ctx.unary(echo, { n: 3 }, { transport })).toEqual({
                n: 3,
            });
            const call = ctx.inStream(json<Num, Num>('sum'), { transport });
            await call.send({ n: 4 });
            expect(await call.end()).toEqual({ n: 4 });
        }
    });

    test('the WebSocket path defaults to /arri/ws', async () => {
        const server = await serve();
        cleanup.push(server.close);
        expect(server.app.getAppDefinition().transports?.ws).toEqual({
            path: '/arri/ws',
            ...everyKind,
        });
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${server.port}/`,
                transport: 'ws',
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());
        expect(await ctx.unary(json<Num, Num>('echo'), { n: 1 })).toEqual({
            n: 1,
        });
    });
});

describe('transports the app definition lists', () => {
    const unimplemented = {
        code: 'UNIMPLEMENTED',
        message:
            'The server doesn\'t offer the "ws" transport. Its app definition lists "http".',
    };

    test("built-in transports the server doesn't list fail without connecting", async () => {
        let sockets = 0;
        // the built-in ws dispatcher would use the global WebSocket
        vi.stubGlobal(
            'WebSocket',
            class {
                constructor() {
                    sockets++;
                }
            },
        );
        cleanup.push(async () => void vi.unstubAllGlobals());
        const ctx = new ArriClientContext(
            { baseUrl: 'http://example.test' },
            { transports: { http: everyKind } },
        );
        const options = { transport: 'ws' };
        await expectError(
            ctx.unary(json<Num, Num>('echo'), { n: 1 }, options),
            unimplemented,
        );
        await expectError(
            ctx.inStream(json<Num, Num>('sum'), options).result,
            unimplemented,
        );
        await expectError(
            (async () => {
                for await (const _ of ctx.outStream(
                    json<Num, Num>('countTo'),
                    { n: 1 },
                    options,
                )) {
                    // nothing
                }
            })(),
            unimplemented,
        );
        await expectError(
            (async () => {
                for await (const _ of ctx.duplexStream(
                    json<Num, Num>('times10'),
                    options,
                )) {
                    // nothing
                }
            })(),
            unimplemented,
        );
        expect(sockets).toBe(0);
    });

    test('an empty definition lists none', () => {
        expect(
            () =>
                new ArriClientContext(
                    { baseUrl: 'http://example.test' },
                    { transports: {} },
                ),
        ).toThrow("The server's app definition lists no transports");
        expect(
            () =>
                new ArriClientContext(
                    { baseUrl: 'http://example.test', transport: 'http' },
                    { transports: {} },
                ),
        ).toThrow(
            'The server doesn\'t offer the "http" transport. Its app definition lists none.',
        );
    });

    test('a call on a transport the server does not offer fails with UNIMPLEMENTED', async () => {
        const ctx = new ArriClientContext(
            { baseUrl: 'http://example.test' },
            { transports: { ws: everyKind } },
        );
        await expectError(
            ctx.unary(json<Num, Num>('echo'), { n: 1 }, { transport: 'http' }),
            {
                code: 'UNIMPLEMENTED',
                message:
                    'The server doesn\'t offer the "http" transport. Its app definition lists "ws".',
            },
        );
        await expectError(
            ctx.unary(json<Num, Num>('echo'), { n: 1 }, { transport: 'tcp' }),
            {
                code: 'UNIMPLEMENTED',
                message:
                    'No dispatcher for transport "tcp". Pass one in the dispatchers option.',
            },
        );
    });

    test('custom dispatchers are used whatever the definition lists', async () => {
        const server = await serve();
        cleanup.push(server.close);
        const ws = new WsDispatcher({
            url: `ws://127.0.0.1:${server.port}/arri/ws`,
        });
        const ctx = new ArriClientContext(
            { baseUrl: 'http://example.test', dispatchers: [ws] },
            { transports: { http: everyKind } },
        );
        cleanup.push(() => ctx.close());
        expect(
            await ctx.unary(
                json<Num, Num>('echo'),
                { n: 2 },
                { transport: 'ws' },
            ),
        ).toEqual({ n: 2 });
    });
});

describe('dispatcher setup', () => {
    /** A dispatcher that records what each context set it up with */
    function recordingDispatcher(transport: string) {
        const setups: DispatcherSetup[] = [];
        const dispatcher: RpcDispatcher = {
            transport,
            setup: (setup) => void setups.push(setup),
            dispatch: () =>
                failedCall(
                    new ArriClientError('CANCELLED', { message: 'unused' }),
                ),
            close: () => Promise.resolve(),
        };
        return { setups, dispatcher };
    }

    test("each dispatcher gets its entry and the client's shared settings when the context is created", () => {
        const tcp = recordingDispatcher('tcp');
        const other = recordingDispatcher('other');
        const tcpEntry = { port: 4000, ...everyKind };
        new ArriClientContext(
            {
                baseUrl: 'https://api.example.test',
                idleTimeoutMs: null,
                dispatchers: [tcp.dispatcher, other.dispatcher],
            },
            { transports: { http: everyKind, tcp: tcpEntry } },
        );
        expect(tcp.setups).toEqual([
            {
                entry: tcpEntry,
                baseUrl: 'https://api.example.test',
                idleTimeoutMs: null,
            },
        ]);
        // a transport the definition doesn't list gets no entry
        expect(other.setups).toEqual([
            {
                entry: undefined,
                baseUrl: 'https://api.example.test',
                idleTimeoutMs: null,
            },
        ]);
    });

    test('built-in dispatchers constructed without options read the definition and baseUrl', async () => {
        const server = await serve(
            { prefix: '/rpcs' },
            { path: '/rpcs/socket' },
        );
        cleanup.push(server.close);
        const ctx = new ArriClientContext(
            {
                baseUrl: `http://127.0.0.1:${server.port}`,
                dispatchers: [new HttpDispatcher(), new WsDispatcher()],
            },
            { transports: server.app.getAppDefinition().transports! },
        );
        cleanup.push(() => ctx.close());
        for (const transport of ['http', 'ws']) {
            // derived paths, and the binding endpoints, are under the prefix
            const call = ctx.inStream(json<Num, Num>('sum'), { transport });
            await call.send({ n: 4 });
            expect(await call.end()).toEqual({ n: 4 });
        }
    });

    test("a dispatcher's own options win over the client's", async () => {
        const server = await serve();
        cleanup.push(server.close);
        const ctx = new ArriClientContext(
            {
                baseUrl: 'http://unreachable.example.test',
                idleTimeoutMs: 10,
                dispatchers: [
                    new HttpDispatcher({
                        baseUrl: `http://127.0.0.1:${server.port}`,
                    }),
                    new WsDispatcher({
                        url: `ws://127.0.0.1:${server.port}/arri/ws`,
                        idleTimeoutMs: null,
                    }),
                ],
            },
            { transports: servedTransports },
        );
        cleanup.push(() => ctx.close());
        for (const transport of ['http', 'ws']) {
            expect(
                await ctx.unary(
                    json<Num, Num>('echo'),
                    { n: 1 },
                    { transport },
                ),
            ).toEqual({ n: 1 });
        }
        expect(
            (ctx.getDispatcher('ws') as unknown as { idleTimeoutMs: unknown })
                .idleTimeoutMs,
        ).toBe(null);
    });

    test("the client's idleTimeoutMs reaches dispatchers that don't set their own", () => {
        const ctx = new ArriClientContext(
            {
                baseUrl: 'http://example.test',
                idleTimeoutMs: 25,
                dispatchers: [new WsDispatcher()],
            },
            { transports: servedTransports },
        );
        expect(
            (ctx.getDispatcher('ws') as unknown as { idleTimeoutMs: unknown })
                .idleTimeoutMs,
        ).toBe(25);
    });

    test('a dispatcher with no address fails when the client is created', () => {
        expect(
            () =>
                new ArriClientContext(
                    { dispatchers: [new HttpDispatcher()] },
                    { transports: servedTransports },
                ),
        ).toThrow('The http transport needs a baseUrl');
        expect(
            () =>
                new ArriClientContext(
                    { dispatchers: [new WsDispatcher()] },
                    { transports: servedTransports },
                ),
        ).toThrow(
            'The ws transport needs a url, or a baseUrl to derive it from',
        );
    });

    test('a dispatcher used on its own needs its address in its options', () => {
        expect(() =>
            new HttpDispatcher().dispatch({ rpcName: 'echo', kind: 'unary' }),
        ).toThrow('The http transport needs a baseUrl.');
        expect(() =>
            new WsDispatcher().dispatch({ rpcName: 'echo', kind: 'unary' }),
        ).toThrow('The ws transport needs a url.');
    });

    test('clients of the same server can share a dispatcher, clients of different ones cannot', () => {
        const http = new HttpDispatcher();
        const ws = new WsDispatcher();
        const transports = {
            http: { prefix: '/api', ...everyKind },
            ws: { path: '/socket', ...everyKind },
        };
        const config = {
            baseUrl: 'http://one.example.test',
            dispatchers: [http, ws],
        };
        new ArriClientContext(config, { transports });
        new ArriClientContext(config, { transports });
        expect(
            () =>
                new ArriClientContext(
                    { ...config, baseUrl: 'http://two.example.test' },
                    { transports },
                ),
        ).toThrow(
            "This http dispatcher is already set up for http://one.example.test/api, so it can't also be used for http://two.example.test/api. Give each client its own dispatcher.",
        );
        expect(
            () =>
                new ArriClientContext(
                    { ...config, dispatchers: [ws] },
                    {
                        transports: {
                            ...transports,
                            ws: { path: '/other', ...everyKind },
                        },
                    },
                ),
        ).toThrow(
            "This ws dispatcher is already set up for ws://one.example.test/socket, so it can't also be used for ws://one.example.test/other. Give each client its own dispatcher.",
        );
    });
});

describe('choosing a transport', () => {
    type Kind = 'unary' | 'out_stream' | 'in_stream' | 'duplex_stream';

    /**
     * Dispatchers that record which transport each call went to, standing in for the built-in ones
     */
    function recorder() {
        const calls: string[] = [];
        const fake = (transport: string): RpcDispatcher => ({
            transport,
            dispatch(request) {
                calls.push(`${transport} ${request.kind}`);
                return failedCall(
                    new ArriClientError('CANCELLED', { message: 'recorded' }),
                );
            },
            close: () => Promise.resolve(),
        });
        return { calls, http: fake('http'), ws: fake('ws') };
    }

    async function callEach(ctx: ArriClientContext, kinds: Kind[]) {
        const errors: ArriClientError[] = [];
        const capture = (err: unknown) => {
            errors.push(err as ArriClientError);
        };
        for (const kind of kinds) {
            const codec = json<Num, Num>(`proc.${kind}`);
            switch (kind) {
                case 'unary':
                    await ctx.unary(codec, { n: 1 }).catch(capture);
                    break;
                case 'out_stream':
                    await (async () => {
                        for await (const _ of ctx.outStream(codec, { n: 1 })) {
                            // nothing
                        }
                    })().catch(capture);
                    break;
                case 'in_stream':
                    await ctx.inStream(codec).result.catch(capture);
                    break;
                case 'duplex_stream':
                    await (async () => {
                        for await (const _ of ctx.duplexStream(codec)) {
                            // nothing
                        }
                    })().catch(capture);
                    break;
            }
        }
        return errors;
    }

    const allKinds: Kind[] = [
        'unary',
        'out_stream',
        'in_stream',
        'duplex_stream',
    ];

    test("calls use the definition's first transport", async () => {
        const { calls, http, ws } = recorder();
        const ctx = new ArriClientContext(
            { baseUrl: 'http://example.test', dispatchers: [http, ws] },
            { transports: { ws: everyKind, http: everyKind } },
        );
        await callEach(ctx, allKinds);
        expect(calls).toEqual([
            'ws unary',
            'ws out_stream',
            'ws in_stream',
            'ws duplex_stream',
        ]);
        expect(ctx.getDispatcher()).toBe(ws);
    });

    test('each call uses the first transport that carries its kind', async () => {
        const { calls, http, ws } = recorder();
        const ctx = new ArriClientContext(
            { baseUrl: 'http://example.test', dispatchers: [http, ws] },
            {
                transports: {
                    http: { supportedKinds: ['unary', 'out_stream'] },
                    ws: everyKind,
                },
            },
        );
        await callEach(ctx, allKinds);
        expect(calls).toEqual([
            'http unary',
            'http out_stream',
            'ws in_stream',
            'ws duplex_stream',
        ]);
    });

    test("transports the client can't use are skipped", async () => {
        const { calls, ws } = recorder();
        // no baseUrl, so the built-in http dispatcher can't be created
        const ctx = new ArriClientContext(
            { dispatchers: [ws] },
            { transports: { http: everyKind, tcp: everyKind, ws: everyKind } },
        );
        await callEach(ctx, ['unary']);
        expect(calls).toEqual(['ws unary']);
    });

    test('a transport the client asks for is never swapped for another', async () => {
        const { calls, http, ws } = recorder();
        const transports = {
            http: { supportedKinds: ['unary' as const] },
            ws: everyKind,
        };
        const expected = {
            code: 'UNIMPLEMENTED',
            message:
                '"proc.in_stream" is an input stream, which the server doesn\'t serve over "http". It\'s available over "ws".',
            data: {
                transport: 'http',
                kind: 'in_stream',
                availableTransports: ['ws'],
            },
        };
        const configured = new ArriClientContext(
            {
                baseUrl: 'http://example.test',
                dispatchers: [http, ws],
                transport: 'http',
            },
            { transports },
        );
        const [configuredError] = await callEach(configured, ['in_stream']);
        expect(configuredError).toMatchObject(expected);

        const perCall = new ArriClientContext(
            { baseUrl: 'http://example.test', dispatchers: [http, ws] },
            { transports },
        );
        await expectError(
            perCall.inStream(json<Num, Num>('proc.in_stream'), {
                transport: 'http',
            }).result,
            expected,
        );
        expect(calls).toEqual([]);
    });

    test('a kind no transport carries fails without a request', async () => {
        const { calls, http } = recorder();
        const ctx = new ArriClientContext(
            { baseUrl: 'http://example.test', dispatchers: [http] },
            { transports: { http: { supportedKinds: ['unary'] } } },
        );
        const [error] = await callEach(ctx, ['duplex_stream']);
        expect(error).toMatchObject({
            code: 'UNIMPLEMENTED',
            message:
                '"proc.duplex_stream" is a bidirectional stream, which the server doesn\'t serve over "http". None of the server\'s transports carry it.',
        });
        expect(calls).toEqual([]);
    });

    test('an entry without supportedKinds is taken to carry nothing', async () => {
        const { calls, http, ws } = recorder();
        const ctx = new ArriClientContext(
            { baseUrl: 'http://example.test', dispatchers: [http, ws] },
            // e.g. a definition from a server that predates supportedKinds
            { transports: { http: {} as never, ws: everyKind } },
        );
        await callEach(ctx, ['unary']);
        expect(calls).toEqual(['ws unary']);
    });

    test("a client that can't use any of the server's transports fails when it's created", () => {
        expect(
            () => new ArriClientContext({}, { transports: { tcp: everyKind } }),
        ).toThrow(
            'This client can\'t use any of the server\'s transports ("tcp"). Set baseUrl, or pass a dispatcher for one of them in the dispatchers option.',
        );
        expect(
            () =>
                new ArriClientContext(
                    { transport: 'http' },
                    { transports: { http: everyKind } },
                ),
        ).toThrow(
            'The "http" transport needs a baseUrl. Set baseUrl, or pass a dispatcher for it in the dispatchers option.',
        );
        expect(
            () =>
                new ArriClientContext(
                    { baseUrl: 'http://example.test', transport: 'tcp' },
                    { transports: { http: everyKind } },
                ),
        ).toThrow(
            'No dispatcher for transport "tcp". Pass one in the dispatchers option.',
        );
    });
});

describe('http dispatcher', () => {
    test("uses the definition's httpPath when given", async () => {
        const { ctx } = await setup('http', {
            getRpcPath: (rpcName) => `/custom/${rpcName}`,
        });
        await expectError(ctx.unary(json<Num, Num>('echo'), { n: 1 }), {
            code: 'PROCEDURE_NOT_FOUND',
        });
        expect(
            await ctx.unary(
                { ...json<Num, Num>('echo'), httpPath: '/custom/echo' },
                { n: 1 },
            ),
        ).toEqual({ n: 1 });
    });

    test('with no httpPath, paths are derived under the prefix', async () => {
        const server = await serve({ prefix: '/api' });
        cleanup.push(server.close);
        const ctx = new ArriClientContext(
            { baseUrl: `http://127.0.0.1:${server.port}` },
            { transports: { http: { prefix: '/api', ...everyKind } } },
        );
        cleanup.push(() => ctx.close());
        expect(await ctx.unary(json<Num, Num>('echo'), { n: 1 })).toEqual({
            n: 1,
        });
        // split calls use the binding endpoints under the prefix
        const call = ctx.inStream(json<Num, Num>('sum'));
        await call.send({ n: 2 });
        expect(await call.end()).toEqual({ n: 2 });
    });

    test('an expired logical connection is replaced without failing the call', async () => {
        const { ctx } = await setup('http', {
            connectionIdleTimeoutMs: 20,
        });
        const first = ctx.inStream(json<Num, Num>('sum'));
        await first.send({ n: 1 });
        expect(await first.end()).toEqual({ n: 1 });
        await sleep(60);
        const second = ctx.inStream(json<Num, Num>('sum'));
        await second.send({ n: 2 });
        expect(await second.end()).toEqual({ n: 2 });
    });

    test('a non-Arri error response is mapped from its status', async () => {
        const ctx = new ArriClientContext(
            {
                baseUrl: 'http://example.test',
                dispatchers: [
                    new HttpDispatcher({
                        fetch: () =>
                            Promise.resolve(
                                new Response('<h1>Bad Gateway</h1>', {
                                    status: 502,
                                    statusText: 'Bad Gateway',
                                }),
                            ),
                    }),
                ],
            },
            { transports: servedTransports },
        );
        const err = await expectError(
            ctx.unary(json<Num, Num>('echo'), { n: 1 }),
            { code: 'UNAVAILABLE', httpStatus: 502 },
        );
        expect(err.responseBody).toBe('<h1>Bad Gateway</h1>');
    });

    test('error codes the client does not know are kept', async () => {
        // servers may be newer than their clients
        const ctx = new ArriClientContext(
            {
                baseUrl: 'http://example.test',
                dispatchers: [
                    new HttpDispatcher({
                        fetch: () =>
                            Promise.resolve(
                                new Response(
                                    JSON.stringify({
                                        code: 'SOME_FUTURE_CODE',
                                        message: 'from a newer server',
                                    }),
                                    {
                                        status: 400,
                                        headers: {
                                            'content-type': 'application/json',
                                        },
                                    },
                                ),
                            ),
                    }),
                ],
            },
            { transports: servedTransports },
        );
        const err = await expectError(
            ctx.unary(json<Num, Num>('echo'), { n: 1 }),
            { code: 'SOME_FUTURE_CODE', httpStatus: 400 },
        );
        expect(err.message).toBe('from a newer server');
    });
});
