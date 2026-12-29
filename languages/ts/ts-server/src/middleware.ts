import { RpcCall } from './context';
import { ArriError } from './errors';
import { MaybePromise } from './utils';

/**
 * The outcome of a call, as `next()` reports it to middleware. `error` is always an `ArriError`:
 * anything else that was thrown becomes an `INTERNAL` error with a generic message, holding the
 * original as its `cause`.
 */
export type CallResult = { ok: true } | { ok: false; error: ArriError };

/**
 * Runs once per call, before the call's input is decoded. Middleware wraps everything after it like
 * an onion: `next()` runs the remaining middleware, decodes the input, runs the handler, and (for
 * output streams) sends every stream item. It resolves with the outcome once that work is done.
 *
 * `next()` never rejects, so code after it always runs, whether the call succeeded or failed:
 *
 * ```ts
 * app.use(async (call, next) => {
 *     const start = Date.now();
 *     const result = await next();
 *     const outcome = result.ok ? 'ok' : result.error.code;
 *     console.log(`${call.rpcName} ${outcome} in ${Date.now() - start}ms`);
 * });
 * ```
 *
 * - Throw (e.g. an `ArriError`) to reject the call. Thrown before `next()`, the handler never runs and
 *   the input is never decoded.
 * - Throw after `next()` to fail a call that succeeded, or to replace the error of one that failed.
 *   The call's final message is sent only after every middleware has returned.
 * - A failed call can't be turned into a success: if `next()` reports an error and nothing is thrown,
 *   that error is sent.
 * - Pass data to handlers by assigning it to the call, and declare the field once with module
 *   augmentation:
 *
 * ```ts
 * declare module '@arrirpc/server' {
 *     interface RpcCall {
 *         user?: User;
 *     }
 * }
 *
 * app.use(async (call, next) => {
 *     call.user = await authenticate(call.headers.get('authorization'));
 *     await next();
 * });
 * ```
 *
 * - To map errors from a library to codes, throw after `next()`. Anything a handler throws that
 *   isn't an `ArriError` is the `cause` of an `INTERNAL` error:
 *
 * ```ts
 * app.use(async (call, next) => {
 *     const result = await next();
 *     if (!result.ok && result.error.cause instanceof RecordNotFoundError) {
 *         throw defineError('NOT_FOUND', { cause: result.error.cause });
 *     }
 * });
 * ```
 *
 * The return value is ignored, so `return next()` works too.
 */
export type Middleware = (
    call: RpcCall,
    next: () => Promise<CallResult>,
) => MaybePromise<CallResult | void>;

export function defineMiddleware(middleware: Middleware): Middleware {
    return middleware;
}

/**
 * The middleware that applies to one procedure, outermost first: the app's, then each enclosing
 * service's. The arrays are shared with their owners, so middleware added later still applies.
 */
export type MiddlewareChain = readonly (readonly Middleware[])[];

/**
 * Runs `inner` inside every middleware in `chain`, and resolves with what the call should send.
 * Never rejects.
 *
 * An error a middleware throws wins over the result of `next()`. A middleware that doesn't throw
 * passes on the result of `next()`, so swallowing a failure doesn't turn it into a success.
 */
export async function runMiddlewareChain(
    chain: MiddlewareChain,
    call: RpcCall,
    inner: () => Promise<void>,
): Promise<CallResult> {
    const middlewares = chain.flat();

    const dispatch = async (index: number): Promise<CallResult> => {
        if (index === middlewares.length) {
            try {
                await inner();
                return { ok: true };
            } catch (error) {
                return { ok: false, error: ArriError.fromUnknown(error) };
            }
        }
        const middleware = middlewares[index]!;
        let downstream: Promise<CallResult> | undefined;
        // calling next() again returns the same result rather than running the call twice
        const next = () => (downstream ??= dispatch(index + 1));
        try {
            await middleware(call, next);
        } catch (error) {
            // if the work inside is still running (next() wasn't awaited), the call is terminated now
            // and the handler aborted
            return { ok: false, error: ArriError.fromUnknown(error) };
        }
        if (!downstream) {
            return {
                ok: false,
                error: new ArriError('INTERNAL', {
                    message:
                        'a middleware returned without calling next() or throwing an error',
                }),
            };
        }
        // a middleware that forgot to await next() still has to wait for it
        return downstream;
    };

    return dispatch(0);
}
