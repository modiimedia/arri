import { serve } from '@arrirpc/server/serve';
import app from 'virtual:arri/app';

async function start() {
    const server = serve(app, {
        port: process.env.PORT ?? 2020,
        gracefulShutdown: false,
    });
    await server.ready();
    await app.start();
    const shutdown = async () => {
        await app.stop();
        await server.close();
        process.exit(0);
    };
    process.on('SIGTERM', shutdown);
    process.on('SIGINT', shutdown);
}

void start();
