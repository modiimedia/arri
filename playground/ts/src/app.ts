import { ArriApp, HttpAdapter, WebSocketAdapter } from '@arrirpc/server';

const app = new ArriApp();

// any origin may call the playground, so it can be tried from a page served anywhere
app.transport(new HttpAdapter({ cors: { allowedOrigins: '*' } }));
app.transport(new WebSocketAdapter({ allowedOrigins: '*' }));

export default app;
