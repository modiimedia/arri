import {
    ArriHeaders,
    DEFAULT_CONTENT_TYPE,
    ErrorCode,
    ErrorMessage,
    isErrorCode,
    OkMessage,
    ServerMessage,
} from '@arrirpc/core';

import { ArriError } from './errors';
import {
    DEFAULT_MAX_BUFFERED_OUTPUT_BYTES,
    HttpResponse,
    startHeartbeat,
    textDecoder,
    textEncoder,
} from './utils';

/**
 * See "Error Codes to HTTP Status Codes" in the HTTP binding spec. Client error codes are never sent
 * by servers, so they have no mapping.
 */
export const ERROR_CODE_TO_HTTP_STATUS: Partial<Record<ErrorCode, number>> = {
    PROTOCOL_ERROR: 400,
    PROCEDURE_NOT_FOUND: 404,
    INVALID_INPUT: 400,
    UNSUPPORTED_CONTENT_TYPE: 415,
    NOT_ACCEPTABLE: 406,
    MESSAGE_TOO_LARGE: 413,
    OUTPUT_ENCODING_ERROR: 500,
    BAD_REQUEST: 400,
    UNAUTHENTICATED: 401,
    PERMISSION_DENIED: 403,
    NOT_FOUND: 404,
    CONFLICT: 409,
    FAILED_PRECONDITION: 412,
    RATE_LIMITED: 429,
    INTERNAL: 500,
    UNIMPLEMENTED: 501,
    UNAVAILABLE: 503,
    TIMEOUT: 504,
    UNKNOWN: 500,
};

export function httpStatusForErrorCode(code: string): number {
    return (isErrorCode(code) ? ERROR_CODE_TO_HTTP_STATUS[code] : 500) ?? 500;
}

/**
 * Header names that have special meaning in HTTP or in this binding. Never copied between Arri
 * headers and HTTP headers in either direction.
 */
export const PROTECTED_HTTP_HEADERS: ReadonlySet<string> = new Set([
    'connection',
    'content-encoding',
    'content-length',
    'expect',
    'host',
    'keep-alive',
    'last-event-id',
    'proxy-authenticate',
    'proxy-authorization',
    'proxy-connection',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
]);

export function errorResponse(err: ArriError): Response {
    return messageResponse(err.toMessage(undefined));
}

/**
 * An OK or ERROR message as a complete HTTP response.
 */
export function messageResponse(msg: OkMessage | ErrorMessage): Response {
    const headers = toHttpHeaders(msg.headers);
    headers.set('content-type', msg.contentType ?? DEFAULT_CONTENT_TYPE);
    const status = msg.type === 'OK' ? 200 : statusForErrorBody(msg.body);
    return new HttpResponse(asBody(msg.body), { status, headers });
}

function statusForErrorBody(body: Uint8Array | undefined): number {
    if (!body) return 500;
    try {
        const parsed: unknown = JSON.parse(textDecoder.decode(body));
        if (parsed && typeof parsed === 'object' && 'code' in parsed) {
            return httpStatusForErrorCode(String(parsed.code));
        }
    } catch {
        // not an error body. fall through
    }
    return 500;
}

function toHttpHeaders(arriHeaders: ArriHeaders): Headers {
    const headers = new Headers();
    for (const [key, value] of arriHeaders) {
        if (PROTECTED_HTTP_HEADERS.has(key)) continue;
        headers.set(key, value);
    }
    return headers;
}

/**
 * `Response` accepts any `Uint8Array`, but TypeScript's DOM types only accept ones backed by an
 * `ArrayBuffer`. Every body core produces is.
 */
function asBody(body: Uint8Array | undefined): BodyInit | null {
    return body && body.byteLength > 0
        ? (body as Uint8Array<ArrayBuffer>)
        : null;
}

/**
 * Why a call's response ended before its final message.
 */
export type AbandonReason = string;

/**
 * The HTTP response for one call. Core's messages for the call go in through {@link write} and come
 * out as a plain response (OK / ERROR before the stream starts) or as a Server-Sent Events stream.
 */
export class HttpCallResponse {
    readonly response: Promise<Response>;
    private resolveResponse!: (response: Response) => void;
    private controller: ReadableStreamDefaultController<Uint8Array> | undefined;
    private state: 'pending' | 'streaming' | 'done' = 'pending';
    private stopHeartbeat: (() => void) | undefined;
    /** Resolved once the client reads enough of the stream, or the response is done */
    private drained:
        | { promise: Promise<void>; resolve: () => void }
        | undefined;

    /**
     * @param onDone runs once, when the response is complete. `abandonReason` is set when the call may
     * still be running and should be stopped (the client went away, or the output couldn't be written).
     * @param heartbeatIntervalMs how often an open event stream gets a HEARTBEAT event. `null` sends
     * none.
     * @param maxBufferedOutputBytes how much of an event stream may wait for the client to read it
     * before {@link ready} waits. `null` means no limit.
     */
    constructor(
        private readonly onDone: (abandonReason?: AbandonReason) => void,
        private readonly heartbeatIntervalMs: number | null = null,
        private readonly maxBufferedOutputBytes:
            | number
            | null = DEFAULT_MAX_BUFFERED_OUTPUT_BYTES,
    ) {
        this.response = new Promise((resolve) => {
            this.resolveResponse = resolve;
        });
    }

    get isDone(): boolean {
        return this.state === 'done';
    }

    /**
     * Resolves once there's room for more output: right away, unless more than
     * `maxBufferedOutputBytes` of the event stream is waiting for the client to read it. Then it
     * waits for the client to catch up (or go away), so a slow client pauses the call's output
     * instead of making the server buffer it.
     */
    ready(): Promise<void> {
        if (this.state !== 'streaming' || this.controller!.desiredSize! > 0) {
            return Promise.resolve();
        }
        if (!this.drained) {
            let resolve!: () => void;
            const promise = new Promise<void>((res) => {
                resolve = res;
            });
            this.drained = { promise, resolve };
        }
        return this.drained.promise;
    }

    private resolveDrained() {
        const drained = this.drained;
        this.drained = undefined;
        drained?.resolve();
    }

    /**
     * Returns a promise for `STREAM_DATA`: see {@link ready}. Only the handler's output waits, so
     * final messages and GOAWAY still go out to a client that has stopped reading.
     */
    write(msg: ServerMessage): void | Promise<void> {
        if (this.state === 'done') return;
        switch (msg.type) {
            case 'OK':
                return this.respond(messageResponse(msg));
            case 'ERROR':
                if (this.state === 'streaming') {
                    this.enqueue(sseEvent('ERROR', msg.body));
                    return this.closeStream();
                }
                return this.respond(messageResponse(msg));
            case 'STREAM_START':
                this.startStream(msg.headers);
                return;
            case 'STREAM_DATA': {
                this.startStream();
                if (msg.body && containsLineBreak(msg.body)) {
                    // SSE is line based. Writing these bytes would corrupt the stream.
                    this.enqueue(
                        sseEvent(
                            'ERROR',
                            new ArriError('OUTPUT_ENCODING_ERROR', {
                                message:
                                    'stream item contains a line break and cannot be sent over SSE',
                            }).toMessage(undefined).body,
                        ),
                    );
                    return this.closeStream('output cannot be sent over SSE');
                }
                this.enqueue(sseData(msg.msgId, msg.body));
                return this.ready();
            }
            case 'STREAM_END':
                this.startStream();
                this.enqueue(
                    sseEvent(
                        'STREAM_END',
                        msg.reason
                            ? textEncoder.encode(singleLine(msg.reason))
                            : undefined,
                    ),
                );
                return this.closeStream();
            case 'HEARTBEAT':
                // skipped while backed up: data is still on its way, which keeps the client's timer alive
                if (
                    this.state === 'streaming' &&
                    this.controller!.desiredSize! > 0
                ) {
                    this.enqueue(sseEvent('HEARTBEAT', undefined));
                }
                return;
            case 'CONNECTION_START':
            case 'GOAWAY':
                // HTTP has no use for these. A GOAWAY is followed by UNAVAILABLE for any new call.
                return;
            default:
                msg satisfies never;
        }
    }

    /**
     * The call ended without a final message (e.g. the app stopped).
     */
    abort(err: ArriError): void {
        this.write(err.toMessage(undefined));
    }

    /**
     * The client is gone. Nothing more is written.
     */
    abandon(reason: AbandonReason): void {
        if (this.state === 'done') return;
        const wasPending = this.state === 'pending';
        this.state = 'done';
        this.stopHeartbeat?.();
        this.resolveDrained();
        try {
            this.controller?.close();
        } catch {
            // already closed or cancelled
        }
        if (wasPending) {
            // Usually nobody reads this, but whatever awaits the response shouldn't hang. CANCELLED is
            // a client-side code that servers never send, so this is a bare 499 (nginx's "client
            // closed request") rather than an Arri error.
            this.resolveResponse(new HttpResponse(null, { status: 499 }));
        }
        this.onDone(reason);
    }

    private respond(response: Response) {
        if (this.state === 'streaming') {
            // only reachable if core sent OK for a streaming call
            return this.closeStream();
        }
        this.state = 'done';
        this.resolveResponse(response);
        this.onDone();
    }

    private startStream(arriHeaders?: ArriHeaders) {
        if (this.state !== 'pending') return;
        this.state = 'streaming';
        const headers = arriHeaders
            ? toHttpHeaders(arriHeaders)
            : new Headers();
        headers.set('content-type', 'text/event-stream');
        headers.set('cache-control', 'no-cache');
        // stops nginx from buffering the stream
        headers.set('x-accel-buffering', 'no');
        if (this.heartbeatIntervalMs !== null) {
            headers.set('heartbeat-interval', String(this.heartbeatIntervalMs));
            this.stopHeartbeat = startHeartbeat(this.heartbeatIntervalMs, () =>
                this.write({ type: 'HEARTBEAT' }),
            );
        }
        const stream = new ReadableStream<Uint8Array>(
            {
                start: (controller) => {
                    this.controller = controller;
                },
                // called once the client has read enough that the queue is below its limit
                pull: () => this.resolveDrained(),
                cancel: () => this.abandon('client closed the stream'),
            },
            new ByteLengthQueuingStrategy({
                highWaterMark: this.maxBufferedOutputBytes ?? Infinity,
            }),
        );
        this.resolveResponse(
            new HttpResponse(stream, { status: 200, headers }),
        );
    }

    private enqueue(chunk: Uint8Array) {
        if (this.state !== 'streaming') return;
        try {
            this.controller!.enqueue(chunk);
        } catch {
            this.abandon('client closed the stream');
        }
    }

    private closeStream(abandonReason?: AbandonReason) {
        if (this.state === 'done') return;
        this.state = 'done';
        this.stopHeartbeat?.();
        this.resolveDrained();
        try {
            this.controller?.close();
        } catch {
            // already closed or cancelled
        }
        this.onDone(abandonReason);
    }
}

const SSE_DATA_PREFIX = textEncoder.encode('data: ');
const SSE_EVENT_END = textEncoder.encode('\n\n');

function sseData(msgId: string | undefined, body: Uint8Array | undefined) {
    const idLine = msgId
        ? textEncoder.encode(`id: ${singleLine(msgId)}\n`)
        : undefined;
    return concat([idLine, SSE_DATA_PREFIX, body, SSE_EVENT_END]);
}

/**
 * An event needs a `data` line, even an empty one, or `EventSource` never dispatches it.
 */
function sseEvent(name: string, data: Uint8Array | undefined) {
    return concat([
        textEncoder.encode(`event: ${name}\n`),
        SSE_DATA_PREFIX,
        data,
        SSE_EVENT_END,
    ]);
}

function concat(parts: (Uint8Array | undefined)[]): Uint8Array {
    let length = 0;
    for (const part of parts) length += part?.byteLength ?? 0;
    const result = new Uint8Array(length);
    let offset = 0;
    for (const part of parts) {
        if (!part) continue;
        result.set(part, offset);
        offset += part.byteLength;
    }
    return result;
}

function containsLineBreak(bytes: Uint8Array): boolean {
    return bytes.includes(0x0a) || bytes.includes(0x0d);
}

function singleLine(value: string): string {
    return value.replace(/[\r\n]+/g, ' ');
}
