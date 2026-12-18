import { ArriApp, HttpAdapter, WebSocketAdapter } from '@arrirpc/server';

const app = new ArriApp();

app.transport(new HttpAdapter());
app.transport(new WebSocketAdapter());

export default app;
