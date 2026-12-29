import { ErrorCode } from '@arrirpc/core';

import { CallConnection, RpcCall } from './context';
import { ArriError } from './errors';

/**
 * Where an error reported to `onError` happened:
 *
 * - `call`: a call failed with an error that means the server is at fault (see
 *   {@link isServerFault}). The client was sent the error.
 * - `call_after_end`: the same, but the call had already ended (e.g. it was cancelled, or a
 *   middleware failed it without waiting for the handler), so the client wasn't sent anything.
 * - `connection_open`: a transport's `onConnectionOpen` threw something other than an `ArriError`.
 * - `connection_identity`: the HTTP adapter's `getConnectionIdentity` threw something other than an
 *   `ArriError`.
 * - `close_listener`: a connection close listener threw.
 * - `internal`: a bug in Arri itself.
 */
export type ErrorSource =
    | 'call'
    | 'call_after_end'
    | 'connection_open'
    | 'connection_identity'
    | 'close_listener'
    | 'internal';

export interface ErrorContext {
    source: ErrorSource;
    /** The call, for the `call` and `call_after_end` sources */
    call?: RpcCall;
    /**
     * The error the call failed with, for the `call` and `call_after_end` sources. This is what its
     * client was sent (before `exposeUnexpectedErrors`), or would have been.
     */
    callError?: ArriError;
    /** The connection, when the error belongs to one */
    connection?: CallConnection;
    /** The name of the transport, when the error came from one */
    transport?: string;
}

/**
 * Receives errors that mean the server has a bug: thrown errors that aren't `ArriError`s, and
 * `INTERNAL` or `OUTPUT_ENCODING_ERROR` errors. Expected failures (`NOT_FOUND`, `INVALID_INPUT`,
 * ...) aren't reported: they're the outcomes of calls, which middleware can log.
 *
 * `error` is what was thrown, e.g. the `TypeError` from a handler rather than the `INTERNAL` error
 * its client was sent.
 */
export type ErrorReporter = (error: unknown, context: ErrorContext) => void;

/**
 * The codes that mean the server, not the caller, is at fault. Calls that fail with them are
 * reported to `onError`.
 */
export const SERVER_FAULT_ERROR_CODES: ReadonlySet<ErrorCode> = new Set([
    'INTERNAL',
    'OUTPUT_ENCODING_ERROR',
]);

export function isServerFault(error: ArriError): boolean {
    return SERVER_FAULT_ERROR_CODES.has(error.code);
}

export const defaultErrorReporter: ErrorReporter = (error, context) => {
    const where = context.call
        ? `${context.source} "${context.call.rpcName}"`
        : context.source;
    // eslint-disable-next-line no-console
    console.error(`[arri] unexpected error (${where})`, error);
};

/**
 * Calls `reporter` without letting it throw into whoever reported the error
 */
export function safelyReport(
    reporter: ErrorReporter,
    error: unknown,
    context: ErrorContext,
) {
    try {
        reporter(error, context);
    } catch (reporterError) {
        // eslint-disable-next-line no-console
        console.error('[arri] onError threw an error', reporterError, error);
    }
}
