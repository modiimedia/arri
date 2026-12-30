import { setTimeout as sleep } from 'node:timers/promises';

import { RPC_KINDS } from '@arrirpc/core';

import { ArriApp, ArriAppOptions } from './core';
import { defaultErrorReporter, ErrorContext } from './error_reporting';
import { ArriService } from './service';
import { TestAdapter } from './test_adapter';
import { ArriWorker, defineWorker, isWorker } from './worker';

function setup(options: ArriAppOptions = {}) {
    const reported: { error: unknown; context: ErrorContext }[] = [];
    const app = new ArriApp({
        onError: (error, context) => reported.push({ error, context }),
        ...options,
    });
    const transport = new TestAdapter();
    app.transport(transport);
    return { app, transport, reported };
}

function untilAborted(signal: AbortSignal) {
    return new Promise<void>((resolve) => {
        if (signal.aborted) return resolve();
        signal.addEventListener('abort', () => resolve(), { once: true });
    });
}

test('defineWorker() and isWorker()', () => {
    const handler = () => {};
    expect(defineWorker(handler)).toStrictEqual({ start: handler });
    const worker: ArriWorker = { name: 'a', start: handler };
    expect(defineWorker(worker)).toBe(worker);
    expect(isWorker(worker)).toBe(true);
    expect(isWorker(handler)).toBe(false);
    expect(isWorker({ start: 1 })).toBe(false);
    expect(isWorker(null)).toBe(false);
});

describe('workers', () => {
    test("don't run until the app starts", async () => {
        const { app } = setup();
        const start = vi.fn();
        app.registerWorker(start);
        app.getAppDefinition();
        await Promise.resolve();
        expect(start).not.toHaveBeenCalled();
        await app.start();
        expect(start).toHaveBeenCalledTimes(1);
        await app.stop();
    });

    test('start and stop in order with the app', async () => {
        const events: string[] = [];
        const { app, transport } = setup({
            onStart: () => {
                events.push(
                    `onStart 1 (transport started: ${transport.isStarted})`,
                );
            },
            onStop: () => {
                events.push(
                    `onStop 1 (transport started: ${transport.isStarted})`,
                );
            },
        });
        app.onStart(() => {
            events.push('onStart 2');
        });
        app.onStop(() => {
            events.push('onStop 2');
        });
        let signal: AbortSignal | undefined;
        app.registerWorker({
            name: 'loop',
            async start(s) {
                signal = s;
                events.push(
                    `worker start (transport started: ${transport.isStarted})`,
                );
                await untilAborted(s);
                await sleep(5);
                events.push('worker returned');
            },
            stop() {
                events.push(`worker stop (aborted: ${signal?.aborted})`);
            },
        });
        await app.start();
        expect(signal?.aborted).toBe(false);
        await app.stop();
        expect(events).toStrictEqual([
            'onStart 1 (transport started: false)',
            'onStart 2',
            'worker start (transport started: true)',
            'worker stop (aborted: true)',
            'worker returned',
            'onStop 2',
            'onStop 1 (transport started: false)',
        ]);
    });

    test('get a fresh signal each time the app starts', async () => {
        const { app } = setup();
        const signals: AbortSignal[] = [];
        app.registerWorker((signal) => {
            signals.push(signal);
        });
        await app.start();
        await app.stop();
        await app.start();
        expect(signals.length).toBe(2);
        expect(signals[0]!.aborted).toBe(true);
        expect(signals[1]!.aborted).toBe(false);
        await app.stop();
        expect(signals[1]!.aborted).toBe(true);
    });

    test('registered while the app is running start right away', async () => {
        const { app } = setup();
        await app.start();
        const start = vi.fn();
        app.registerWorker(start);
        expect(start).toHaveBeenCalledTimes(1);
        await app.stop();
    });

    test('can be registered by services', async () => {
        const { app } = setup();
        const started: string[] = [];
        const worker = (name: string) =>
            defineWorker({
                name,
                start() {
                    started.push(name);
                },
            });
        const users = new ArriService('users');
        users.registerWorker(worker('before attach'));
        const admin = new ArriService('admin');
        admin.registerWorker(worker('nested'));
        users.service(admin);
        app.service(users);
        users.registerWorker(worker('after attach'));
        await app.start();
        expect(started).toStrictEqual([
            'before attach',
            'nested',
            'after attach',
        ]);
        await app.stop();
    });

    test('errors are reported to onError', async () => {
        const { app, reported } = setup();
        const startError = new Error('start failed');
        const stopError = new Error('stop failed');
        const failing = defineWorker({
            name: 'failing',
            start() {
                throw startError;
            },
            stop() {
                throw stopError;
            },
        });
        app.registerWorker(failing);
        await app.start();
        await sleep(0);
        expect(reported).toStrictEqual([
            {
                error: startError,
                context: { source: 'worker', worker: failing },
            },
        ]);
        await app.stop();
        expect(reported[1]).toStrictEqual({
            error: stopError,
            context: { source: 'worker', worker: failing },
        });
        expect(reported.length).toBe(2);
    });

    test("an abort error after the app stops isn't reported", async () => {
        const { app, reported } = setup();
        let returned = false;
        app.registerWorker(async (signal) => {
            try {
                await sleep(60_000, undefined, { signal });
            } finally {
                returned = true;
            }
        });
        app.registerWorker((signal) =>
            untilAborted(signal).then(() => {
                throw signal.reason;
            }),
        );
        await app.start();
        await app.stop();
        expect(returned).toBe(true);
        expect(reported).toStrictEqual([]);
    });

    test('an abort error before the app stops is reported', async () => {
        const { app, reported } = setup();
        const error = new DOMException('aborted', 'AbortError');
        app.registerWorker(() => {
            throw error;
        });
        await app.start();
        await sleep(0);
        expect(reported.map((r) => r.error)).toStrictEqual([error]);
        await app.stop();
    });

    test('a worker that keeps running is reported, and stop() still resolves', async () => {
        const { app, reported } = setup();
        const stuck = defineWorker({
            name: 'stuck',
            start: () => new Promise<void>(() => {}),
        });
        app.registerWorker(stuck);
        app.registerWorker((signal) => untilAborted(signal));
        await app.start();
        await app.stop({ graceful: false, timeoutMs: 20 });
        expect(app.state).toBe('stopped');
        expect(reported.length).toBe(1);
        expect(reported[0]!.context).toStrictEqual({
            source: 'worker',
            worker: stuck,
        });
        expect((reported[0]!.error as Error).message).toBe(
            'worker "stuck" was still running 20ms after the app stopped. Workers should return once their signal is aborted.',
        );
    });
});

describe('lifecycle hooks', () => {
    test('a throwing onStart hook makes start() reject', async () => {
        const { app, transport } = setup();
        const onStop = vi.fn();
        const worker = vi.fn();
        const laterHook = vi.fn();
        app.onStart(() => {
            throw new Error('database unreachable');
        });
        app.onStart(laterHook);
        app.onStop(onStop);
        app.registerWorker(worker);
        await expect(app.start()).rejects.toThrow('database unreachable');
        expect(app.state).toBe('stopped');
        expect(laterHook).not.toHaveBeenCalled();
        expect(transport.startCount).toBe(0);
        expect(worker).not.toHaveBeenCalled();
        await app.stop();
        expect(onStop).not.toHaveBeenCalled();
    });

    test('onStop hooks run when a transport fails to start', async () => {
        const { app } = setup();
        const onStop = vi.fn();
        const worker = vi.fn();
        app.onStop(onStop);
        app.registerWorker(worker);
        app.transport({
            name: 'broken',
            supportedKinds: RPC_KINDS,
            attach() {},
            start() {
                throw new Error('port in use');
            },
        });
        await expect(app.start()).rejects.toThrow('port in use');
        expect(onStop).toHaveBeenCalledTimes(1);
        expect(worker).not.toHaveBeenCalled();
        await app.stop();
        expect(onStop).toHaveBeenCalledTimes(1);
    });

    test("onStop hooks don't run if the app never started", async () => {
        const { app } = setup();
        const onStop = vi.fn();
        app.onStop(onStop);
        await app.stop();
        expect(onStop).not.toHaveBeenCalled();
    });

    test('onStop hooks run once per start', async () => {
        const { app } = setup();
        const onStop = vi.fn();
        app.onStop(onStop);
        await app.start();
        await Promise.all([app.stop(), app.stop()]);
        await app.stop();
        expect(onStop).toHaveBeenCalledTimes(1);
    });

    test('a throwing onStop hook is reported, and the others still run', async () => {
        const { app, reported } = setup();
        const error = new Error('close failed');
        const first = vi.fn();
        app.onStop(first);
        app.onStop(() => {
            throw error;
        });
        await app.start();
        await app.stop();
        expect(first).toHaveBeenCalledTimes(1);
        expect(reported).toStrictEqual([
            { error, context: { source: 'stop_hook' } },
        ]);
        expect(app.state).toBe('stopped');
    });

    test('hooks can be removed', async () => {
        const { app } = setup();
        const onStart = vi.fn();
        const onStop = vi.fn();
        const removeStart = app.onStart(onStart);
        const removeStop = app.onStop(onStop);
        removeStart();
        removeStop();
        removeStop();
        await app.start();
        await app.stop();
        expect(onStart).not.toHaveBeenCalled();
        expect(onStop).not.toHaveBeenCalled();
    });
});

test('the default reporter names the worker', () => {
    const spy = vi.spyOn(console, 'error').mockImplementation(() => {});
    const error = new Error('boom');
    defaultErrorReporter(error, {
        source: 'worker',
        worker: { name: 'emails', start() {} },
    });
    defaultErrorReporter(error, { source: 'worker', worker: { start() {} } });
    expect(spy.mock.calls).toStrictEqual([
        ['[arri] unexpected error (worker "emails")', error],
        ['[arri] unexpected error (a worker)', error],
    ]);
    spy.mockRestore();
});
