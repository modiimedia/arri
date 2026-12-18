import { serve as serveWithWebSockets } from 'crossws/server';
import { serve as serveHttp, type Server, type ServerOptions } from 'srvx';

import type { ArriApp } from './core';
import {
    createServeHandlers,
    type CreateServeHandlersOptions,
} from './serve_handlers';

export type ServeOptions = Omit<ServerOptions, 'fetch'> &
    CreateServeHandlersOptions;

/**
 * Serve an app's HTTP and WebSocket transports on Node, Bun, or Deno, using
 * [srvx](https://srvx.h3.dev) and [crossws](https://crossws.h3.dev). WebSocket upgrades go to the app's
 * {@link WebSocketAdapter}, everything else to its {@link HttpAdapter}. If the app has no transports,
 * both are added.
 *
 * ```ts
 * import { serve } from '@arrirpc/server/serve';
 *
 * const server = serve(app, { port: 3000 });
 * await server.ready();
 * await app.start();
 * ```
 *
 * Starting and stopping the app is up to you, since an app may outlive any one server.
 */
export function serve(app: ArriApp, options: ServeOptions = {}): Server {
    const { addDefaultTransports, ...serverOptions } = options;
    const handlers = createServeHandlers(app, { addDefaultTransports });
    const hooks = handlers.websocketHooks;
    if (!hooks) {
        return serveHttp({ ...serverOptions, fetch: handlers.fetch });
    }
    return serveWithWebSockets({
        ...serverOptions,
        fetch: handlers.fetch,
        websocket: { resolve: () => hooks },
    });
}
