import type { MaybePromise } from './utils';

/**
 * Runs in the background while the app is running. See {@link ArriWorker}.
 */
export type WorkerHandler = (signal: AbortSignal) => MaybePromise<void>;

/**
 * Background work tied to the app's lifecycle, e.g. a queue consumer or a scheduled cleanup.
 *
 * `app.start()` calls `start()` and `app.stop()` stops it, so workers also restart with the app,
 * e.g. when `arri dev` reloads it. Nothing runs when the app is only imported, e.g. to read its
 * definition during `arri build`. On platforms that never call `app.start()` (serverless) workers
 * never run.
 */
export interface ArriWorker {
    /** Used when reporting the worker's errors */
    name?: string;
    /**
     * Runs once each time the app starts, without being awaited by `app.start()`. It can run until
     * `signal` is aborted (a loop), or set something up and return (e.g. a third-party queue
     * worker), with `stop()` tearing it down.
     *
     * Errors it throws are reported to the app's `onError`, except an `AbortError` (or the
     * signal's reason) thrown once the app is stopping, which is how APIs that take the signal
     * (e.g. `setTimeout` from `node:timers/promises`) end.
     */
    start(signal: AbortSignal): MaybePromise<void>;
    /**
     * Runs when the app stops, after `signal` is aborted. `app.stop()` then waits for `start()` to
     * finish too.
     */
    stop?(): MaybePromise<void>;
}

export function defineWorker(worker: ArriWorker | WorkerHandler): ArriWorker {
    if (typeof worker === 'function') {
        return { start: worker };
    }
    return worker;
}

export function isWorker(input: unknown): input is ArriWorker {
    return (
        typeof input === 'object' &&
        input !== null &&
        'start' in input &&
        typeof (input as { start: unknown }).start === 'function'
    );
}

interface WorkerRun {
    controller: AbortController;
    running: { worker: ArriWorker; done: Promise<void> }[];
}

/**
 * The lifecycle of the workers registered with one app: what `app.start()` and `app.stop()` call.
 */
export class WorkerPool {
    private readonly workers: ArriWorker[] = [];
    private run: WorkerRun | undefined;

    constructor(
        private readonly reportError: (
            error: unknown,
            worker: ArriWorker,
        ) => void,
    ) {}

    add(worker: ArriWorker): void {
        this.workers.push(worker);
        if (this.run) this.startWorker(worker, this.run);
    }

    start(): void {
        if (this.run) return;
        const run: WorkerRun = {
            controller: new AbortController(),
            running: [],
        };
        this.run = run;
        for (const worker of this.workers) this.startWorker(worker, run);
    }

    /**
     * Abort the signal, call every worker's `stop()`, and wait up to `timeoutMs` for their
     * `start()` to finish. Workers still running after that are reported, and left running.
     */
    async stop(timeoutMs: number): Promise<void> {
        const run = this.run;
        if (!run) return;
        this.run = undefined;
        run.controller.abort();
        await Promise.all(
            run.running.map(async ({ worker }) => {
                try {
                    await worker.stop?.();
                } catch (err) {
                    this.reportError(err, worker);
                }
            }),
        );
        const finished = new Set<WorkerRun['running'][number]>();
        const all = Promise.all(
            run.running.map((entry) =>
                entry.done.then(() => {
                    finished.add(entry);
                }),
            ),
        );
        let timer: ReturnType<typeof setTimeout> | undefined;
        const timedOut = new Promise<'timeout'>((resolve) => {
            timer = setTimeout(() => resolve('timeout'), timeoutMs);
        });
        try {
            if ((await Promise.race([all, timedOut])) !== 'timeout') return;
        } finally {
            clearTimeout(timer);
        }
        for (const entry of run.running) {
            if (finished.has(entry)) continue;
            this.reportError(
                new Error(
                    `${describeWorker(entry.worker)} was still running ${timeoutMs}ms after the app stopped. Workers should return once their signal is aborted.`,
                ),
                entry.worker,
            );
        }
    }

    private startWorker(worker: ArriWorker, run: WorkerRun) {
        const signal = run.controller.signal;
        const done = (async () => {
            try {
                await worker.start(signal);
            } catch (err) {
                // e.g. a sleep that rejects when the app stops: that's the worker stopping as asked
                if (signal.aborted && isAbortError(err, signal)) return;
                this.reportError(err, worker);
            }
        })();
        run.running.push({ worker, done });
    }
}

function isAbortError(error: unknown, signal: AbortSignal): boolean {
    return (
        error === signal.reason ||
        (error instanceof Error && error.name === 'AbortError')
    );
}

export function describeWorker(worker: ArriWorker): string {
    return worker.name ? `worker "${worker.name}"` : 'a worker';
}
