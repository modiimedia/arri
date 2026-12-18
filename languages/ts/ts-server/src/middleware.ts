import { RpcCall } from './context';
import { ArriError } from './errors';
import { MaybePromise } from './utils';

/**
 * Runs once per call, before the call's input is decoded. Middleware wraps everything after it like
 * an onion: `next()` runs the remaining middleware, decodes the input, runs the handler, and (for
 * output streams) sends every stream item. It resolves when that work is done and rejects with the
 * error if it failed.
 *
 * - Throw (e.g. an `ArriError`) to reject the call. Thrown before `next()`, the handler never runs and
 *   the input is never decoded.
 * - Catch the error from `next()` to inspect it, or rethrow a different one to replace it. The call's
 *   final message is sent only after every middleware has returned.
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
 */
export type Middleware = (
    call: RpcCall,
    next: () => Promise<void>,
) => MaybePromise<void>;

export function defineMiddleware(middleware: Middleware): Middleware {
    return middleware;
}

/**
 * The middleware that applies to one procedure, outermost first: the app's, then each enclosing
 * service's. The arrays are shared with their owners, so middleware added later still applies.
 */
export type MiddlewareChain = readonly (readonly Middleware[])[];

export type ChainResult = { ok: true } | { ok: false; error: unknown };

/**
 * Runs `inner` inside every middleware in `chain`.
 *
 * The result reflects what the call should send. An error a middleware throws (or rethrows) wins.
 * A middleware can't turn a failure into a success by swallowing the error from `next()`: if nothing
 * is thrown but the work inside failed, that failure is the result.
 */
export async function runMiddlewareChain(
    chain: MiddlewareChain,
    call: RpcCall,
    inner: () => Promise<void>,
): Promise<ChainResult> {
    const middlewares = chain.flat();
    let innerCompleted = false;
    let lastError: { error: unknown } | undefined;

    const dispatch = async (index: number): Promise<void> => {
        if (index === middlewares.length) {
            try {
                await inner();
                innerCompleted = true;
            } catch (error) {
                lastError = { error };
                throw error;
            }
            return;
        }
        const middleware = middlewares[index]!;
        let downstream: Promise<void> | undefined;
        const next = () => {
            if (downstream) {
                return Promise.reject(
                    new Error('next() was called more than once'),
                );
            }
            downstream = dispatch(index + 1);
            return downstream;
        };
        try {
            await middleware(call, next);
            // a middleware that forgot to await next() still has to wait for it
            if (downstream) await downstream.catch(() => {});
        } catch (error) {
            lastError = { error };
            throw error;
        }
        if (!downstream) {
            const error = new ArriError('INTERNAL', {
                message:
                    'a middleware returned without calling next() or throwing an error',
            });
            lastError = { error };
            throw error;
        }
    };

    try {
        await dispatch(0);
    } catch (error) {
        return { ok: false, error };
    }
    if (innerCompleted) return { ok: true };
    return { ok: false, error: lastError?.error };
}
