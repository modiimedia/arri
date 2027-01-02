import { nullableOption } from '@arrirpc/core';

export const textEncoder = new TextEncoder();
export const textDecoder = new TextDecoder('utf8');

/**
 * A single-consumer async queue. The producer pushes items and then ends it or fails it; the
 * consumer iterates.
 */
export class AsyncQueue<T> implements AsyncIterable<T> {
    private readonly items: T[] = [];
    private waiting:
        | {
              resolve: (r: IteratorResult<T>) => void;
              reject: (e: unknown) => void;
          }
        | undefined;
    private state: 'open' | 'ended' | 'failed' = 'open';
    private error: unknown;
    private isIterating = false;

    /**
     * @param onReturn runs if the consumer stops iterating before the queue ends
     */
    constructor(private readonly onReturn?: () => void) {}

    get isOpen(): boolean {
        return this.state === 'open';
    }

    /**
     * The error the queue failed with, if it did
     */
    get failure(): unknown {
        return this.state === 'failed' ? this.error : undefined;
    }

    push(item: T): void {
        if (this.state !== 'open') return;
        if (this.waiting) {
            const { resolve } = this.waiting;
            this.waiting = undefined;
            resolve({ done: false, value: item });
            return;
        }
        this.items.push(item);
    }

    end(): void {
        if (this.state !== 'open') return;
        this.state = 'ended';
        if (this.waiting && this.items.length === 0) {
            const { resolve } = this.waiting;
            this.waiting = undefined;
            resolve({ done: true, value: undefined });
        }
    }

    fail(error: unknown): void {
        if (this.state !== 'open') return;
        this.state = 'failed';
        this.error = error;
        if (this.waiting && this.items.length === 0) {
            const { reject } = this.waiting;
            this.waiting = undefined;
            reject(error);
        }
    }

    [Symbol.asyncIterator](): AsyncIterator<T> {
        if (this.isIterating) {
            throw new Error('This stream can only be iterated once');
        }
        this.isIterating = true;
        return {
            next: () => {
                if (this.items.length > 0) {
                    return Promise.resolve({
                        done: false,
                        value: this.items.shift()!,
                    });
                }
                if (this.state === 'ended') {
                    return Promise.resolve({ done: true, value: undefined });
                }
                if (this.state === 'failed') {
                    return Promise.reject(this.error);
                }
                return new Promise((resolve, reject) => {
                    this.waiting = { resolve, reject };
                });
            },
            return: () => {
                if (this.state === 'open') {
                    // onReturn runs first so it still sees an open queue (e.g. to cancel the call)
                    this.onReturn?.();
                    this.end();
                }
                return Promise.resolve({ done: true, value: undefined });
            },
        };
    }
}

/**
 * Aborts the returned signal when `signal` aborts or `controller` is aborted
 */
export function linkSignal(
    controller: AbortController,
    signal: AbortSignal | undefined,
    onAbort: () => void,
): void {
    if (!signal) return;
    if (signal.aborted) {
        queueMicrotask(onAbort);
        return;
    }
    signal.addEventListener('abort', onAbort, { once: true });
    controller.signal.addEventListener(
        'abort',
        () => signal.removeEventListener('abort', onAbort),
        { once: true },
    );
}

/**
 * A connection that has been silent this many heartbeat intervals is treated as dead
 */
export const MISSED_HEARTBEATS_BEFORE_DEAD = 2;

/**
 * Notices a connection that has gone silent. Start it with the heartbeat interval the server
 * announced, and touch it whenever anything arrives from the server.
 */
export class HeartbeatWatchdog {
    private timer: ReturnType<typeof setTimeout> | undefined;
    private timeoutMs = 0;

    constructor(private readonly onSilent: (silentForMs: number) => void) {}

    /** Does nothing if `intervalMs` isn't a positive number */
    start(intervalMs: number): void {
        if (!(intervalMs > 0)) return;
        this.timeoutMs = intervalMs * MISSED_HEARTBEATS_BEFORE_DEAD;
        this.touch();
    }

    touch(): void {
        if (this.timeoutMs === 0) return;
        clearTimeout(this.timer);
        const timeoutMs = this.timeoutMs;
        this.timer = setTimeout(() => this.onSilent(timeoutMs), timeoutMs);
    }

    stop(): void {
        clearTimeout(this.timer);
        this.timeoutMs = 0;
    }
}

/**
 * How long a connection with no calls in progress stays open unless told otherwise
 */
export const DEFAULT_IDLE_TIMEOUT_MS = 60_000;

/**
 * Reads an `idleTimeoutMs` option. `null` means connections are never closed for being idle.
 */
export function idleTimeoutOption(
    value: number | null | undefined,
): number | null {
    return nullableOption('idleTimeoutMs', value, {
        default: DEFAULT_IDLE_TIMEOUT_MS,
        allowed: 'zero_or_more',
        nullMeans: 'to keep idle connections open',
    });
}

/**
 * Closes a connection once it has had no calls in progress for `timeoutMs`. Start it when the last
 * call ends, and stop it when a call starts.
 */
export class IdleTimer {
    private timer: ReturnType<typeof setTimeout> | undefined;

    constructor(
        private readonly timeoutMs: number | null,
        private readonly onIdle: (idleForMs: number) => void,
    ) {}

    /** Does nothing if the timeout is `null` */
    start(): void {
        this.stop();
        const timeoutMs = this.timeoutMs;
        if (timeoutMs === null) return;
        this.timer = setTimeout(() => {
            this.timer = undefined;
            this.onIdle(timeoutMs);
        }, timeoutMs);
        // closing an idle connection is no reason to keep a Node process running
        (this.timer as { unref?: () => void }).unref?.();
    }

    stop(): void {
        clearTimeout(this.timer);
        this.timer = undefined;
    }
}

export function trimTrailingSlashes(value: string): string {
    return value.replace(/\/+$/, '');
}
