import {
    ArriErrorPayload,
    ArriHeaders,
    DEFAULT_CONTENT_TYPE,
    ErrorCode,
    ErrorMessage,
} from '@arrirpc/core';

import { textEncoder } from './utils';

interface ArriErrorOptions {
    message?: string;
    type?: string;
    /** Sent to the client */
    data?: any;
    /** What caused this error. Never sent to the client, unless `exposeUnexpectedErrors` is on. */
    cause?: unknown;
}

/**
 * Marks every ArriError, from any copy of `@arrirpc/server` (e.g. when two versions are installed),
 * so `instanceof ArriError` holds across copies where a prototype check alone wouldn't.
 */
const ARRI_ERROR_BRAND = Symbol.for('@arrirpc/server.ArriError');

export class ArriError extends Error {
    /**
     * True for an ArriError from any copy of `@arrirpc/server`. Subclasses check their own
     * prototype as usual.
     */
    static override [Symbol.hasInstance](value: unknown): boolean {
        if (this !== ArriError) {
            return Function.prototype[Symbol.hasInstance].call(this, value);
        }
        return (
            typeof value === 'object' &&
            value !== null &&
            (value as Record<symbol, unknown>)[ARRI_ERROR_BRAND] === true
        );
    }

    code: ErrorCode;
    type?: string;
    data?: any;
    /** What caused this error, e.g. the original error a thrown non-`ArriError` was wrapped from */
    cause?: unknown;
    includeTrace: boolean = false;
    constructor(code: ErrorCode, options: ArriErrorOptions = {}) {
        super(options.message ?? `${code}`);
        this.code = code;
        this.type = options.type;
        this.data = options.data;
        this.cause = options.cause;
    }

    /**
     * Errors are always sent as JSON. The spec allows falling back to JSON when the requested
     * content type can't be produced, and every implementation supports it.
     */
    toMessage(reqId: string | undefined): ErrorMessage {
        return {
            type: 'ERROR',
            reqId,
            contentType: DEFAULT_CONTENT_TYPE,
            headers: new ArriHeaders(),
            body: textEncoder.encode(JSON.stringify(this)),
        };
    }

    toJSON(): ArriErrorPayload {
        return {
            code: this.code,
            message: this.message,
            type: this.type,
            data: this.data,
            trace: this.includeTrace ? this.stack?.split('\n') : undefined,
        };
    }

    /**
     * `err` if it's an `ArriError`. Anything else becomes an `INTERNAL` error with a generic message
     * and `err` as its {@link cause}, so its details aren't sent to clients.
     */
    static fromUnknown(err: unknown): ArriError {
        if (err instanceof ArriError) return err;
        return new ArriError('INTERNAL', {
            message: 'internal server error',
            cause: err,
        });
    }
}

Object.defineProperty(ArriError.prototype, ARRI_ERROR_BRAND, { value: true });

/**
 * For `exposeUnexpectedErrors`: if `err` has a cause, a copy that sends the cause's message and
 * stack trace to the client
 */
export function exposeCause(err: ArriError): ArriError {
    const cause = err.cause;
    if (cause === undefined) return err;
    const exposed = new ArriError(err.code, {
        message: cause instanceof Error ? cause.message : `${cause}`,
        type: err.type,
        data: err.data,
        cause,
    });
    exposed.includeTrace = true;
    if (cause instanceof Error) exposed.stack = cause.stack;
    return exposed;
}

export function defineError(
    code: ErrorCode,
    options?: ArriErrorOptions,
): ArriError {
    return new ArriError(code, options);
}
