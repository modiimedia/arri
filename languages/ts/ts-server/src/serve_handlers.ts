import type { Hooks } from 'crossws';

import type { ArriApp } from './core';
import { HttpAdapter } from './transport_http';
import { WebSocketAdapter } from './transport_ws';

export interface ServeHandlers {
    /**
     * Answers requests with the app's first {@link HttpAdapter}, or `404` if it has none
     */
    fetch(request: Request): Promise<Response>;
    /**
     * The crossws hooks of the app's first {@link WebSocketAdapter}. `undefined` if it has none.
     */
    websocketHooks: Partial<Hooks> | undefined;
}

export interface CreateServeHandlersOptions {
    /**
     * If the app has no transports, add an {@link HttpAdapter} and a {@link WebSocketAdapter} with
     * their default options. Defaults to true.
     */
    addDefaultTransports?: boolean;
}

/**
 * What a fetch-style server (srvx, Bun, Deno, a Cloudflare Worker, ...) needs to serve an app's HTTP
 * and WebSocket transports. Runtime-specific code isn't involved: pass `fetch` to the server and
 * `websocketHooks` to the crossws adapter for your runtime. `@arrirpc/server/serve` does both.
 */
export function createServeHandlers(
    app: ArriApp,
    options: CreateServeHandlersOptions = {},
): ServeHandlers {
    if (
        (options.addDefaultTransports ?? true) &&
        app.getTransports().length === 0
    ) {
        app.transport(new HttpAdapter());
        app.transport(new WebSocketAdapter());
    }
    const transports = app.getTransports();
    const http = transports.find(
        (t): t is HttpAdapter => t instanceof HttpAdapter,
    );
    const ws = transports.find(
        (t): t is WebSocketAdapter => t instanceof WebSocketAdapter,
    );
    return {
        fetch: http
            ? (request) => http.fetch(request)
            : () => Promise.resolve(new Response(null, { status: 404 })),
        websocketHooks: ws?.hooks,
    };
}
