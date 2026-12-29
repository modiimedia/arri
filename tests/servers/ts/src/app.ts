import { a } from '@arrirpc/schema';
import {
    ArriApp,
    defineError,
    HttpAdapter,
    WebSocketAdapter,
} from '@arrirpc/server';

import { manualTestService } from './routes/other';

const app = new ArriApp({
    validatorMode: 'compiled',
    info: {
        version: '10',
    },
});

// short heartbeats so the integration tests can check that idle streams stay open
const HEARTBEAT_INTERVAL_MS = 500;

// the only browser origin allowed to call the server. Used by the CORS and WebSocket origin tests
const ALLOWED_ORIGIN = 'https://allowed.arri.test';

const http = new HttpAdapter({
    prefix: '/rpcs',
    heartbeatIntervalMs: HEARTBEAT_INTERVAL_MS,
    // short, so the integration tests can check that clients replace an expired logical connection
    connectionIdleTimeoutMs: 1000,
    // checks that clients send their headers on every request of a split call
    getConnectionIdentity: (request) =>
        request.headers.get('x-test-header') ?? undefined,
    allowedOrigins: [ALLOWED_ORIGIN],
    cors: { exposedHeaders: ['x-request-id'] },
});

// both transports live under /rpcs. Clients learn the paths from the app definition, so their base
// URL is just the server's origin
app.transport(http);
app.transport(
    new WebSocketAdapter({
        path: '/rpcs/arri/ws',
        heartbeatIntervalMs: HEARTBEAT_INTERVAL_MS,
        allowedOrigins: [ALLOWED_ORIGIN],
        onConnectionOpen({ request }) {
            // lets clients test how they report rejected connections
            const code = new URL(request.url).searchParams.get(
                'reject-connection',
            );
            if (code === 'UNAUTHENTICATED' || code === 'PERMISSION_DENIED') {
                throw defineError(code, {
                    message: `connection rejected with ${code}`,
                });
            }
        },
    }),
);

app.use((call, next) => {
    if (!call.headers.get('x-test-header')) {
        throw defineError('UNAUTHENTICATED', {
            message: "Missing test auth header 'x-test-header'",
        });
    }
    return next();
});

app.registerDefinitions({
    ManuallyAddedModel: a.object('ManuallyAddedModel', {
        hello: a.string(),
    }),
});

app.service(manualTestService);

export default app;
