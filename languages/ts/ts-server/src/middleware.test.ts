import { ArriHeaders, ServerMessage } from '@arrirpc/core';
import { a } from '@arrirpc/schema';

import { ArriApp } from './core';
import { defineError } from './errors';
import { defineMiddleware, Middleware } from './middleware';
import { defineInStreamRpc, defineOutStreamRpc, defineRpc } from './rpc';
import { ArriService, defineService } from './service';
import { TestAdapter } from './test_adapter';
import { textDecoder } from './utils';

// how apps pass data from middleware to handlers
declare module './context' {
    interface RpcCall {
        testUser?: string;
    }
}

function decode(msg: ServerMessage | undefined): any {
    if (!msg || !('body' in msg) || !msg.body) return undefined;
    return JSON.parse(textDecoder.decode(msg.body));
}

function sleep(ms: number) {
    return new Promise((res) => setTimeout(res, ms));
}

function setup() {
    // some tests fail calls with INTERNAL on purpose
    const app = new ArriApp({ onError() {} });
    const transport = new TestAdapter();
    app.transport(transport);
    return { app, client: transport.connect() };
}

const Num = a.object({ n: a.int32() });

function echoRpc(log?: string[]) {
    return defineRpc({
        input: Num,
        output: Num,
        handler(input) {
            log?.push('handler');
            return input;
        },
    });
}

const noop = defineRpc({ input: undefined, output: undefined, handler() {} });

describe('middleware', () => {
    test('wraps the handler in the order it was added', async () => {
        const { app, client } = setup();
        const log: string[] = [];
        const named =
            (name: string): Middleware =>
            async (_, next) => {
                log.push(`${name} before`);
                await next();
                log.push(`${name} after`);
            };
        app.use(named('a'));
        app.use(named('b'));
        app.rpc('echo', echoRpc(log));
        await client.invoke('1', 'echo', { n: 1 });
        const msg = await client.waitForEnd('1');
        expect(msg.type).toBe('OK');
        expect(decode(msg)).toEqual({ n: 1 });
        expect(log).toEqual([
            'a before',
            'b before',
            'handler',
            'b after',
            'a after',
        ]);
    });

    test('passes data to handlers through the call', async () => {
        const { app, client } = setup();
        app.use(async (call, next) => {
            call.testUser = call.headers.get('authorization') ?? undefined;
            await next();
        });
        app.rpc(
            'whoami',
            defineRpc({
                input: undefined,
                output: a.object({ user: a.nullable(a.string()) }),
                handler: (_, call) => ({ user: call.testUser ?? null }),
            }),
        );
        await client.invoke('1', 'whoami', undefined, {
            headers: new ArriHeaders({ authorization: 'alice' }),
        });
        expect(decode(await client.waitForEnd('1'))).toEqual({ user: 'alice' });
    });

    test('throwing before next() rejects the call before the input is decoded', async () => {
        const { app, client } = setup();
        const log: string[] = [];
        app.use(() => {
            throw defineError('UNAUTHENTICATED', { message: 'who are you' });
        });
        app.rpc('echo', echoRpc(log));
        // invalid input: auth still wins, so schema errors aren't revealed to unauthenticated clients
        await client.invoke('1', 'echo', { n: 'one' });
        const msg = await client.waitForEnd('1');
        expect(decode(msg)).toMatchObject({
            code: 'UNAUTHENTICATED',
            message: 'who are you',
        });
        expect(log).toEqual([]);
    });

    test('code after next() runs when the call fails', async () => {
        const { app, client } = setup();
        const log: string[] = [];
        app.use(async (_, next) => {
            log.push('before');
            const result = await next();
            log.push(result.ok ? 'after: ok' : `after: ${result.error.code}`);
        });
        app.rpc(
            'fails',
            defineRpc({
                input: undefined,
                output: undefined,
                handler() {
                    throw defineError('NOT_FOUND');
                },
            }),
        );
        app.rpc('echo', echoRpc());
        await client.invoke('1', 'fails');
        await client.invoke('2', 'echo', { n: 1 });
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'NOT_FOUND',
        });
        expect((await client.waitForEnd('2')).type).toBe('OK');
        expect(log).toEqual([
            'before',
            'after: NOT_FOUND',
            'before',
            'after: ok',
        ]);
    });

    test('next() reports errors from decoding, the handler, and encoding', async () => {
        const { app, client } = setup();
        const seen: string[] = [];
        app.use(async (_, next) => {
            const result = await next();
            if (!result.ok) seen.push(result.error.code);
        });
        app.rpc('echo', echoRpc());
        app.rpc(
            'fails',
            defineRpc({
                input: undefined,
                output: undefined,
                handler() {
                    throw defineError('NOT_FOUND');
                },
            }),
        );
        app.rpc(
            'badOutput',
            defineRpc({
                input: undefined,
                output: Num,
                handler: () => ({ n: 'one' }) as any,
            }),
        );
        await client.invoke('1', 'echo', { n: 'one' });
        await client.invoke('2', 'fails');
        await client.invoke('3', 'badOutput');
        for (const reqId of ['1', '2', '3']) await client.waitForEnd(reqId);
        expect(seen).toEqual([
            'INVALID_INPUT',
            'NOT_FOUND',
            'OUTPUT_ENCODING_ERROR',
        ]);
    });

    test('errors that are not ArriErrors become INTERNAL, with the original as cause', async () => {
        const app = new ArriApp({ onError() {} });
        const transport = new TestAdapter();
        app.transport(transport);
        const client = transport.connect();
        let reported: unknown;
        const original = new Error('database password is hunter2');
        app.use(async (_, next) => {
            const result = await next();
            if (!result.ok) reported = result.error;
        });
        app.rpc(
            'fails',
            defineRpc({
                input: undefined,
                output: undefined,
                handler() {
                    throw original;
                },
            }),
        );
        await client.invoke('1', 'fails');
        const end = await client.waitForEnd('1');
        const sent = textDecoder.decode(
            end.type === 'ERROR' ? end.body : undefined,
        );
        expect(reported).toMatchObject({
            code: 'INTERNAL',
            message: 'internal server error',
            cause: original,
        });
        // the client gets none of the original's details
        expect(JSON.parse(sent)).toStrictEqual({
            code: 'INTERNAL',
            message: 'internal server error',
        });
    });

    test('outer middleware sees errors thrown by inner middleware', async () => {
        const { app, client } = setup();
        let seen: string | undefined;
        app.use(async (_, next) => {
            const result = await next();
            if (!result.ok) seen = result.error.code;
        });
        app.use(() => {
            throw defineError('UNAUTHENTICATED');
        });
        app.rpc('echo', echoRpc());
        await client.invoke('1', 'echo', { n: 1 });
        await client.waitForEnd('1');
        expect(seen).toBe('UNAUTHENTICATED');
    });

    test('throwing after next() fails a call that succeeded', async () => {
        const { app, client } = setup();
        app.use(async (_, next) => {
            await next();
            throw defineError('INTERNAL', { message: 'audit log is down' });
        });
        app.rpc('echo', echoRpc());
        await client.invoke('1', 'echo', { n: 1 });
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'INTERNAL',
            message: 'audit log is down',
        });
    });

    test('a middleware can replace the error', async () => {
        const { app, client } = setup();
        app.use(async (_, next) => {
            const result = await next();
            if (!result.ok) {
                throw defineError('INTERNAL', { message: 'something broke' });
            }
        });
        app.rpc(
            'fails',
            defineRpc({
                input: undefined,
                output: undefined,
                handler() {
                    throw new Error('database password is hunter2');
                },
            }),
        );
        await client.invoke('1', 'fails');
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'INTERNAL',
            message: 'something broke',
        });
    });

    test('ignoring a failed result does not turn it into a success', async () => {
        const { app, client } = setup();
        app.use(async (_, next) => {
            await next();
        });
        app.rpc('echo', echoRpc());
        await client.invoke('1', 'echo', { n: 'one' });
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'INVALID_INPUT',
        });
    });

    test('returning without calling next() is an INTERNAL error', async () => {
        const { app, client } = setup();
        const log: string[] = [];
        app.use(() => {});
        app.rpc('echo', echoRpc(log));
        await client.invoke('1', 'echo', { n: 1 });
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'INTERNAL',
        });
        expect(log).toEqual([]);
    });

    test('calling next() twice returns the same result without running the call again', async () => {
        const { app, client } = setup();
        const log: string[] = [];
        const results: unknown[] = [];
        app.use(async (_, next) => {
            results.push(await next());
            results.push(await next());
        });
        app.rpc('echo', echoRpc(log));
        await client.invoke('1', 'echo', { n: 1 });
        expect((await client.waitForEnd('1')).type).toBe('OK');
        expect(log).toEqual(['handler']);
        expect(results).toEqual([{ ok: true }, { ok: true }]);
    });

    test('a middleware that does not await next() still waits for the handler', async () => {
        const { app, client } = setup();
        app.use((_, next) => {
            void next();
        });
        app.rpc(
            'slow',
            defineRpc({
                input: undefined,
                output: Num,
                async handler() {
                    await sleep(10);
                    return { n: 1 };
                },
            }),
        );
        await client.invoke('1', 'slow');
        expect(decode(await client.waitForEnd('1'))).toEqual({ n: 1 });
    });

    test('middleware added after a procedure is registered still applies', async () => {
        const { app, client } = setup();
        app.rpc('echo', echoRpc());
        app.use(() => {
            throw defineError('UNAVAILABLE');
        });
        await client.invoke('1', 'echo', { n: 1 });
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'UNAVAILABLE',
        });
    });

    test('built-in procedures run app middleware', async () => {
        const { app, client } = setup();
        app.use((call, next) => {
            if (call.rpcName === 'arri.describe') {
                throw defineError('UNAUTHENTICATED');
            }
            return next();
        });
        await client.invoke('1', 'arri.describe');
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'UNAUTHENTICATED',
        });
    });

    describe('output streams', () => {
        const countTo = defineOutStreamRpc({
            input: a.object({ max: a.int32() }),
            output: Num,
            async *handler(input) {
                for (let n = 1; n <= input.max; n++) yield { n };
            },
        });

        test('an error before next() is sent without STREAM_START', async () => {
            const { app, client } = setup();
            app.use(() => {
                throw defineError('PERMISSION_DENIED');
            });
            app.rpc('countTo', countTo);
            await client.invoke('1', 'countTo', { max: 2 });
            await client.waitForEnd('1');
            expect(client.messagesFor('1').map((m) => m.type)).toEqual([
                'ERROR',
            ]);
        });

        test('next() resolves once every item has been sent, before STREAM_END', async () => {
            const { app, client } = setup();
            const seenAfterNext: string[] = [];
            app.use(async (_, next) => {
                await next();
                seenAfterNext.push(
                    ...client.messagesFor('1').map((m) => m.type),
                );
            });
            app.rpc('countTo', countTo);
            await client.invoke('1', 'countTo', { max: 2 });
            await client.waitForEnd('1');
            expect(seenAfterNext).toEqual([
                'STREAM_START',
                'STREAM_DATA',
                'STREAM_DATA',
            ]);
            const messages = client.messagesFor('1');
            expect(messages[messages.length - 1]?.type).toBe('STREAM_END');
        });

        test('next() reports a cancelled stream as CANCELLED', async () => {
            const { app, client } = setup();
            let error: any;
            app.use(async (_, next) => {
                const result = await next();
                if (!result.ok) error = result.error;
            });
            app.rpc(
                'forever',
                defineOutStreamRpc({
                    input: undefined,
                    output: Num,
                    async *handler() {
                        while (true) {
                            yield { n: 1 };
                            await sleep(5);
                        }
                    },
                }),
            );
            await client.invoke('1', 'forever');
            await client.waitForData('1', 1);
            await client.cancel('1');
            await sleep(15);
            expect(error).toMatchObject({ code: 'CANCELLED' });
            // nothing is sent after a cancel
            expect(
                client.messagesFor('1').filter((m) => m.type === 'ERROR'),
            ).toEqual([]);
        });
    });

    test('input stream items sent while middleware runs are delivered', async () => {
        const { app, client } = setup();
        app.use(async (_, next) => {
            await sleep(10);
            await next();
        });
        app.rpc(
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
        await client.invoke('1', 'sum');
        await client.startStream('1');
        await client.sendData('1', { n: 2 });
        await client.sendData('1', { n: 3 });
        await client.endStream('1');
        expect(decode(await client.waitForEnd('1'))).toEqual({ n: 5 });
    });
});

describe('services', () => {
    test('procedures are registered under the service name', async () => {
        const { app, client } = setup();
        const users = new ArriService('users');
        users.rpc('echo', echoRpc());
        app.service(users);
        expect([...app.getRpcs().keys()]).toEqual(['users.echo']);
        await client.invoke('1', 'users.echo', { n: 4 });
        expect(decode(await client.waitForEnd('1'))).toEqual({ n: 4 });
    });

    test('nested services, with middleware from the outside in', async () => {
        const { app, client } = setup();
        const log: string[] = [];
        const tag =
            (name: string): Middleware =>
            (_, next) => {
                log.push(name);
                return next();
            };
        app.use(tag('app'));
        const users = new ArriService('users');
        users.use(tag('users'));
        const admin = new ArriService('admin');
        admin.use(tag('admin'));
        admin.rpc('echo', echoRpc(log));
        users.service(admin);
        app.service(users);
        await client.invoke('1', 'users.admin.echo', { n: 1 });
        await client.waitForEnd('1');
        expect(log).toEqual(['app', 'users', 'admin', 'handler']);
    });

    test('service middleware only applies inside the service', async () => {
        const { app, client } = setup();
        const users = new ArriService('users');
        users.use(() => {
            throw defineError('UNAUTHENTICATED');
        });
        users.rpc('echo', echoRpc());
        app.service(users);
        app.rpc('echo', echoRpc());
        await client.invoke('1', 'echo', { n: 1 });
        await client.invoke('2', 'users.echo', { n: 1 });
        expect((await client.waitForEnd('1')).type).toBe('OK');
        expect(decode(await client.waitForEnd('2'))).toMatchObject({
            code: 'UNAUTHENTICATED',
        });
    });

    test('procedures, middleware, and child services added after attaching still apply', async () => {
        const { app, client } = setup();
        const users = new ArriService('users');
        app.service(users);
        users.rpc('echo', echoRpc());
        const admin = new ArriService('admin');
        users.service(admin);
        admin.rpc('echo', echoRpc());
        users.use(
            defineMiddleware(() => {
                throw defineError('PERMISSION_DENIED');
            }),
        );
        expect([...app.getRpcs().keys()]).toEqual([
            'users.echo',
            'users.admin.echo',
        ]);
        await client.invoke('1', 'users.admin.echo', { n: 1 });
        expect(decode(await client.waitForEnd('1'))).toMatchObject({
            code: 'PERMISSION_DENIED',
        });
    });

    test('a service can only have one parent', () => {
        const app = new ArriApp();
        const users = new ArriService('users');
        app.service(users);
        expect(() => app.service(users)).toThrow('already has a parent');
        const other = new ArriService('other');
        expect(() => other.service(users)).toThrow('already has a parent');
    });

    test('names that collide with existing procedures throw', () => {
        const app = new ArriApp();
        app.rpc('users.echo', noop);
        const users = defineService('users', { echo: noop });
        expect(() => app.service(users)).toThrow('already registered');
    });

    test('services cannot use the reserved arri. prefix', () => {
        const app = new ArriApp();
        expect(() => app.service(new ArriService('arri'))).toThrow('reserved');
        expect(() => app.service(new ArriService('Arri'))).toThrow('reserved');
    });

    test('invalid service names', () => {
        for (const name of ['', '.users', 'users.', 'a..b', 'has space']) {
            expect(() => new ArriService(name)).toThrow(
                'not a valid service name',
            );
        }
        expect(new ArriService('users.admin').name).toBe('users.admin');
    });

    test('defineService', async () => {
        const { app, client } = setup();
        app.service(defineService('math', { echo: echoRpc() }));
        await client.invoke('1', 'math.echo', { n: 9 });
        expect(decode(await client.waitForEnd('1'))).toEqual({ n: 9 });
    });
});
