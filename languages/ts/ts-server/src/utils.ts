import { nullableOption } from '@arrirpc/core';
import { FastResponse } from 'srvx';

export type MaybePromise<T> = Promise<T> | T;

export const textEncoder = new TextEncoder();
export const textDecoder = new TextDecoder('utf8');

/**
 * The class the HTTP adapter makes its responses with. On Node this is srvx's `FastResponse`, which
 * srvx's Node server writes to the socket without first building a native `Response`, about 5µs
 * less per response. On other runtimes srvx exports the native `Response`. Either way the result is
 * a `Response` (`instanceof` included) to any other server or code that reads it.
 */
export const HttpResponse: typeof Response = FastResponse;

// what `new URL()` would rewrite in a pathname: dot segments, and characters it percent-encodes or
// treats as separators
const PATHNAME_NEEDS_URL_PARSING =
    // eslint-disable-next-line no-control-regex -- control characters are among those it percent-encodes
    /(?:^|\/)(?:\.|%2e){1,2}(?:\/|$)|[\\^#"<>{}`\x00-\x20\x7f-\uffff]/i;

/**
 * The pathname of an absolute URL, the same as `new URL(url).pathname` but without parsing the
 * whole URL when the path is plain.
 */
export function requestPathname(url: string): string {
    const schemeEnd = url.indexOf('://');
    const start = schemeEnd === -1 ? -1 : url.indexOf('/', schemeEnd + 3);
    if (start === -1) return new URL(url).pathname;
    const queryStart = url.indexOf('?', start);
    const pathname =
        queryStart === -1 ? url.slice(start) : url.slice(start, queryStart);
    return PATHNAME_NEEDS_URL_PARSING.test(pathname)
        ? new URL(url).pathname
        : pathname;
}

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
