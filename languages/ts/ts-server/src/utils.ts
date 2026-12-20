export type MaybePromise<T> = Promise<T> | T;

export const textEncoder = new TextEncoder();
export const textDecoder = new TextDecoder('utf8');

/**
 * How often adapters send HEARTBEAT by default. Below the 30 to 60 second idle timeouts common in
 * proxies and load balancers, so idle streams aren't cut off.
 */
export const DEFAULT_HEARTBEAT_INTERVAL_MS = 20_000;

/**
 * Calls `beat` every `intervalMs` until the returned function is called. Does nothing if
 * `intervalMs` is 0. The timer doesn't keep the process alive.
 */
export function startHeartbeat(
    intervalMs: number,
    beat: () => void,
): () => void {
    if (!(intervalMs > 0)) return () => {};
    const timer = setInterval(beat, intervalMs);
    (timer as { unref?: () => void }).unref?.();
    return () => clearInterval(timer);
}
