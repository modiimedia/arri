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

const http = new HttpAdapter({ prefix: '/rpcs' });

// both transports live under /rpcs. Clients learn the paths from the app definition, so their base
// URL is just the server's origin
app.transport(http);
app.transport(new WebSocketAdapter({ path: '/rpcs/arri/ws' }));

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
