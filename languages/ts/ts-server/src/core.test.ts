import { ArriHeaders, RPC_KINDS, ServerMessage } from '@arrirpc/core';
import { a } from '@arrirpc/schema';
import { AppDefinition } from '@arrirpc/type-defs';

import { RpcCall } from './context';
import { ArriApp, ArriAppOptions } from './core';
import { ErrorContext } from './error_reporting';
import { defineError } from './errors';
import {
    defineDuplexStreamRpc,
    defineInStreamRpc,
    defineOutStreamRpc,
    defineRpc,
} from './rpc';
import { ValidatorMode } from './schemas';
import { defineStreamItem } from './stream_item';
import { json, TestAdapter, TestClient } from './test_adapter';
import { ConnectionSink, TransportAdapter, TransportHost } from './transport';
import { HttpAdapter } from './transport_http';
import { WebSocketAdapter } from './transport_ws';
import { textDecoder } from './utils';

// how adapters pass data to every call on a connection
declare module './context' {
    interface ConnectionData {
        coreTestUser?: string;
    }
}

function decode(msg: ServerMessage | undefined): any {
    if (!msg || !('body' in msg) || !msg.body) return undefined;
    return JSON.parse(textDecoder.decode(msg.body));
}

function deferred<T = void>() {
    let resolve!: (value: T) => void;
    const promise = new Promise<T>((res) => {
        resolve = res;
    });
    return { promise, resolve };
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

/**
 * Resolves once the signal is aborted. Lets a handler idle until its call is terminated.
 */
function untilAborted(signal: AbortSignal) {
    return new Promise<void>((res) => {
        if (signal.aborted) return res();
        signal.addEventListener('abort', () => res(), { once: true });
    });
}

function setupWithValidatorMode(
    validatorMode: ValidatorMode = 'auto',
    options: ArriAppOptions = {},
) {
    const reported: { error: unknown; context: ErrorContext }[] = [];
    const app = new ArriApp({
        validatorMode,
        onError: (error, context) => reported.push({ error, context }),
        ...options,
    });
    const transport = new TestAdapter();
    app.transport(transport);
    return { app, transport, client: transport.connect(), reported };
}

const setup = () => setupWithValidatorMode();

const Num = a.object({ n: a.int32() });

const ping = defineRpc({
    input: undefined,
    output: undefined,
    handler() {},
});

describe('onError', () => {
    const fails = (error: unknown) =>
        defineRpc({
            input: undefined,
            output: undefined,
            handler() {
                throw error;
            },
        });

    test('gets what a handler threw, and the client gets a generic INTERNAL error', async () => {
        const { app, client, reported } = setup();
        const original = new TypeError(
            "cannot read properties of undefined (reading 'id')",
        );
        app.rpc('users.getUser', fails(original));
        await client.invoke('1', 'users.getUser');
        expect(decode(await client.waitForEnd('1'))).toStrictEqual({
            code: 'INTERNAL',
            message: 'internal server error',
        });
        expect(reported).toHaveLength(1);
        const { error, context } = reported[0]!;
        expect(error).toBe(original);
        expect(context.source).toBe('call');
        expect(context.call?.rpcName).toBe('users.getUser');
        expect(context.callError).toMatchObject({
            code: 'INTERNAL',
            cause: original,
        });
        expect(context.transport).toBe('test');
        expect(context.connection?.id).toBe(context.call?.connection.id);
    });

    test("expected failures aren't reported", async () => {
        const { app, client, reported } = setup();
        app.rpc('notFound', fails(defineError('NOT_FOUND')));
        app.rpc(
            'double',
            defineRpc({
                input: Num,
                output: Num,
                handler: ({ n }) => ({ n: n * 2 }),
            }),
        );
        await client.invoke('1', 'notFound');
        await client.invoke('2', 'double', { n: 'two' });
        await client.invoke('3', 'missing');
        for (const reqId of ['1', '2', '3']) await client.waitForEnd(reqId);
        expect(reported).toStrictEqual([]);
    });

    test('INTERNAL and OUTPUT_ENCODING_ERROR errors are reported even when they are ArriErrors', async () => {
        const { app, client, reported } = setup();
        const internal = defineError('INTERNAL', {
            message: 'payment provider is down',
        });
        app.rpc('pay', fails(internal));
        app.rpc(
            'badOutput',
            defineRpc({
                input: undefined,
                output: Num,
                handler: () => ({ n: 'not a number' }) as never,
            }),
        );
        await client.invoke('1', 'pay');
        await client.invoke('2', 'badOutput');
        await client.waitForEnd('1');
        await client.waitForEnd('2');
        // an ArriError's own message is still sent
        expect(decode(client.messagesFor('1')[0]).message).toBe(
            'payment provider is down',
        );
        expect(reported.map((r) => r.error)).toStrictEqual([
            internal,
            expect.objectContaining({ code: 'OUTPUT_ENCODING_ERROR' }),
        ]);
    });

    test("an error middleware maps to an expected code isn't reported", async () => {
        const { app, client, reported } = setup();
        class RecordNotFoundError extends Error {}
        app.use(async (_, next) => {
            const result = await next();
            if (
                !result.ok &&
                result.error.cause instanceof RecordNotFoundError
            ) {
                throw defineError('NOT_FOUND', { message: 'no such user' });
            }
        });
        app.rpc('users.getUser', fails(new RecordNotFoundError('row 1')));
        await client.invoke('1', 'users.getUser');
        expect(decode(await client.waitForEnd('1'))).toStrictEqual({
            code: 'NOT_FOUND',
            message: 'no such user',
        });
        expect(reported).toStrictEqual([]);
    });

    test('exposeUnexpectedErrors sends the original message and stack trace', async () => {
        const { app, client, reported } = setupWithValidatorMode('auto', {
            exposeUnexpectedErrors: true,
        });
        app.rpc('fails', fails(new Error('oops')));
        app.rpc('notFound', fails(defineError('NOT_FOUND')));
        await client.invoke('1', 'fails');
        await client.invoke('2', 'notFound');
        const body = decode(await client.waitForEnd('1'));
        expect(body.code).toBe('INTERNAL');
        expect(body.message).toBe('oops');
        expect(body.trace[0]).toBe('Error: oops');
        // ArriErrors without a cause are sent as they are
        expect(decode(await client.waitForEnd('2'))).toStrictEqual({
            code: 'NOT_FOUND',
            message: 'NOT_FOUND',
        });
        expect(reported).toHaveLength(1);
    });

    test('errors after a call ended are reported as call_after_end', async () => {
        const { app, client, reported } = setup();
        const handlerFailed = deferred();
        app.rpc(
            'slow',
            defineRpc({
                input: undefined,
                output: undefined,
                async handler(_, call) {
                    await untilAborted(call.signal);
                    // cleanup code with a bug
                    setTimeout(handlerFailed.resolve, 0);
                    throw new Error('cleanup failed');
                },
            }),
        );
        await client.invoke('1', 'slow');
        await sleep(5);
        await client.cancel('1');
        await handlerFailed.promise;
        await sleep(5);
        expect(reported).toHaveLength(1);
        expect(reported[0]!.context.source).toBe('call_after_end');
        expect((reported[0]!.error as Error).message).toBe('cleanup failed');
        // the client was sent nothing
        expect(client.messagesFor('1')).toStrictEqual([]);
    });

    test('close listeners that throw are reported', async () => {
        const { app, client, reported } = setup();
        const listenerError = new Error('listener bug');
        app.rpc(
            'listen',
            defineRpc({
                input: undefined,
                output: undefined,
                handler(_, call) {
                    call.connection.onClose(() => {
                        throw listenerError;
                    });
                },
            }),
        );
        app.onConnectionClose(() => Promise.reject(listenerError));
        await client.invoke('1', 'listen');
        await client.waitForEnd('1');
        client.disconnect();
        await sleep(5);
        expect(reported.map((r) => [r.error, r.context.source])).toStrictEqual([
            [listenerError, 'close_listener'],
            [listenerError, 'close_listener'],
        ]);
    });

    test('onError throwing does not break the call', async () => {
        const consoleError = vi
            .spyOn(console, 'error')
            .mockImplementation(() => {});
        try {
            const { app, client } = setupWithValidatorMode('auto', {
                onError() {
                    throw new Error('reporter bug');
                },
            });
            app.rpc('fails', fails(new Error('oops')));
            await client.invoke('1', 'fails');
            expect(decode(await client.waitForEnd('1')).code).toBe('INTERNAL');
            expect(consoleError).toHaveBeenCalledWith(
                '[arri] onError threw an error',
                expect.objectContaining({ message: 'reporter bug' }),
                expect.objectContaining({ message: 'oops' }),
            );
        } finally {
            consoleError.mockRestore();
        }
    });

    test('defaults to console.error', async () => {
        const consoleError = vi
            .spyOn(console, 'error')
            .mockImplementation(() => {});
        try {
            const app = new ArriApp();
            const transport = new TestAdapter();
            app.transport(transport);
            const client = transport.connect();
            const original = new Error('oops');
            app.rpc('fails', fails(original));
            await client.invoke('1', 'fails');
            await client.waitForEnd('1');
            expect(consoleError).toHaveBeenCalledWith(
                '[arri] unexpected error (call "fails")',
                original,
            );
        } finally {
            consoleError.mockRestore();
        }
    });
});

// every rpc type is exercised with both validator implementations
describe.each(['compiled', 'interpreted'] as const)(
    '%s validators',
    (validatorMode) => {
        const setup = () => setupWithValidatorMode(validatorMode);

        describe('unary rpcs', () => {
            test('basic crud flow', async () => {
                const { app, client } = setup();
                const User = a.object({
                    id: a.string(),
                    name: a.string(),
                    email: a.nullable(a.string()),
                });
                type User = a.infer<typeof User>;
                const UserRef = a.object({ userId: a.string() });
                const users = new Map<string, User>();
                app.rpc(
                    'users.getUser',
                    defineRpc({
                        input: UserRef,
                        output: User,
                        async handler(input) {
                            await sleep(1);
                            const user = users.get(input.userId);
                            if (!user) throw defineError('NOT_FOUND');
                            return user;
                        },
                    }),
                );
                app.rpc(
                    'users.setUser',
                    defineRpc({
                        input: User,
                        output: User,
                        async handler(input) {
                            await sleep(1);
                            users.set(input.id, input);
                            return input;
                        },
                    }),
                );
                app.rpc(
                    'users.deleteUser',
                    defineRpc({
                        input: UserRef,
                        output: undefined,
                        async handler(input) {
                            await sleep(1);
                            users.delete(input.userId);
                        },
                    }),
                );
                const user: User = {
                    id: 'user:1',
                    name: 'John Doe',
                    email: null,
                };

                await client.invoke('get_1', 'users.getUser', {
                    userId: 'user:1',
                });
                expect(await client.waitForEnd('get_1')).toStrictEqual({
                    type: 'ERROR',
                    reqId: 'get_1',
                    contentType: 'application/json',
                    headers: new ArriHeaders(),
                    body: json({ code: 'NOT_FOUND', message: 'NOT_FOUND' }),
                } satisfies ServerMessage);

                await client.invoke('set_1', 'users.setUser', user);
                expect(await client.waitForEnd('set_1')).toStrictEqual({
                    type: 'OK',
                    reqId: 'set_1',
                    contentType: 'application/json',
                    headers: new ArriHeaders(),
                    body: json(user),
                } satisfies ServerMessage);

                await client.invoke('get_2', 'users.getUser', {
                    userId: 'user:1',
                });
                expect(decode(await client.waitForEnd('get_2'))).toStrictEqual(
                    user,
                );

                await client.invoke('delete_1', 'users.deleteUser', {
                    userId: 'user:1',
                });
                expect(await client.waitForEnd('delete_1')).toStrictEqual({
                    type: 'OK',
                    reqId: 'delete_1',
                    contentType: 'application/json',
                    headers: new ArriHeaders(),
                    body: new Uint8Array(),
                } satisfies ServerMessage);

                await client.invoke('get_3', 'users.getUser', {
                    userId: 'user:1',
                });
                expect((await client.waitForEnd('get_3')).type).toBe('ERROR');
                // exactly one message per call
                expect(client.messages.length).toBe(5);
            });

            test('procedures without an input or output', async () => {
                const { app, client } = setup();
                let calls = 0;
                app.rpc(
                    'ping',
                    defineRpc({
                        input: undefined,
                        output: undefined,
                        handler() {
                            calls++;
                        },
                    }),
                );
                await client.invoke('1', 'ping');
                const msg = await client.waitForEnd('1');
                expect(msg.type).toBe('OK');
                expect(calls).toBe(1);
            });

            test('call context', async () => {
                const app = new ArriApp();
                const transport = new TestAdapter('my-transport');
                app.transport(transport);
                const client = transport.connect();
                const calls: RpcCall[] = [];
                const rpc = defineRpc({
                    input: undefined,
                    output: undefined,
                    meta: { role: 'admin' },
                    handler(_, call) {
                        calls.push(call);
                        call.meta.touched = true;
                    },
                });
                app.rpc('context', rpc);
                const headers = new ArriHeaders({
                    authorization: 'Bearer abc',
                });
                await client.invoke('1', 'context', undefined, {
                    headers,
                    clientVersion: '1.2.3',
                });
                await client.invoke('2', 'context');
                await client.waitForEnd('1');
                await client.waitForEnd('2');
                const call = calls[0]!;
                expect(call.rpcName).toBe('context');
                expect(call.reqId).toBe('1');
                expect(call.connection.transport).toBe('my-transport');
                expect(call.connection.id).toBe(client.connection.id);
                expect(call.clientVersion).toBe('1.2.3');
                expect(call.headers.get('authorization')).toBe('Bearer abc');
                expect(call.contentType).toBe('application/json');
                expect(call.responseContentType).toBe('application/json');
                expect(call.signal.aborted).toBe(false);
                // each call gets its own copy of the procedure's meta
                expect(call.meta).toStrictEqual({
                    role: 'admin',
                    touched: true,
                });
                expect(rpc.meta).toStrictEqual({ role: 'admin' });
            });

            test('handler errors', async () => {
                const { app, client } = setup();
                app.rpc(
                    'arriError',
                    defineRpc({
                        input: undefined,
                        output: undefined,
                        handler() {
                            throw defineError('NOT_FOUND', {
                                message: 'user not found',
                                type: 'USER_NOT_FOUND',
                                data: { userId: '1' },
                            });
                        },
                    }),
                );
                app.rpc(
                    'unknownError',
                    defineRpc({
                        input: undefined,
                        output: undefined,
                        async handler() {
                            throw new Error('oops');
                        },
                    }),
                );
                await client.invoke('1', 'arriError');
                await client.invoke('2', 'unknownError');
                expect(decode(await client.waitForEnd('1'))).toStrictEqual({
                    code: 'NOT_FOUND',
                    message: 'user not found',
                    type: 'USER_NOT_FOUND',
                    data: { userId: '1' },
                });
                // thrown errors that aren't ArriErrors don't send their details
                expect(decode(await client.waitForEnd('2'))).toStrictEqual({
                    code: 'INTERNAL',
                    message: 'internal server error',
                });
            });

            test('errors raised by core', async () => {
                const { app, client } = setup();
                app.rpc(
                    'double',
                    defineRpc({
                        input: Num,
                        output: Num,
                        handler: ({ n }) => ({ n: n * 2 }),
                    }),
                );
                app.rpc(
                    'badOutput',
                    defineRpc({
                        input: undefined,
                        output: Num,
                        handler: () => undefined as any,
                    }),
                );
                const codeOf = async (reqId: string) =>
                    decode(await client.waitForEnd(reqId)).code;

                await client.invoke('not_found', 'nope');
                expect(await codeOf('not_found')).toBe('PROCEDURE_NOT_FOUND');

                await client.invoke('invalid', 'double', { n: 'one' });
                const invalid = decode(await client.waitForEnd('invalid'));
                expect(invalid.code).toBe('INVALID_INPUT');
                expect(Array.isArray(invalid.data)).toBe(true);

                await client.invoke('missing_body', 'double');
                expect(await codeOf('missing_body')).toBe('INVALID_INPUT');

                await client.invoke(
                    'content_type',
                    'double',
                    { n: 1 },
                    {
                        contentType: 'application/x-msgpack',
                    },
                );
                expect(await codeOf('content_type')).toBe(
                    'UNSUPPORTED_CONTENT_TYPE',
                );

                await client.invoke(
                    'accept',
                    'double',
                    { n: 1 },
                    {
                        accept: 'application/x-msgpack',
                    },
                );
                expect(await codeOf('accept')).toBe('NOT_ACCEPTABLE');

                await client.invoke('bad_output', 'badOutput');
                expect(await codeOf('bad_output')).toBe(
                    'OUTPUT_ENCODING_ERROR',
                );

                // output is validated before it is serialized. without validation this produced `{"n":one}`
                app.rpc(
                    'wrongType',
                    defineRpc({
                        input: undefined,
                        output: Num,
                        handler: () => ({ n: 'one' as any }),
                    }),
                );
                await client.invoke('wrong_type', 'wrongType');
                expect(await codeOf('wrong_type')).toBe(
                    'OUTPUT_ENCODING_ERROR',
                );

                // errors are always JSON
                for (const msg of client.messages) {
                    expect(msg.type).toBe('ERROR');
                    expect((msg as any).contentType).toBe('application/json');
                }
            });

            test('accept negotiation', async () => {
                const { app, client } = setup();
                app.rpc(
                    'double',
                    defineRpc({
                        input: Num,
                        output: Num,
                        handler: ({ n }) => ({ n: n * 2 }),
                    }),
                );
                const accepts = [
                    'application/json',
                    'application/json; charset=utf-8',
                    '*/*',
                    'application/*',
                    'application/x-msgpack, application/json;q=0.5',
                ];
                for (const [i, accept] of accepts.entries()) {
                    await client.invoke(`${i}`, 'double', { n: 2 }, { accept });
                    const msg = await client.waitForEnd(`${i}`);
                    expect(msg.type, accept).toBe('OK');
                    expect(decode(msg)).toStrictEqual({ n: 4 });
                }
            });
        });

        describe('output stream rpcs', () => {
            const ChatMessage = a.object({
                id: a.string(),
                content: a.string(),
            });
            type ChatMessage = a.infer<typeof ChatMessage>;

            test('sends every item between STREAM_START and STREAM_END', async () => {
                const { app, client } = setup();
                app.rpc(
                    'chat.watch',
                    defineOutStreamRpc({
                        input: a.object({ count: a.int32() }),
                        output: ChatMessage,
                        async *handler({ count }) {
                            for (let i = 0; i < count; i++) {
                                await sleep(1);
                                yield { id: `${i}`, content: `message ${i}` };
                            }
                        },
                    }),
                );
                await client.invoke('1', 'chat.watch', { count: 3 });
                await client.waitForEnd('1');
                expect(client.messagesFor('1')).toStrictEqual([
                    {
                        type: 'STREAM_START',
                        reqId: '1',
                        contentType: 'application/json',
                        headers: new ArriHeaders(),
                    },
                    ...[0, 1, 2].map((i) => ({
                        type: 'STREAM_DATA' as const,
                        reqId: '1',
                        body: json({ id: `${i}`, content: `message ${i}` }),
                    })),
                    { type: 'STREAM_END', reqId: '1' },
                ] satisfies ServerMessage[]);
            });

            test('sync iterables', async () => {
                const { app, client } = setup();
                app.rpc(
                    'count',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        handler: () => [1, 2, 3].map((n) => ({ n })),
                    }),
                );
                await client.invoke('1', 'count');
                await client.waitForEnd('1');
                const data = client
                    .messagesFor('1')
                    .filter((m) => m.type === 'STREAM_DATA')
                    .map(decode);
                expect(data).toStrictEqual([{ n: 1 }, { n: 2 }, { n: 3 }]);
            });

            test('errors before and during the stream', async () => {
                const { app, client } = setup();
                app.rpc(
                    'rejected',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        handler() {
                            throw defineError('UNAUTHENTICATED');
                        },
                    }),
                );
                app.rpc(
                    'failsMidway',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async *handler() {
                            yield { n: 1 };
                            throw defineError('INTERNAL', {
                                message: 'db went away',
                            });
                        },
                    }),
                );
                app.rpc(
                    'badItem',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async *handler() {
                            yield { n: 1 };
                            yield undefined as any;
                            yield { n: 3 };
                        },
                    }),
                );

                await client.invoke('rejected', 'rejected');
                await client.waitForEnd('rejected');
                // nothing was streamed so the transport never commits to a stream
                expect(
                    client.messagesFor('rejected').map((m) => m.type),
                ).toStrictEqual(['ERROR']);

                await client.invoke('midway', 'failsMidway');
                const midwayEnd = await client.waitForEnd('midway');
                expect(
                    client.messagesFor('midway').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'ERROR']);
                expect(decode(midwayEnd).message).toBe('db went away');

                await client.invoke('bad_item', 'badItem');
                const badItemEnd = await client.waitForEnd('bad_item');
                expect(decode(badItemEnd).code).toBe('OUTPUT_ENCODING_ERROR');
                expect(
                    client.messagesFor('bad_item').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'ERROR']);
            });

            test('cancelling terminates the call even while the generator is idle', async () => {
                const { app, client } = setup();
                let signal: AbortSignal | undefined;
                app.rpc(
                    'idle',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async *handler(_, call) {
                            signal = call.signal;
                            yield { n: 1 };
                            // a generator that ignores its signal and never yields again
                            await new Promise(() => {});
                        },
                    }),
                );
                app.rpc('ping', ping);
                await client.invoke('1', 'idle');
                await client.waitForData('1', 1);
                await client.cancel('1', 'user left');
                expect(signal?.aborted).toBe(true);
                expect(signal?.reason.code).toBe('CANCELLED');
                expect(signal?.reason.message).toBe('user left');
                // the call no longer holds its id, so it can be reused straight away
                await client.invoke('1', 'ping');
                expect((await client.waitForEnd('1')).type).toBe('OK');
                // the server sends nothing for a cancelled call
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'OK']);
            });

            test('errors thrown before the first item are sent without STREAM_START', async () => {
                const { app, client } = setup();
                const channels = new Set(['channel_1']);
                app.rpc(
                    'channels.watch',
                    defineOutStreamRpc({
                        input: a.object({ channelId: a.string() }),
                        output: Num,
                        async *handler({ channelId }) {
                            await sleep(1);
                            if (!channels.has(channelId)) {
                                throw defineError('NOT_FOUND', {
                                    message: `channel "${channelId}" does not exist`,
                                });
                            }
                            yield { n: 1 };
                        },
                    }),
                );
                await client.invoke('missing', 'channels.watch', {
                    channelId: 'channel_2',
                });
                const end = await client.waitForEnd('missing');
                expect(decode(end).code).toBe('NOT_FOUND');
                expect(
                    client.messagesFor('missing').map((m) => m.type),
                ).toStrictEqual(['ERROR']);

                await client.invoke('found', 'channels.watch', {
                    channelId: 'channel_1',
                });
                await client.waitForEnd('found');
                expect(
                    client.messagesFor('found').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'STREAM_END']);
            });

            test('STREAM_START waits for the first item', async () => {
                const { app, client } = setup();
                const release = deferred();
                app.rpc(
                    'delayed',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async *handler() {
                            await release.promise;
                            yield { n: 1 };
                        },
                    }),
                );
                await client.invoke('1', 'delayed');
                await sleep(5);
                expect(client.messagesFor('1')).toStrictEqual([]);
                release.resolve();
                await client.waitForEnd('1');
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'STREAM_END']);
            });

            test('sendStreamStart() opens the stream before the first item', async () => {
                const { app, client } = setup();
                const release = deferred();
                app.rpc(
                    'idleAtFirst',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async *handler(_, call) {
                            await call.sendStreamStart();
                            // calling it again does nothing
                            await call.sendStreamStart();
                            await release.promise;
                            yield { n: 1 };
                        },
                    }),
                );
                await client.invoke('1', 'idleAtFirst');
                await client.waitFor((m) => m.type === 'STREAM_START');
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START']);
                release.resolve();
                await client.waitForEnd('1');
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'STREAM_END']);
            });

            test('sendStreamStart() from a plain function handler', async () => {
                const { app, client } = setup();
                app.rpc(
                    'plain',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async handler(_, call) {
                            await call.sendStreamStart();
                            return [{ n: 1 }];
                        },
                    }),
                );
                await client.invoke('1', 'plain');
                await client.waitForEnd('1');
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'STREAM_END']);
            });

            test('an empty stream still sends STREAM_START', async () => {
                const { app, client } = setup();
                app.rpc(
                    'empty',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        handler: () => [],
                    }),
                );
                await client.invoke('1', 'empty');
                await client.waitForEnd('1');
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_END']);
            });

            test('sendStreamStart() after a cancel sends nothing', async () => {
                const { app, client } = setup();
                const cancelled = deferred();
                const done = deferred();
                app.rpc(
                    'late',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async handler(_, call) {
                            await cancelled.promise;
                            await call.sendStreamStart();
                            done.resolve();
                            return [];
                        },
                    }),
                );
                await client.invoke('1', 'late');
                await client.cancel('1');
                cancelled.resolve();
                await done.promise;
                await sleep(1);
                expect(client.messagesFor('1')).toStrictEqual([]);
            });

            test('cancelling runs the generator cleanup once it yields', async () => {
                const { app, client } = setup();
                const cleanedUp = deferred();
                app.rpc(
                    'ticker',
                    defineOutStreamRpc({
                        input: undefined,
                        output: Num,
                        async *handler() {
                            try {
                                let n = 0;
                                while (true) {
                                    await sleep(1);
                                    yield { n: n++ };
                                }
                            } finally {
                                cleanedUp.resolve();
                            }
                        },
                    }),
                );
                await client.invoke('1', 'ticker');
                await client.waitForData('1', 2);
                await client.cancel('1');
                await cleanedUp.promise;
                const countAfterCancel = client.messagesFor('1').length;
                await sleep(10);
                expect(client.messagesFor('1').length).toBe(countAfterCancel);
                expect(
                    client
                        .messagesFor('1')
                        .some((m) => m.type === 'STREAM_END'),
                ).toBe(false);
            });
        });

        describe('input stream rpcs', () => {
            const sum = defineInStreamRpc({
                input: Num,
                output: Num,
                async handler(input) {
                    let n = 0;
                    for await (const item of input) n += item.n;
                    return { n };
                },
            });

            test('collects the client stream and responds with OK', async () => {
                const { app, client } = setup();
                app.rpc('sum', sum);
                await client.invoke('1', 'sum');
                await client.startStream('1');
                for (const n of [1, 2, 3]) await client.sendData('1', { n });
                await client.endStream('1');
                expect(await client.waitForEnd('1')).toStrictEqual({
                    type: 'OK',
                    reqId: '1',
                    contentType: 'application/json',
                    headers: new ArriHeaders(),
                    body: json({ n: 6 }),
                } satisfies ServerMessage);
                expect(client.messagesFor('1').length).toBe(1);
            });

            test('an empty stream', async () => {
                const { app, client } = setup();
                app.rpc('sum', sum);
                await client.invoke('1', 'sum');
                await client.startStream('1');
                await client.endStream('1');
                expect(decode(await client.waitForEnd('1'))).toStrictEqual({
                    n: 0,
                });
            });

            describe('queued input limit', () => {
                function setupWithLimit(maxQueuedInputItems: number | null) {
                    const app = new ArriApp({
                        validatorMode,
                        maxQueuedInputItems,
                    });
                    const transport = new TestAdapter();
                    app.transport(transport);
                    return { app, client: transport.connect() };
                }

                test('a client that sends more than the handler has read fails with RATE_LIMITED', async () => {
                    const { app, client } = setupWithLimit(3);
                    const reading = deferred();
                    let signal: AbortSignal | undefined;
                    app.rpc(
                        'slowSum',
                        defineInStreamRpc({
                            input: Num,
                            output: Num,
                            async handler(input, call) {
                                signal = call.signal;
                                // never reads
                                await reading.promise;
                                return { n: 0 };
                            },
                        }),
                    );
                    await client.invoke('1', 'slowSum');
                    await client.startStream('1');
                    for (const n of [1, 2, 3])
                        await client.sendData('1', { n });
                    await sleep(5);
                    expect(client.messagesFor('1')).toStrictEqual([]);
                    await client.sendData('1', { n: 4 });
                    const end = decode(await client.waitForEnd('1'));
                    expect(end).toStrictEqual({
                        code: 'RATE_LIMITED',
                        message:
                            'more than 3 input items are waiting for "slowSum" to read them',
                    });
                    expect(signal?.aborted).toBe(true);
                    reading.resolve();
                });

                test('a handler that keeps reading is never limited', async () => {
                    const { app, client } = setupWithLimit(2);
                    app.rpc('sum', sum);
                    await client.invoke('1', 'sum');
                    await client.startStream('1');
                    for (let n = 1; n <= 20; n++) {
                        await client.sendData('1', { n });
                    }
                    await client.endStream('1');
                    expect(decode(await client.waitForEnd('1'))).toStrictEqual({
                        n: 210,
                    });
                });

                test('applies to bidirectional streams too', async () => {
                    const { app, client } = setupWithLimit(1);
                    app.rpc(
                        'neverReads',
                        defineDuplexStreamRpc({
                            input: Num,
                            output: Num,
                            // eslint-disable-next-line require-yield
                            async *handler(_, call) {
                                await untilAborted(call.signal);
                            },
                        }),
                    );
                    await client.invoke('1', 'neverReads');
                    await client.startStream('1');
                    await client.sendData('1', { n: 1 });
                    await client.sendData('1', { n: 2 });
                    expect(decode(await client.waitForEnd('1')).code).toBe(
                        'RATE_LIMITED',
                    );
                });

                test('null turns the limit off', async () => {
                    const { app, client } = setupWithLimit(null);
                    const reading = deferred();
                    app.rpc(
                        'lateSum',
                        defineInStreamRpc({
                            input: Num,
                            output: Num,
                            async handler(input) {
                                await reading.promise;
                                let n = 0;
                                for await (const item of input) n += item.n;
                                return { n };
                            },
                        }),
                    );
                    await client.invoke('1', 'lateSum');
                    await client.startStream('1');
                    // more than the default limit of 1000, all before the handler reads any
                    for (let i = 0; i < 1500; i++) {
                        await client.sendData('1', { n: 1 });
                    }
                    await client.endStream('1');
                    reading.resolve();
                    expect(decode(await client.waitForEnd('1'))).toStrictEqual({
                        n: 1500,
                    });
                });

                test('the limit must be a positive integer, or null', () => {
                    for (const value of [0, -1, 1.5, NaN, Infinity]) {
                        expect(
                            () => new ArriApp({ maxQueuedInputItems: value }),
                        ).toThrow(
                            `maxQueuedInputItems must be a positive integer, or null for no limit. Got ${value}.`,
                        );
                    }
                });
            });

            test('an invalid item terminates the call and aborts the handler', async () => {
                const { app, client } = setup();
                let signal: AbortSignal | undefined;
                let handlerError: unknown;
                app.rpc(
                    'sum',
                    defineInStreamRpc({
                        input: Num,
                        output: Num,
                        async handler(input, call) {
                            signal = call.signal;
                            try {
                                for await (const _ of input) {
                                    // consume
                                }
                            } catch (err) {
                                handlerError = err;
                                throw err;
                            }
                            return { n: 0 };
                        },
                    }),
                );
                await client.invoke('1', 'sum');
                await client.startStream('1');
                await client.sendData('1', { n: 1 });
                await client.sendData('1', { n: 'two' });
                await client.sendData('1', { n: 3 });
                const end = await client.waitForEnd('1');
                expect(decode(end).code).toBe('INVALID_INPUT');
                await sleep(1);
                expect(signal?.aborted).toBe(true);
                expect((handlerError as any)?.code).toBe('INVALID_INPUT');
                // the handler's rethrow doesn't produce a second error
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['ERROR']);
            });

            test('stream messages out of order are protocol errors', async () => {
                const { app, client } = setup();
                app.rpc('sum', sum);
                app.rpc(
                    'unary',
                    defineRpc({
                        input: undefined,
                        output: undefined,
                        handler: () => new Promise(() => {}),
                    }),
                );
                await client.invoke('no_start', 'sum');
                await client.sendData('no_start', { n: 1 });
                expect(decode(await client.waitForEnd('no_start')).code).toBe(
                    'PROTOCOL_ERROR',
                );

                await client.invoke('double_start', 'sum');
                await client.startStream('double_start');
                await client.startStream('double_start');
                expect(
                    decode(await client.waitForEnd('double_start')).code,
                ).toBe('PROTOCOL_ERROR');

                await client.invoke('not_a_stream', 'unary');
                await client.startStream('not_a_stream');
                expect(
                    decode(await client.waitForEnd('not_a_stream')).code,
                ).toBe('PROTOCOL_ERROR');

                await client.invoke('bad_type', 'sum');
                await client.startStream('bad_type', 'application/x-msgpack');
                expect(decode(await client.waitForEnd('bad_type')).code).toBe(
                    'UNSUPPORTED_CONTENT_TYPE',
                );
            });

            test('the handler may respond before the client finishes', async () => {
                const { app, client } = setup();
                app.rpc(
                    'first',
                    defineInStreamRpc({
                        input: Num,
                        output: Num,
                        async handler(input) {
                            for await (const item of input) return item;
                            return { n: -1 };
                        },
                    }),
                );
                await client.invoke('1', 'first');
                await client.startStream('1');
                await client.sendData('1', { n: 42 });
                expect(decode(await client.waitForEnd('1'))).toStrictEqual({
                    n: 42,
                });
                // late messages for a terminated call are discarded
                await client.sendData('1', { n: 43 });
                await client.endStream('1');
                await sleep(1);
                expect(client.messagesFor('1').length).toBe(1);
            });
        });

        describe('duplex stream rpcs', () => {
            const echo = defineDuplexStreamRpc({
                input: Num,
                output: Num,
                async *handler(input) {
                    for await (const item of input) yield { n: item.n * 10 };
                },
            });

            test('interleaved messages', async () => {
                const { app, client } = setup();
                app.rpc('echo', echo);
                await client.invoke('1', 'echo');
                await client.startStream('1');
                await client.sendData('1', { n: 1 });
                expect(decode(await client.waitForData('1', 1))).toStrictEqual({
                    n: 10,
                });
                await client.sendData('1', { n: 2 });
                expect(decode(await client.waitForData('1', 2))).toStrictEqual({
                    n: 20,
                });
                await client.endStream('1');
                await client.waitForEnd('1');
                expect(client.messagesFor('1')).toStrictEqual([
                    {
                        type: 'STREAM_START',
                        reqId: '1',
                        contentType: 'application/json',
                        headers: new ArriHeaders(),
                    },
                    { type: 'STREAM_DATA', reqId: '1', body: json({ n: 10 }) },
                    { type: 'STREAM_DATA', reqId: '1', body: json({ n: 20 }) },
                    { type: 'STREAM_END', reqId: '1' },
                ] satisfies ServerMessage[]);
            });

            test('independent input and output', async () => {
                const { app, client } = setup();
                const received: number[] = [];
                const inputDone = deferred();
                app.rpc(
                    'independent',
                    defineDuplexStreamRpc({
                        input: Num,
                        output: Num,
                        handler(input) {
                            void (async () => {
                                for await (const item of input)
                                    received.push(item.n);
                                inputDone.resolve();
                            })();
                            return (async function* () {
                                await inputDone.promise;
                                yield { n: received.length };
                            })();
                        },
                    }),
                );
                await client.invoke('1', 'independent');
                await client.startStream('1');
                for (const n of [1, 2, 3]) await client.sendData('1', { n });
                await client.endStream('1');
                await client.waitForEnd('1');
                expect(received).toStrictEqual([1, 2, 3]);
                expect(
                    client
                        .messagesFor('1')
                        .filter((m) => m.type === 'STREAM_DATA')
                        .map(decode),
                ).toStrictEqual([{ n: 3 }]);
            });

            test('the server stream also starts lazily', async () => {
                const { app, client } = setup();
                app.rpc(
                    'joinRoom',
                    defineDuplexStreamRpc({
                        input: Num,
                        output: Num,
                        async *handler(input) {
                            for await (const item of input) {
                                if (item.n < 0) {
                                    throw defineError('BAD_REQUEST', {
                                        message: 'n must be positive',
                                    });
                                }
                                yield item;
                            }
                        },
                    }),
                );
                await client.invoke('1', 'joinRoom');
                await client.startStream('1');
                await client.sendData('1', { n: -1 });
                await client.waitForEnd('1');
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['ERROR']);

                app.rpc(
                    'joinRoomEager',
                    defineDuplexStreamRpc({
                        input: Num,
                        output: Num,
                        async *handler(input, call) {
                            await call.sendStreamStart();
                            for await (const item of input) yield item;
                        },
                    }),
                );
                await client.invoke('2', 'joinRoomEager');
                await client.waitFor(
                    (m) => m.type === 'STREAM_START' && m.reqId === '2',
                );
                await client.startStream('2');
                await client.endStream('2');
                await client.waitForEnd('2');
                expect(
                    client.messagesFor('2').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_END']);
            });

            test('the server may end before the client', async () => {
                const { app, client } = setup();
                app.rpc(
                    'takeOne',
                    defineDuplexStreamRpc({
                        input: Num,
                        output: Num,
                        async *handler(input) {
                            for await (const item of input) {
                                yield item;
                                return;
                            }
                        },
                    }),
                );
                await client.invoke('1', 'takeOne');
                await client.startStream('1');
                await client.sendData('1', { n: 1 });
                await client.waitForEnd('1');
                await client.sendData('1', { n: 2 });
                await client.endStream('1');
                await sleep(1);
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA', 'STREAM_END']);
            });

            test('cancel aborts both directions', async () => {
                const { app, client } = setup();
                let signal: AbortSignal | undefined;
                let inputError: unknown;
                app.rpc(
                    'echo',
                    defineDuplexStreamRpc({
                        input: Num,
                        output: Num,
                        async *handler(input, call) {
                            signal = call.signal;
                            try {
                                for await (const item of input) yield item;
                            } catch (err) {
                                inputError = err;
                            }
                        },
                    }),
                );
                await client.invoke('1', 'echo');
                await client.startStream('1');
                await client.sendData('1', { n: 1 });
                await client.waitForData('1', 1);
                // let the generator resume and block on the next input item
                await sleep(1);
                await client.cancel('1');
                await sleep(1);
                expect(signal?.aborted).toBe(true);
                // the pending read on the input stream rejects
                expect((inputError as any)?.code).toBe('CANCELLED');
                expect(
                    client.messagesFor('1').map((m) => m.type),
                ).toStrictEqual(['STREAM_START', 'STREAM_DATA']);
            });
        });
    },
);

describe('rpc registration', () => {
    const noop = defineRpc({
        input: undefined,
        output: undefined,
        handler() {},
    });

    test('names starting with "arri." are reserved, in any case', () => {
        const app = new ArriApp();
        for (const name of [
            'arri.describe',
            'arri.anything',
            'Arri.foo',
            'ARRI.x',
        ]) {
            expect(() => app.rpc(name, noop)).toThrow('reserved rpc name');
        }
    });

    test('arri.describe is built in, served on every connection, and not listed', async () => {
        const app = new ArriApp();
        const adapter = new TestAdapter();
        app.transport(adapter);
        expect(app.getRpcs().has('arri.describe')).toBe(false);
        const client = adapter.connect();
        app.rpc('ping', noop);
        await client.invoke('1', 'arri.describe');
        const msg = await client.waitForEnd('1');
        expect(msg.type).toBe('OK');
        const def = decode(msg) as AppDefinition;
        expect(Object.keys(def.procedures)).toEqual(['ping']);
    });

    test('with discovery off, arri.describe is UNIMPLEMENTED but getAppDefinition still works', async () => {
        const app = new ArriApp({ discovery: false });
        const adapter = new TestAdapter();
        app.transport(adapter);
        app.rpc('ping', noop);
        const client = adapter.connect();
        await client.invoke('1', 'arri.describe');
        const msg = await client.waitForEnd('1');
        expect(msg.type).toBe('ERROR');
        expect(decode(msg)).toMatchObject({
            code: 'UNIMPLEMENTED',
            message:
                'discovery is turned off on this server, so it does not serve its app definition',
        });
        expect(Object.keys(app.getAppDefinition().procedures)).toEqual([
            'ping',
        ]);
    });

    test("calls of kinds a transport doesn't carry are UNIMPLEMENTED, before middleware", async () => {
        const app = new ArriApp();
        const limited = new TestAdapter('limited', {
            supportedKinds: ['unary'],
        });
        app.transport(limited);
        app.transport(new TestAdapter('full'));
        app.transport(new TestAdapter('full'));
        app.transport(
            new TestAdapter('streams', { supportedKinds: ['out_stream'] }),
        );
        const middleware = vi.fn((_: unknown, next: () => unknown) => next());
        app.use(middleware as any);
        app.rpc('ping', noop);
        app.rpc(
            'ticks',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                *handler() {
                    yield { n: 1 };
                },
            }),
        );
        expect(app.getAppDefinition().transports).toStrictEqual({
            limited: { supportedKinds: ['unary'] },
            full: {
                supportedKinds: [
                    'unary',
                    'out_stream',
                    'in_stream',
                    'duplex_stream',
                ],
            },
            streams: { supportedKinds: ['out_stream'] },
        });
        const client = limited.connect();
        await client.invoke('1', 'ticks');
        const msg = await client.waitForEnd('1');
        expect(msg.type).toBe('ERROR');
        expect(decode(msg)).toStrictEqual({
            code: 'UNIMPLEMENTED',
            message:
                '"ticks" is an output stream, which the server doesn\'t serve over "limited". It\'s available over "full" and "streams".',
            data: {
                transport: 'limited',
                kind: 'out_stream',
                availableTransports: ['full', 'streams'],
            },
        });
        expect(middleware).not.toHaveBeenCalled();
        await client.invoke('2', 'ping');
        expect((await client.waitForEnd('2')).type).toBe('OK');
        expect(middleware).toHaveBeenCalledTimes(1);
    });

    test('supportedKinds must list known kinds', () => {
        const app = new ArriApp();
        expect(() =>
            app.transport({ name: 'unlisted', attach() {} } as any),
        ).toThrow(
            'Transport "unlisted" must list the kinds of procedure it carries in supportedKinds',
        );
        expect(() =>
            app.transport(new TestAdapter('none', { supportedKinds: [] })),
        ).toThrow(
            'Transport "none" must support at least one kind of procedure',
        );
        expect(() =>
            app.transport(
                new TestAdapter('typo', { supportedKinds: ['unry' as any] }),
            ),
        ).toThrow('Transport "typo" lists an unknown procedure kind: "unry"');
    });

    test('getAppDefinition describes every procedure and the types they use', () => {
        const User = a.object('User', { id: a.string() });
        const app = new ArriApp({ info: { version: '3' } });
        app.transport(new HttpAdapter({ prefix: '/api' }));
        app.transport(new WebSocketAdapter({ path: '/api/arri/ws' }));
        app.rpc(
            'users.getUser',
            defineRpc({
                description: 'Get a user',
                input: a.object({ id: a.string() }),
                output: User,
                handler: () => ({ id: '' }),
            }),
        );
        app.rpc(
            'users.watchUser',
            defineOutStreamRpc({
                isDeprecated: true,
                deprecatedNote: 'use users.getUser',
                input: undefined,
                output: User,
                async *handler() {},
            }),
        );
        app.rpc(
            'ping',
            defineRpc({
                input: undefined,
                output: undefined,
                handler() {},
            }),
        );
        app.registerDefinitions({
            Extra: a.object('Extra', { value: a.int32() }),
        });
        const def = JSON.parse(JSON.stringify(app.getAppDefinition()));
        expect(def).toEqual({
            schemaVersion: '0.1.0',
            info: { version: '3' },
            transports: {
                http: {
                    prefix: '/api',
                    supportedKinds: [
                        'unary',
                        'out_stream',
                        'in_stream',
                        'duplex_stream',
                    ],
                },
                ws: {
                    path: '/api/arri/ws',
                    supportedKinds: [
                        'unary',
                        'out_stream',
                        'in_stream',
                        'duplex_stream',
                    ],
                },
            },
            procedures: {
                'users.getUser': {
                    kind: 'unary',
                    input: 'UsersGetUserInput',
                    output: 'User',
                    description: 'Get a user',
                    httpPath: '/api/users/get-user',
                },
                'users.watchUser': {
                    kind: 'out_stream',
                    output: 'User',
                    isDeprecated: true,
                    deprecatedNote: 'use users.getUser',
                    httpPath: '/api/users/watch-user',
                },
                ping: { kind: 'unary', httpPath: '/api/ping' },
            },
            definitions: {
                UsersGetUserInput: {
                    properties: { id: { type: 'string', metadata: {} } },
                    metadata: {},
                },
                User: {
                    properties: { id: { type: 'string', metadata: {} } },
                    metadata: { id: 'User' },
                },
                Extra: {
                    properties: { value: { type: 'int32', metadata: {} } },
                    metadata: { id: 'Extra' },
                },
            },
        });
    });

    test('names that only resemble the reserved prefix are allowed', () => {
        const app = new ArriApp();
        app.rpc('arri', noop);
        app.rpc('arriving.flights', noop);
        app.rpc('users.arri.get', noop);
        expect([...app.getRpcs().keys()]).toEqual([
            'arri',
            'arriving.flights',
            'users.arri.get',
        ]);
    });
});

describe('resuming output streams', () => {
    function setupResumable() {
        // one test sends an invalid msgId, which is OUTPUT_ENCODING_ERROR
        const app = new ArriApp({ onError() {} });
        const adapter = new TestAdapter();
        app.transport(adapter);
        const seen: (string | undefined)[] = [];
        app.rpc(
            'events',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                async *handler(_, call) {
                    seen.push(call.lastMsgId);
                    const start =
                        call.lastMsgId === undefined
                            ? 0
                            : Number(call.lastMsgId) + 1;
                    for (let n = start; n < 4; n++) {
                        yield defineStreamItem({ n }, { msgId: String(n) });
                    }
                    // items without options have no id
                    yield { n: 100 };
                },
            }),
        );
        app.rpc(
            'badId',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                async *handler() {
                    yield defineStreamItem({ n: 1 }, { msgId: 'a\nb' });
                },
            }),
        );
        return { client: adapter.connect(), seen };
    }

    test('items carry their msgId and handlers see the client lastMsgId', async () => {
        const { client, seen } = setupResumable();
        await client.invoke('1', 'events');
        await client.waitForEnd('1');
        await client.invoke('2', 'events', undefined, { lastMsgId: '1' });
        await client.waitForEnd('2');
        expect(seen).toStrictEqual([undefined, '1']);
        const items = (reqId: string) =>
            client
                .messagesFor(reqId)
                .filter((m) => m.type === 'STREAM_DATA')
                .map((m) => ({ msgId: m.msgId, ...decode(m) }));
        expect(items('1')).toStrictEqual([
            { msgId: '0', n: 0 },
            { msgId: '1', n: 1 },
            { msgId: '2', n: 2 },
            { msgId: '3', n: 3 },
            { msgId: undefined, n: 100 },
        ]);
        expect(items('2')).toStrictEqual([
            { msgId: '2', n: 2 },
            { msgId: '3', n: 3 },
            { msgId: undefined, n: 100 },
        ]);
    });

    test('a msgId that is not a valid header value fails the stream', async () => {
        const { client } = setupResumable();
        await client.invoke('1', 'badId');
        const end = await client.waitForEnd('1');
        expect(decode(end).code).toBe('OUTPUT_ENCODING_ERROR');
    });
});

describe('connections', () => {
    const slowDouble = defineRpc({
        input: Num,
        output: Num,
        async handler({ n }) {
            await sleep(5);
            return { n: n * 2 };
        },
    });

    test('request ids are scoped to a connection', async () => {
        const { app, transport } = setup();
        app.rpc('double', slowDouble);
        const alice = transport.connect();
        const bob = transport.connect();
        expect(alice.connection.id).not.toBe(bob.connection.id);
        await alice.invoke('1', 'double', { n: 1 });
        await bob.invoke('1', 'double', { n: 100 });
        expect(decode(await alice.waitForEnd('1'))).toStrictEqual({ n: 2 });
        expect(decode(await bob.waitForEnd('1'))).toStrictEqual({ n: 200 });
        expect(alice.messages.length).toBe(1);
        expect(bob.messages.length).toBe(1);
    });

    test('a duplicate request id is rejected without affecting the original call', async () => {
        const { app, client } = setup();
        app.rpc('double', slowDouble);
        await client.invoke('1', 'double', { n: 1 });
        await client.invoke('1', 'double', { n: 2 });
        const first = await client.waitForEnd('1');
        expect(decode(first).code).toBe('PROTOCOL_ERROR');
        await client.waitFor((m) => m.type === 'OK');
        expect(
            decode(client.messages.find((m) => m.type === 'OK')),
        ).toStrictEqual({ n: 2 });
        // once terminated, the id may be reused
        await client.invoke('1', 'double', { n: 3 });
        await client.waitFor((m) => m.type === 'OK' && decode(m).n === 6);
    });

    test('messages without a valid request id get a connection-level error', async () => {
        const { client } = setup();
        await client.send({
            type: 'INVOCATION',
            reqId: 'has spaces',
            rpcName: 'whatever',
            headers: new ArriHeaders(),
        });
        await client.send({ type: 'STREAM_END' } as any);
        expect(client.messages.length).toBe(2);
        for (const msg of client.messages) {
            expect(msg.type).toBe('ERROR');
            expect((msg as any).reqId).toBeUndefined();
            expect(decode(msg).code).toBe('PROTOCOL_ERROR');
        }
        expect(client.connection.isClosed).toBe(false);
    });

    test('messages for unknown calls are discarded', async () => {
        const { client } = setup();
        await client.startStream('nope');
        await client.sendData('nope', { n: 1 });
        await client.endStream('nope');
        await client.cancel('nope');
        expect(client.messages).toStrictEqual([]);
    });

    test('closing a connection terminates its calls', async () => {
        const { app, transport } = setup();
        const signals: AbortSignal[] = [];
        app.rpc(
            'hang',
            defineRpc({
                input: undefined,
                output: undefined,
                handler: (_, call) => {
                    signals.push(call.signal);
                    return untilAborted(call.signal);
                },
            }),
        );
        const before = app.connectionCount;
        const alice = transport.connect();
        const bob = transport.connect();
        await alice.invoke('1', 'hang');
        await alice.invoke('2', 'hang');
        await bob.invoke('1', 'hang');
        expect(app.connectionCount).toBe(before + 2);
        alice.disconnect();
        expect(alice.connection.isClosed).toBe(true);
        expect(signals.map((s) => s.aborted)).toStrictEqual([
            true,
            true,
            false,
        ]);
        expect(app.connectionCount).toBe(before + 1);
        // nothing is sent to a closed connection, and it ignores anything it receives
        await alice.invoke('3', 'hang');
        expect(alice.messages).toStrictEqual([]);
        expect(signals.length).toBe(3);
    });

    test('a failing sink closes the connection', async () => {
        const app = new ArriApp();
        let host!: TransportHost;
        const adapter: TransportAdapter = {
            name: 'flaky',
            supportedKinds: RPC_KINDS,
            attach: (h) => {
                host = h;
            },
        };
        app.transport(adapter);
        let signal: AbortSignal | undefined;
        app.rpc(
            'stream',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                async *handler(_, call) {
                    signal = call.signal;
                    let n = 0;
                    while (true) {
                        await sleep(1);
                        yield { n: n++ };
                    }
                },
            }),
        );
        let sent = 0;
        const sink: ConnectionSink = {
            send() {
                sent++;
                if (sent > 2) throw new Error('socket closed');
            },
        };
        const conn = host.openConnection(sink);
        await conn.receive({
            type: 'INVOCATION',
            reqId: '1',
            rpcName: 'stream',
            headers: new ArriHeaders(),
        });
        await vi.waitFor(() => expect(conn.isClosed).toBe(true));
        expect(signal?.aborted).toBe(true);
        expect(app.connectionCount).toBe(0);
    });
});

describe('connection close hooks', () => {
    test('connection.onClose', async () => {
        const { transport } = setup();
        const client = transport.connect();
        const events: unknown[] = [];
        client.connection.onClose((event) => {
            events.push(event);
        });
        const removed = vi.fn();
        const unsubscribe = client.connection.onClose(removed);
        unsubscribe();
        client.disconnect();
        client.disconnect();
        expect(events).toStrictEqual([
            {
                connectionId: client.connection.id,
                transport: 'test',
                reason: 'client disconnected',
            },
        ]);
        expect(removed).not.toHaveBeenCalled();

        // registering after the connection closed still runs the listener
        const late = vi.fn();
        client.connection.onClose(late);
        expect(late).not.toHaveBeenCalled();
        await Promise.resolve();
        expect(late).toHaveBeenCalledOnce();
    });

    test('connection.data is shared by every call on the connection', async () => {
        const { app, transport } = setup();
        app.rpc(
            'whoami',
            defineRpc({
                input: undefined,
                output: a.object({ user: a.string() }),
                handler: (_, call) => ({
                    user: call.connection.data.coreTestUser ?? 'anonymous',
                }),
            }),
        );
        const alice = transport.connect();
        const bob = transport.connect();
        // what an adapter does when the connection opens
        alice.connection.data.coreTestUser = 'alice';
        for (const reqId of ['1', '2']) await alice.invoke(reqId, 'whoami');
        await bob.invoke('1', 'whoami');
        expect(decode(await alice.waitForEnd('1'))).toEqual({ user: 'alice' });
        expect(decode(await alice.waitForEnd('2'))).toEqual({ user: 'alice' });
        expect(decode(await bob.waitForEnd('1'))).toEqual({
            user: 'anonymous',
        });
    });

    test('call.connection describes the connection', async () => {
        const { app, transport } = setup();
        let seen: any;
        app.rpc(
            'noop',
            defineRpc({
                input: undefined,
                output: undefined,
                handler(_, call) {
                    seen = call.connection;
                },
            }),
        );
        const client = transport.connect();
        await client.invoke('1', 'noop');
        await client.waitForEnd('1');
        expect(seen.id).toBe(client.connection.id);
        expect(seen.data).toBe(client.connection.data);
        // a view: adapters' methods like receive() aren't reachable from handlers
        expect(seen.receive).toBe(undefined);
        expect(Object.isFrozen(seen)).toBe(true);
    });

    test('call.connection.onClose cleans up per-connection data', async () => {
        const { app, transport } = setup();
        // what an app developer might do to remember auth per connection
        const sessions = new Map<string, string>();
        app.rpc(
            'login',
            defineRpc({
                input: a.object({ user: a.string() }),
                output: undefined,
                handler({ user }, call) {
                    if (!sessions.has(call.connection.id)) {
                        call.connection.onClose(({ connectionId }) => {
                            sessions.delete(connectionId);
                        });
                    }
                    sessions.set(call.connection.id, user);
                },
            }),
        );
        const alice = transport.connect();
        const bob = transport.connect();
        await alice.invoke('1', 'login', { user: 'alice' });
        await alice.invoke('2', 'login', { user: 'alice' });
        await bob.invoke('1', 'login', { user: 'bob' });
        await alice.waitForEnd('2');
        await bob.waitForEnd('1');
        expect([...sessions.values()].sort()).toStrictEqual(['alice', 'bob']);
        alice.disconnect();
        expect([...sessions.values()]).toStrictEqual(['bob']);
    });

    test('app.onConnectionClose sees every connection', async () => {
        const app = new ArriApp();
        const http = new TestAdapter('http');
        const ws = new TestAdapter('ws');
        app.transport(http);
        app.transport(ws);
        const order: string[] = [];
        const events: { transport: string; reason: string | undefined }[] = [];
        app.onConnectionClose(({ transport, reason }) => {
            order.push('app');
            events.push({ transport, reason });
        });
        const httpClient = http.connect();
        const wsClient = ws.connect();
        httpClient.connection.onClose(() => {
            order.push('connection');
        });
        httpClient.disconnect();
        expect(order).toStrictEqual(['connection', 'app']);
        // connections the app closes while stopping are reported too
        await app.stop({ graceful: false });
        expect(events).toStrictEqual([
            { transport: 'http', reason: 'client disconnected' },
            { transport: 'ws', reason: 'server stopped' },
        ]);
        void wsClient;
    });

    test('a failing listener does not stop the others', async () => {
        const { app, client, reported } = setup();
        const after = vi.fn();
        client.connection.onClose(() => {
            throw new Error('sync failure');
        });
        client.connection.onClose(async () => {
            throw new Error('async failure');
        });
        client.connection.onClose(after);
        app.onConnectionClose(after);
        client.disconnect();
        await sleep(1);
        expect(after).toHaveBeenCalledTimes(2);
        expect(
            reported.map((r) => [(r.error as Error).message, r.context.source]),
        ).toStrictEqual([
            ['sync failure', 'close_listener'],
            ['async failure', 'close_listener'],
        ]);
    });
});

describe('lifecycle', () => {
    test('calls are served without start() being called', async () => {
        const { app, client } = setup();
        app.rpc('ping', ping);
        expect(app.state).toBe('idle');
        await client.invoke('1', 'ping');
        expect((await client.waitForEnd('1')).type).toBe('OK');
    });

    test('start and stop the app repeatedly', async () => {
        const { app, transport } = setup();
        app.rpc('ping', ping);
        await app.start();
        expect(app.state).toBe('running');
        expect(transport.isStarted).toBe(true);
        await app.stop();
        expect(app.state).toBe('stopped');
        expect(transport.isStarted).toBe(false);

        const whileStopped = transport.connect();
        await whileStopped.invoke('1', 'ping');
        expect(decode(await whileStopped.waitForEnd('1')).code).toBe(
            'UNAVAILABLE',
        );
        expect(whileStopped.messages[0]!.type).toBe('GOAWAY');

        await app.start();
        expect(transport.startCount).toBe(2);
        const client = transport.connect();
        await client.invoke('1', 'ping');
        expect((await client.waitForEnd('1')).type).toBe('OK');
        await app.stop();
        expect(transport.stopCount).toBe(2);
    });

    test('registration rules', async () => {
        const app = new ArriApp();
        const transport = new TestAdapter();
        expect(() => transport.connect()).toThrow();
        app.transport(transport);
        expect(() => app.transport(transport)).toThrow();
        expect(() => new ArriApp().transport(transport)).toThrow();
        // two adapters can share a name
        app.transport(new TestAdapter());

        app.rpc('ping', ping);
        expect(() => app.rpc('ping', ping)).toThrow();
        expect(() => app.rpc('not valid', ping)).toThrow();
        expect([...app.getRpcs().keys()]).toStrictEqual(['ping']);

        await app.start();
        expect(() => app.transport(new TestAdapter())).toThrow();
        await app.stop();
    });

    test('a transport that fails to start rolls back the ones that started', async () => {
        const app = new ArriApp();
        const ok = new TestAdapter('ok');
        app.transport(ok);
        app.transport({
            name: 'broken',
            supportedKinds: RPC_KINDS,
            attach() {},
            start() {
                throw new Error('port in use');
            },
        });
        await expect(app.start()).rejects.toThrow('port in use');
        expect(ok.isStarted).toBe(false);
        expect(ok.stopCount).toBe(1);
        expect(app.state).toBe('stopped');
    });

    test('a graceful stop drains in-flight calls', async () => {
        const { app, transport, client } = setup();
        const release = deferred();
        app.rpc(
            'slow',
            defineRpc({
                input: undefined,
                output: Num,
                async handler() {
                    await release.promise;
                    return { n: 1 };
                },
            }),
        );
        await app.start();
        await client.invoke('1', 'slow');

        const stopped = app.stop();
        await client.waitFor((m) => m.type === 'GOAWAY');
        expect(app.state).toBe('stopping');

        // new calls are refused while draining
        await client.invoke('2', 'slow');
        expect(decode(await client.waitForEnd('2')).code).toBe('UNAVAILABLE');
        const late = transport.connect();
        await late.invoke('1', 'slow');
        expect(decode(await late.waitForEnd('1')).code).toBe('UNAVAILABLE');

        release.resolve();
        expect(decode(await client.waitForEnd('1'))).toStrictEqual({ n: 1 });
        await stopped;
        expect(app.state).toBe('stopped');
        expect(client.closedByServer).toBe(true);
        expect(late.closedByServer).toBe(true);
        expect(transport.isStarted).toBe(false);
        expect(app.connectionCount).toBe(0);
    });

    test('a graceful stop gives up after the timeout', async () => {
        const { app, client } = setup();
        let signal: AbortSignal | undefined;
        app.rpc(
            'forever',
            defineOutStreamRpc({
                input: undefined,
                output: Num,
                async *handler(_, call) {
                    signal = call.signal;
                    await call.sendStreamStart();
                    await new Promise(() => {});
                    yield { n: 0 };
                },
            }),
        );
        await app.start();
        await client.invoke('1', 'forever');
        await client.waitFor((m) => m.type === 'STREAM_START');
        const start = Date.now();
        await app.stop({ timeoutMs: 20 });
        expect(Date.now() - start).toBeGreaterThanOrEqual(15);
        expect(signal?.aborted).toBe(true);
        expect(client.closedByServer).toBe(true);
    });

    test('a non-graceful stop aborts in-flight calls immediately', async () => {
        const { app, client } = setup();
        let signal: AbortSignal | undefined;
        app.rpc(
            'hang',
            defineRpc({
                input: undefined,
                output: undefined,
                handler: (_, call) => {
                    signal = call.signal;
                    return new Promise(() => {});
                },
            }),
        );
        await app.start();
        await client.invoke('1', 'hang');
        await app.stop({ graceful: false });
        expect(signal?.aborted).toBe(true);
        expect(client.messages.map((m) => m.type)).toStrictEqual(['GOAWAY']);
        expect(client.closedByServer).toBe(true);
    });

    test('concurrent stop calls share one shutdown', async () => {
        const { app, transport } = setup();
        await app.start();
        await Promise.all([app.stop(), app.stop()]);
        expect(transport.stopCount).toBe(1);
    });
});

describe('maxConcurrentCalls', () => {
    /**
     * An app whose `hold` procedure doesn't finish until the test releases it
     */
    function setupHolding(options: ArriAppOptions = {}) {
        const app = new ArriApp(options);
        const transport = new TestAdapter();
        app.transport(transport);
        const held: (() => void)[] = [];
        let middlewareCalls = 0;
        app.use((_, next) => {
            middlewareCalls++;
            return next();
        });
        app.rpc(
            'hold',
            defineRpc({
                input: undefined,
                output: undefined,
                handler: () => {
                    const release = deferred();
                    held.push(release.resolve);
                    return release.promise;
                },
            }),
        );
        return {
            app,
            transport,
            held,
            middlewareCalls: () => middlewareCalls,
        };
    }

    async function invokeMany(client: TestClient, from: number, to: number) {
        for (let i = from; i <= to; i++) await client.invoke(String(i), 'hold');
    }

    test('a call over the limit fails with RATE_LIMITED before middleware, and the next fits once one ends', async () => {
        const { transport, held, middlewareCalls } = setupHolding({
            maxConcurrentCalls: 2,
        });
        const client = transport.connect();
        await invokeMany(client, 1, 2);
        await client.invoke('3', 'hold');
        expect(decode(await client.waitForEnd('3'))).toStrictEqual({
            code: 'RATE_LIMITED',
            message:
                '"hold" would be call 3 in progress on this connection, more than the maxConcurrentCalls limit of 2',
            data: { limit: 2 },
        });
        await waitFor(() => held.length === 2);
        expect(middlewareCalls()).toBe(2);

        held[0]!();
        expect((await client.waitForEnd('1')).type).toBe('OK');
        await client.invoke('4', 'hold');
        await waitFor(() => held.length === 3);
        expect(client.messagesFor('4')).toStrictEqual([]);
    });

    test('defaults to 100 per connection', async () => {
        const { transport, held } = setupHolding();
        const client = transport.connect();
        await invokeMany(client, 1, 100);
        await waitFor(() => held.length === 100);
        await client.invoke('101', 'hold');
        expect(decode(await client.waitForEnd('101')).data).toStrictEqual({
            limit: 100,
        });
        // other connections have their own count
        const other = transport.connect();
        await other.invoke('1', 'hold');
        await waitFor(() => held.length === 101);
        for (const release of held) release();
        expect((await other.waitForEnd('1')).type).toBe('OK');
    });

    test('null turns the limit off', async () => {
        const { transport, held } = setupHolding({ maxConcurrentCalls: null });
        const client = transport.connect();
        await invokeMany(client, 1, 150);
        await waitFor(() => held.length === 150);
        for (const release of held) release();
        for (let i = 1; i <= 150; i++) {
            expect((await client.waitForEnd(String(i))).type).toBe('OK');
        }
    });

    test('the limit must be a positive integer, or null', () => {
        for (const value of [0, -1, 1.5, NaN, Infinity]) {
            expect(() => new ArriApp({ maxConcurrentCalls: value })).toThrow(
                `maxConcurrentCalls must be a positive integer, or null for no limit. Got ${value}.`,
            );
        }
    });
});
