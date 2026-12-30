import { nullableOption } from '@arrirpc/core';

export type MaybePromise<T> = Promise<T> | T;

export const textEncoder = new TextEncoder();
export const textDecoder = new TextDecoder('utf8');

/**
 * How often adapters send HEARTBEAT by default. Below the 30 to 60 second idle timeouts common in
 * proxies and load balancers, so idle streams aren't cut off.
 */
export const DEFAULT_HEARTBEAT_INTERVAL_MS = 20_000;

/**
 * How much output may wait to be sent to a client before calls stop producing more. See the
 * adapters' `maxBufferedOutputBytes`.
 */
export const DEFAULT_MAX_BUFFERED_OUTPUT_BYTES = 1024 * 1024;

/**
 * Calls `beat` every `intervalMs` until the returned function is called. Does nothing if
 * `intervalMs` is `null`. The timer doesn't keep the process alive.
 */
export function startHeartbeat(
    intervalMs: number | null,
    beat: () => void,
): () => void {
    if (intervalMs === null) return () => {};
    const timer = setInterval(beat, intervalMs);
    (timer as { unref?: () => void }).unref?.();
    return () => clearInterval(timer);
}

/**
 * Reads an adapter's `heartbeatIntervalMs` option. `null` means no heartbeats.
 */
export function heartbeatIntervalOption(
    value: number | null | undefined,
): number | null {
    return nullableOption('heartbeatIntervalMs', value, {
        default: DEFAULT_HEARTBEAT_INTERVAL_MS,
        allowed: 'positive',
        nullMeans: 'to send no heartbeats',
    });
}

/**
 * Reads an adapter's `maxBufferedOutputBytes` option. `null` means no limit.
 */
export function maxBufferedOutputBytesOption(
    value: number | null | undefined,
): number | null {
    return nullableOption('maxBufferedOutputBytes', value, {
        default: DEFAULT_MAX_BUFFERED_OUTPUT_BYTES,
        allowed: 'positive',
        nullMeans: 'for no limit',
    });
}
