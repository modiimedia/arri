import { ErrorCode } from '@arrirpc/core';

import { type AsyncQueue, textDecoder } from './utils';

export interface ArriClientErrorOptions {
    message?: string;
    type?: string;
    data?: unknown;
    /** HTTP: the status of the response the error came from */
    httpStatus?: number;
    /** HTTP: the raw body of a response that wasn't an Arri error body */
    responseBody?: string;
    cause?: unknown;
}

/**
 * Marks every ArriClientError, from any copy of `@arrirpc/client` (e.g. when two versions are
 * installed), so `instanceof ArriClientError` holds across copies where a prototype check alone
 * wouldn't.
 */
const ARRI_CLIENT_ERROR_BRAND = Symbol.for('@arrirpc/client.ArriClientError');

/**
 * Any error a call can fail with: one the server sent, or one of the client error codes
 * (`CANCELLED`, `CONNECTION_ERROR`, `INVALID_RESPONSE`, `STREAM_CLOSED`).
 */
export class ArriClientError extends Error {
    /**
     * True for an ArriClientError from any copy of `@arrirpc/client`. Subclasses check their own
     * prototype as usual.
     */
    static override [Symbol.hasInstance](value: unknown): boolean {
        if (this !== ArriClientError) {
            return Function.prototype[Symbol.hasInstance].call(this, value);
        }
        return (
            typeof value === 'object' &&
            value !== null &&
            (value as Record<symbol, unknown>)[ARRI_CLIENT_ERROR_BRAND] === true
        );
    }

    /** Usually an {@link ErrorCode}. Servers may send codes this client doesn't know. */
    readonly code: ErrorCode | (string & {});
    readonly type: string | undefined;
    readonly data: unknown;
    readonly httpStatus: number | undefined;
    readonly responseBody: string | undefined;
    /** The underlying error, e.g. from `fetch` */
    readonly cause: unknown;

    constructor(
        code: ErrorCode | (string & {}),
        options: ArriClientErrorOptions = {},
    ) {
        super(options.message ?? code);
        this.cause = options.cause;
        this.name = 'ArriClientError';
        this.code = code;
        this.type = options.type;
        this.data = options.data;
        this.httpStatus = options.httpStatus;
        this.responseBody = options.responseBody;
    }
}

Object.defineProperty(ArriClientError.prototype, ARRI_CLIENT_ERROR_BRAND, {
    value: true,
});

/**
 * Reads an Arri error body. Returns `undefined` if `body` isn't one.
 */
export function errorFromBody(
    body: Uint8Array | string | undefined,
    httpStatus?: number,
): ArriClientError | undefined {
    if (!body || body.length === 0) return undefined;
    try {
        const parsed: unknown = JSON.parse(
            typeof body === 'string' ? body : textDecoder.decode(body),
        );
        if (
            typeof parsed !== 'object' ||
            parsed === null ||
            !('code' in parsed) ||
            typeof parsed.code !== 'string'
        ) {
            return undefined;
        }
        const payload = parsed as {
            code: string;
            message?: unknown;
            type?: unknown;
            data?: unknown;
        };
        return new ArriClientError(payload.code, {
            message:
                typeof payload.message === 'string'
                    ? payload.message
                    : undefined,
            type: typeof payload.type === 'string' ? payload.type : undefined,
            data: payload.data,
            httpStatus,
        });
    } catch {
        return undefined;
    }
}

/**
 * See "HTTP Status Codes to Error Codes" in the HTTP binding spec. Used when an error response didn't
 * come from an Arri server (e.g. a proxy's 502 page).
 */
export function errorCodeFromHttpStatus(status: number): ErrorCode {
    switch (status) {
        case 400:
            return 'BAD_REQUEST';
        case 401:
            return 'UNAUTHENTICATED';
        case 403:
            return 'PERMISSION_DENIED';
        case 404:
            return 'NOT_FOUND';
        case 406:
            return 'NOT_ACCEPTABLE';
        case 408:
            return 'TIMEOUT';
        case 409:
            return 'CONFLICT';
        case 412:
            return 'FAILED_PRECONDITION';
        case 413:
            return 'MESSAGE_TOO_LARGE';
        case 415:
            return 'UNSUPPORTED_CONTENT_TYPE';
        case 429:
            return 'RATE_LIMITED';
        case 501:
            return 'UNIMPLEMENTED';
        case 502:
        case 503:
            return 'UNAVAILABLE';
        case 504:
            return 'TIMEOUT';
        default:
            return 'UNKNOWN';
    }
}

/**
 * What `send()` and `end()` reject with once a call is over: the error the call failed with, or
 * `STREAM_CLOSED` if the server finished it.
 */
export function callOverError(
    responses: Pick<AsyncQueue<unknown>, 'failure'>,
): ArriClientError {
    const failure = responses.failure;
    if (failure !== undefined) return toClientError(failure);
    return new ArriClientError('STREAM_CLOSED', {
        message: 'the server already finished the call',
    });
}

/**
 * What `send()` rejects with after `end()`
 */
export function sendAfterEndError(): ArriClientError {
    return new ArriClientError('STREAM_CLOSED', {
        message: 'send() was called after end()',
    });
}

export function toClientError(
    err: unknown,
    fallbackCode: ErrorCode = 'CONNECTION_ERROR',
): ArriClientError {
    if (err instanceof ArriClientError) return err;
    return new ArriClientError(fallbackCode, {
        message: err instanceof Error ? err.message : `${err}`,
        cause: err,
    });
}

export function cancelledError(reason?: string): ArriClientError {
    return new ArriClientError('CANCELLED', {
        message: reason ?? 'call was cancelled',
    });
}
