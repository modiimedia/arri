# Arri RPC - TypeScript Server

The TypeScript implementation of [Arri RPC](/README.md). Procedures are defined with [@arrirpc/schema](/languages/ts/ts-schema/README.md), which validates their inputs and outputs and describes their types to client generators.

The server works on web standard `Request` and `Response` objects, so it runs on Node, Bun, Deno, and edge runtimes such as Cloudflare Workers. Calls can be carried over HTTP and WebSockets, and the same procedure works over either.

## Table of Contents

- [Quickstart](#quickstart)
- [Manual Setup](#manual-setup)
- [Procedures](#procedures)
    - [File-Based Routing](#file-based-routing)
    - [Registering Procedures Manually](#registering-procedures-manually)
    - [Kinds of Procedures](#kinds-of-procedures)
    - [The Call Object](#the-call-object)
    - [Resumable Output Streams](#resumable-output-streams)
    - [Procedure Options](#procedure-options)
- [Errors](#errors)
    - [Unexpected Errors](#unexpected-errors)
    - [Reporting Unexpected Errors](#reporting-unexpected-errors)
- [Middleware](#middleware)
    - [Passing Data to Handlers](#passing-data-to-handlers)
    - [Mapping Errors](#mapping-errors)
    - [Limiting Concurrent Calls](#limiting-concurrent-calls)
- [Transports](#transports)
    - [HTTP](#http)
    - [WebSockets](#websockets)
    - [Slow Clients](#slow-clients)
    - [Browser Origins](#browser-origins)
    - [Authentication](#authentication)
    - [Split Calls and Connection Identity](#split-calls-and-connection-identity)
- [Serving the App](#serving-the-app)
    - [With the Arri CLI](#with-the-arri-cli)
    - [Without the Arri CLI](#without-the-arri-cli)
    - [Non-RPC Routes](#non-rpc-routes)
    - [Starting and Stopping](#starting-and-stopping)
- [Workers and Lifecycle Hooks](#workers-and-lifecycle-hooks)
    - [Lifecycle Hooks](#lifecycle-hooks)
    - [Workers](#workers)
- [App Options](#app-options)
- [The App Definition](#the-app-definition)
- [Testing](#testing)
- [Arri CLI](#arri-cli)
- [Development](#development)

## Quickstart

```bash
# npm
npx arri init [project-name]
cd [project-name]
npm install
npm run dev

# pnpm
pnpm dlx arri init [project-name]
cd [project-name]
pnpm install
pnpm run dev
```

## Manual Setup

Install the dependencies:

```bash
# npm
npm install -D arri
npm install @arrirpc/server @arrirpc/schema

# pnpm
pnpm install -D arri
pnpm install @arrirpc/server @arrirpc/schema
```

A basic Arri project looks like this:

```fs
|-- project-dir
    |-- .arri // temp files go here
    |-- .output // the production build goes here
    |-- src
        |-- procedures // .rpc.ts files go here
        |-- app.ts
    |-- arri.config.ts
    |-- package.json
    |-- tsconfig.json
```

Add `.arri` and `.output` to your `.gitignore`:

```txt
.arri
.output
node_modules
```

Create an `arri.config.ts` in the project directory:

```ts
// arri.config.ts
import { defineConfig, generators, servers } from 'arri';

export default defineConfig({
    server: servers.tsServer(),
    generators: [
        generators.typescriptClient({
            clientName: 'MyClient',
            outputFile: './client/myClient.g.ts',
        }),
    ],
});
```

Create the app entry in your `src` directory. It must be named after the server's `entry` option (`app.ts` by default):

```ts
// src/app.ts
import { ArriApp } from '@arrirpc/server';

const app = new ArriApp();

export default app;
```

Then add the scripts to your `package.json`:

```json
{
    "name": "my-arri-app",
    "type": "module",
    "scripts": {
        "dev": "arri dev",
        "build": "arri build"
    }
}
```

`arri dev` starts a dev server on port 3000 that reloads on save and reruns the client generators whenever the app definition changes. `arri build` bundles the server into `.output`.

## Procedures

### File-Based Routing

Every `.rpc.ts` file in `src/procedures` is a procedure. Its default export is the procedure, and its path is its name:

```ts
// src/procedures/sayHello.rpc.ts
import { a } from '@arrirpc/schema';
import { defineRpc } from '@arrirpc/server';

export default defineRpc({
    input: a.object('SayHelloParams', {
        name: a.string(),
    }),
    output: a.object('SayHelloResponse', {
        message: a.string(),
    }),
    handler(input) {
        return { message: `Hello ${input.name}` };
    },
});
```

Folders become services, which group procedures in the generated clients:

```fs
|-- src
    |-- procedures
        |-- getStatus.rpc.ts        // getStatus
        |-- users
            |-- getUser.rpc.ts      // users.getUser
            |-- updateUser.rpc.ts   // users.updateUser
```

The folder and the file pattern can be changed with the `procedureDir` and `procedureGlobPatterns` options of `servers.tsServer()`. Set `procedureDir: false` to turn file-based routing off.

### Registering Procedures Manually

Procedures can also be registered in code. Services group procedures under a shared name, with their own [middleware](#middleware):

```ts
import { ArriApp, ArriService, defineService } from '@arrirpc/server';

const app = new ArriApp();

app.rpc('sayHello', sayHello);

const users = new ArriService('users');
users.rpc('getUser', getUser); // registered as "users.getUser"
users.rpc('updateUser', updateUser);
app.service(users);

// or
app.service(defineService('users', { getUser, updateUser }));
```

Services can be nested with `service.service(child)`. Procedures, middleware and child services added after a service is attached to the app still take effect.

### Kinds of Procedures

There are four kinds of procedures. The generated clients expose each one differently.

| Kind                 | Define with             | Input              | Output             |
| -------------------- | ----------------------- | ------------------ | ------------------ |
| Unary                | `defineRpc`             | one value          | one value          |
| Output stream        | `defineOutStreamRpc`    | one value          | a stream of values |
| Input stream         | `defineInStreamRpc`     | a stream of values | one value          |
| Bidirectional stream | `defineDuplexStreamRpc` | a stream of values | a stream of values |

`input` and `output` describe one value, or each item of a stream. Set either to `undefined` if the procedure takes no input or returns nothing.

**Output streams** return an iterable, usually from an async generator. Every value yielded is sent to the client. The stream ends when the generator returns, and Arri stops the generator when the call ends early (e.g. the client cancelled), so endless loops are fine:

```ts
export default defineOutStreamRpc({
    input: a.object('WatchPriceParams', { symbol: a.string() }),
    output: a.object('Price', { symbol: a.string(), price: a.float64() }),
    async *handler(input) {
        while (true) {
            yield { symbol: input.symbol, price: await getPrice(input.symbol) };
            await sleep(1000);
        }
    },
});
```

**Input streams** receive their input as an async iterable, which ends when the client ends its stream:

```ts
export default defineInStreamRpc({
    input: a.object('Upload', { text: a.string() }),
    output: a.object('UploadResult', { count: a.uint32() }),
    async handler(input) {
        let count = 0;
        for await (const upload of input) {
            await save(upload);
            count++;
        }
        return { count };
    },
});
```

**Bidirectional streams** receive an async iterable and return one:

```ts
export default defineDuplexStreamRpc({
    input: a.object('ChatMessage', { text: a.string() }),
    output: a.object('ChatReply', { text: a.string() }),
    async *handler(input) {
        for await (const message of input) {
            yield { text: await reply(message.text) };
        }
    },
});
```

A handler that reads its input slowly can't be made to buffer unbounded input: a call whose client gets more than 1000 items ahead fails with `RATE_LIMITED` (see the `maxQueuedInputItems` [app option](#app-options)).

### The Call Object

Every handler gets the call as its second argument:

```ts
defineRpc({
    input: undefined,
    output: undefined,
    async handler(_, call) {
        call.rpcName; // "users.getUser"
        call.headers.get('authorization');
        call.connection.transport; // "http" or "ws"
        await fetch(url, { signal: call.signal });
    },
});
```

| Field                 | Description                                                                                                                                   |
| --------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| `rpcName`             | The procedure's name                                                                                                                          |
| `reqId`               | The call's id, unique on its connection                                                                                                       |
| `headers`             | The call's headers                                                                                                                            |
| `signal`              | Aborted when the call ends before the handler is done: the client cancelled, the connection closed, the input was invalid, or the app stopped |
| `connection`          | The connection the call came in on: its `id`, `transport`, `data` (see [Authentication](#authentication)), and `onClose(listener)`            |
| `clientVersion`       | The `info.version` the client was generated from, if it sent one                                                                              |
| `contentType`         | The content type of the input                                                                                                                 |
| `responseContentType` | The content type the output is sent as                                                                                                        |
| `lastMsgId`           | Output streams: the id of the last item the client received, when it reconnects. See [Resumable Output Streams](#resumable-output-streams)    |
| `meta`                | The procedure's `meta` option                                                                                                                 |

Pass `call.signal` to anything that supports cancellation, so work stops when nobody is waiting for it.

### Resumable Output Streams

Clients reconnect output streams that drop. To let them pick up where they left off, give each item an id with `defineStreamItem`. When the client reconnects it sends the id of the last item it received as `call.lastMsgId`:

```ts
import { defineOutStreamRpc, defineStreamItem } from '@arrirpc/server';

export default defineOutStreamRpc({
    input: undefined,
    output: Event,
    async *handler(_, call) {
        // undefined on a fresh call
        let index =
            call.lastMsgId === undefined ? 0 : Number(call.lastMsgId) + 1;
        for (; index < events.length; index++) {
            yield defineStreamItem(events[index], { msgId: String(index) });
        }
    },
});
```

By default a stream is only opened when its first item is sent, so an error thrown before then is sent as a normal error (with a proper HTTP status over HTTP). If a stream may be quiet for a while before its first item, call `await call.sendStreamStart()` so the client knows it's open.

### Procedure Options

| Option                                              | Description                                                                                                        |
| --------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `description`                                       | Included in the app definition, and as a doc comment in generated clients                                          |
| `isDeprecated`, `deprecatedNote`, `deprecatedSince` | Marks the procedure as deprecated in generated clients                                                             |
| `meta`                                              | Anything you want middleware to know about the procedure, e.g. `{ requiresAdmin: true }`. Available as `call.meta` |

## Errors

Throw an `ArriError` to fail a call. `defineError` creates one:

```ts
import { defineError } from '@arrirpc/server';

throw defineError('NOT_FOUND', {
    message: 'User not found',
    type: 'USER_NOT_FOUND',
    data: { userId: input.id },
});
```

- `code` is one of the [error codes](/specifications/arri_rpc.md#error-codes), such as `NOT_FOUND`, `UNAUTHENTICATED` or `CONFLICT`. Over HTTP it also sets the response status.
- `type` and `data` are optional, and up to you. Clients receive them, so they can tell specific errors apart.

Inputs that fail validation are rejected with `INVALID_INPUT` before the handler runs, with the failures in `data`. Outputs that fail validation are sent as `OUTPUT_ENCODING_ERROR`.

### Unexpected Errors

Anything thrown that isn't an `ArriError` is sent to the client as `{ "code": "INTERNAL", "message": "internal server error" }`. Its message isn't sent, since it could contain anything, such as database names or credentials. The original error is kept as the `ArriError`'s `cause`, for [middleware](#mapping-errors) and [onError](#reporting-unexpected-errors).

To see the original message and stack trace in clients during development, turn on `exposeUnexpectedErrors`:

```ts
const app = new ArriApp({
    exposeUnexpectedErrors: process.env.NODE_ENV === 'development',
});
```

### Reporting Unexpected Errors

`onError` receives every error that means the server has a bug, wherever it happens:

```ts
const app = new ArriApp({
    onError(error, context) {
        Sentry.captureException(error, { tags: { source: context.source } });
    },
});
```

- Calls that fail with `INTERNAL` or `OUTPUT_ENCODING_ERROR`, which includes anything thrown that isn't an `ArriError`. This includes errors thrown after the call ended (e.g. cleanup code that fails after the client cancelled).
- Transport hooks such as `onConnectionOpen` that throw something other than an `ArriError`.
- Connection close listeners that throw.

`error` is what was thrown, e.g. the `TypeError` from a handler, not the `INTERNAL` error the client was sent. `context.source` says where it came from (`call`, `call_after_end`, `connection_open`, `connection_identity`, `close_listener`, `worker`, `stop_hook` or `internal`), and for calls `context.call` and `context.callError` have the call and the error its client was sent. For workers, `context.worker` has the worker.

Expected failures such as `NOT_FOUND` or `INVALID_INPUT` aren't reported. They're the outcomes of calls, which [middleware](#middleware) can log. `onError` defaults to `console.error`.

## Middleware

Middleware runs around every call, before its input is decoded. `next()` runs the rest of the call (the remaining middleware, decoding the input, the handler, and sending every stream item) and resolves with its result. It never rejects, so code after it always runs:

```ts
app.use(async (call, next) => {
    const start = Date.now();
    const result = await next();
    const outcome = result.ok ? 'ok' : result.error.code;
    logger.info(`${call.rpcName} ${outcome} in ${Date.now() - start}ms`);
});
```

- Throw (e.g. an `ArriError`) to reject the call. Thrown before `next()`, the handler never runs and the input is never decoded.
- Throw after `next()` to fail a call that succeeded, or to replace the error of one that failed. The call's result is only sent after every middleware has returned.
- A failed call can't be turned into a success. The return value of a middleware is ignored.

Middleware added with `app.use()` runs for every procedure, including the built-in `arri.describe`. Middleware added to a [service](#registering-procedures-manually) with `service.use()` runs for that service's procedures, after the app's.

### Passing Data to Handlers

Assign data to the call, and declare the field once with module augmentation:

```ts
declare module '@arrirpc/server' {
    interface RpcCall {
        user?: User;
    }
}

const users = new ArriService('users');
users.use(async (call, next) => {
    call.user = await authenticate(call.headers.get('authorization'));
    if (!call.user) throw defineError('UNAUTHENTICATED');
    await next();
});

users.rpc(
    'getMe',
    defineRpc({
        input: undefined,
        output: User,
        handler: (_, call) => call.user!,
    }),
);
```

You're responsible for the declared types matching what your middleware sets.

### Mapping Errors

Middleware can turn errors from your libraries into codes clients understand. Throw after `next()`:

```ts
app.use(async (call, next) => {
    const result = await next();
    if (!result.ok && result.error.cause instanceof RecordNotFoundError) {
        throw defineError('NOT_FOUND', { cause: result.error.cause });
    }
});
```

### Limiting Concurrent Calls

A connection can have at most 100 calls in progress at once (the `maxConcurrentCalls` [app option](#app-options)). Calls over the limit fail with `RATE_LIMITED` before any middleware runs. That protects the server from one client opening thousands of streams over a single WebSocket. It counts calls per connection, though, and every HTTP call other than an input or bidirectional stream is its own connection, so the limit never applies to them.

To limit calls per user, or across the whole server, count them in middleware. `next()` resolves once a call is done, including every item of an output stream:

```ts
const inProgress = new Map<string, number>();

app.use(async (call, next) => {
    // `call.user` is set by authentication middleware that runs first (see Passing Data to Handlers)
    const key = call.user?.id ?? 'anonymous';
    const count = inProgress.get(key) ?? 0;
    if (count >= 20) {
        throw defineError('RATE_LIMITED', {
            message: 'too many calls in progress',
        });
    }
    inProgress.set(key, count + 1);
    try {
        await next();
    } finally {
        const left = inProgress.get(key)! - 1;
        if (left === 0) inProgress.delete(key);
        else inProgress.set(key, left);
    }
});
```

## Transports

An app serves calls over the transports you add to it. Without any, the HTTP and WebSocket transports are added with their default options when the app is served.

```ts
import { ArriApp, HttpAdapter, WebSocketAdapter } from '@arrirpc/server';

const app = new ArriApp();
app.transport(new HttpAdapter({ prefix: '/rpcs' }));
app.transport(new WebSocketAdapter({ path: '/rpcs/arri/ws' }));
```

Both are described in the app definition, so generated clients find them without any configuration besides the server's URL. See the [HTTP](/specifications/arri_rpc_http.md) and [WebSocket](/specifications/arri_rpc_ws.md) binding specs for how calls are carried over each.

The order you add transports in is your order of preference. Clients use the first one they can that carries a call's kind, unless they're told to use a specific one. Above, calls go over HTTP. With `splitCalls: false` on the `HttpAdapter`, input and bidirectional streams would go over WebSockets instead. See [Choosing a Transport](/specifications/arri_rpc.md#choosing-a-transport).

### HTTP

Every call is a `POST` to the procedure's path: `users.getUser` is `/users/get-user`, after the prefix. Output streams are sent as Server-Sent Events. Input and bidirectional streams are [split calls](#split-calls-and-connection-identity), spread over several requests.

| Option                     | Description                                                                                                                                                                                              |
| -------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `prefix`                   | Prepended to every path the adapter serves, e.g. `/rpcs`. Defaults to none.                                                                                                                              |
| `getRpcPath`               | Maps a procedure name to its path. Defaults to kebab-casing each part (`users.getUser` → `/users/get-user`).                                                                                             |
| `allowedOrigins`           | Browser origins that may call the server, besides its own. See [Browser Origins](#browser-origins).                                                                                                      |
| `cors`                     | The CORS headers sent to allowed origins: `allowCredentials`, `allowedHeaders`, `exposedHeaders`, `maxAgeSeconds`.                                                                                       |
| `onConnectionOpen`         | Runs with the request that opens each connection. See [Authentication](#authentication).                                                                                                                 |
| `getConnectionIdentity`    | Binds split calls to whoever started them. See [Split Calls](#split-calls-and-connection-identity).                                                                                                      |
| `splitCalls`               | Serve input and bidirectional streams. Defaults to true. See [Split Calls](#split-calls-and-connection-identity).                                                                                        |
| `heartbeatIntervalMs`      | How often open output streams get a heartbeat, so proxies don't close them and clients notice dead ones. Defaults to 20 seconds. `null` turns heartbeats off.                                            |
| `maxBodyBytes`             | Larger request bodies are rejected with `MESSAGE_TOO_LARGE`. Defaults to 16 MiB.                                                                                                                         |
| `maxBufferedOutputBytes`   | How much of an output stream may wait for the client to read it before the call stops getting the handler's next item. Defaults to 1 MiB. `null` turns the limit off. See [Slow Clients](#slow-clients). |
| `connectionIdleTimeoutMs`  | How long an idle split call connection is kept. Defaults to 60 seconds.                                                                                                                                  |
| `pendingInputTimeoutMs`    | How long input that arrives before its split call starts is held. Defaults to 10 seconds.                                                                                                                |
| `maxBufferedInputMessages` | The most out-of-order input messages a split call connection holds. Defaults to 128.                                                                                                                     |

Request bodies are read as JSON when their content type is `application/json`, `text/plain`, or missing. `curl -d` sends `application/x-www-form-urlencoded`, which is rejected, so use `--json` instead:

```bash
curl http://localhost:3000/say-hello --json '{"name":"world"}'
```

### WebSockets

The WebSocket transport carries every call on a client's single socket.

| Option                   | Description                                                                                                                                                                          |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `path`                   | The path that accepts upgrades. Defaults to `/arri/ws`.                                                                                                                              |
| `allowedOrigins`         | Browser origins that may open a socket, besides the server's own. See [Browser Origins](#browser-origins).                                                                           |
| `onConnectionOpen`       | Runs with the upgrade request when a socket opens. See [Authentication](#authentication).                                                                                            |
| `onUpgradeRequest`       | Runs before the socket opens. Return a `Response` to reject the upgrade. Browsers can't see why an upgrade was rejected, so prefer throwing from `onConnectionOpen`.                 |
| `heartbeatIntervalMs`    | How often each socket gets a heartbeat, so clients notice dead ones. Defaults to 20 seconds. `null` turns heartbeats off.                                                            |
| `maxMessageBytes`        | Larger messages are rejected with `MESSAGE_TOO_LARGE`. Defaults to 16 MiB.                                                                                                           |
| `maxBufferedOutputBytes` | How much may wait to be sent on a socket before its calls stop getting their handlers' next items. Defaults to 1 MiB. `null` turns the limit off. See [Slow Clients](#slow-clients). |

### Slow Clients

A client that reads more slowly than a handler yields would otherwise make the server hold everything it hasn't read yet. Instead, once more than `maxBufferedOutputBytes` is waiting, the call stops getting items from its handler until the client catches up: `yield` (or the iterator's `next()`) doesn't return until there's room. Write output streams so that waiting there is fine, e.g. don't hold a lock across a `yield`.

- **HTTP:** each output stream has its own limit, so a slow stream only slows itself.
- **WebSockets:** the limit is per socket, so a client that reads slowly slows all of its calls.
- Errors, `GOAWAY` and the other messages that end or manage calls are never held back, so stopping the app and cancelling calls still work while a client isn't reading.
- `null` turns this off. Only do that if every client is trusted to keep reading: without the limit, a client that stops reading makes the server hold everything its streams produce. In testing, 50 such clients filled a 4 GB heap in about 40 seconds, against under 80 MB with the default.

### Browser Origins

By default both transports only accept browser requests from the server's own origin. Requests from other origins are rejected, and requests without an `Origin` header (from servers, apps and scripts) are always accepted. List the other origins your web app runs on:

```ts
const origins = ['https://example.com', 'http://localhost:5173'];
app.transport(new HttpAdapter({ allowedOrigins: origins }));
app.transport(new WebSocketAdapter({ allowedOrigins: origins }));
```

`'*'` allows any origin. The HTTP adapter answers CORS preflight requests and adds CORS headers for allowed origins. It also rejects calls from other origins itself, since browsers send some requests without asking first.

### Authentication

Browsers only send cookies with the requests they make themselves: every HTTP request, but only the upgrade request of a WebSocket. So the transports extract what middleware needs to authenticate a call when a connection opens, and middleware does the authenticating.

Anything `onConnectionOpen` stores in `connection.data` is available to every call on the connection, as `call.connection.data`. Over HTTP it runs for every request, and once for each [split call](#split-calls-and-connection-identity) connection (with the request that opened it). Over WebSockets it runs with the upgrade request, and is shared by every call on the socket.

```ts
declare module '@arrirpc/server' {
    interface ConnectionData {
        sessionToken?: string;
    }
}

function onConnectionOpen(event: { connection: Connection; request: Request }) {
    // readCookie is your cookie parser of choice
    event.connection.data.sessionToken = readCookie(event.request, 'session');
}
app.transport(new HttpAdapter({ onConnectionOpen }));
app.transport(new WebSocketAdapter({ onConnectionOpen }));

app.use(async (call, next) => {
    call.user = await getUserForSession(call.connection.data.sessionToken);
    await next();
});
```

`onConnectionOpen` can also reject a connection by throwing an `ArriError`, e.g. `UNAUTHENTICATED`. Clients receive that error, over WebSockets too.

### Split Calls and Connection Identity

Browsers can't send a request body while they receive the response, so over HTTP, input and bidirectional streams are split calls: one request starts the call and receives its output, and separate requests carry its input. Their requests share a connection id.

Every request of a split call must reach the same server instance. Behind a load balancer without sticky sessions, set `splitCalls: false`. The app definition then says HTTP only carries unary calls and output streams (`supportedKinds`), so clients use another transport, such as WebSockets, for input and bidirectional streams. Calls of those kinds over HTTP fail with `UNIMPLEMENTED`.

Anyone who learns a connection id could use it, so bind split calls to whoever started them with `getConnectionIdentity`. Return what identifies the requester, such as their user or session id, or `undefined` for anonymous requests:

```ts
new HttpAdapter({
    getConnectionIdentity: async (request) =>
        (await getSession(request))?.userId,
});
```

Requests from anyone else are rejected as if the connection didn't exist. `undefined` is compared like any other identity, so anonymous requests can't use a signed-in user's connection. Pick something that stays the same for the length of a session, rather than e.g. a token that gets refreshed.

## Serving the App

### With the Arri CLI

`arri dev` and `arri build` serve the app for you. The server can be configured in `arri.config.ts`:

```ts
export default defineConfig({
    server: servers.tsServer({
        port: 3000,
        // https: { cert: './cert.pem', key: './key.pem' },
        // http2: true,
    }),
});
```

To control how the production build starts (e.g. to add [non-RPC routes](#non-rpc-routes)), write your own server entry and set `serverEntry`. It imports the app, with the procedures from `src/procedures`, from `virtual:arri/app`:

```ts
// src/server.ts, with servers.tsServer({ serverEntry: 'server.ts' })
import { serve } from '@arrirpc/server/serve';
import app from 'virtual:arri/app';

const server = serve(app, { port: process.env.PORT ?? 3000 });
await server.ready();
await app.start();
```

`arri dev` serves the app itself, so a custom server entry is only used by `arri build`.

### Without the Arri CLI

`serve` from `@arrirpc/server/serve` serves an app on Node, Bun or Deno, using [srvx](https://srvx.h3.dev) and [crossws](https://crossws.h3.dev):

```ts
import { ArriApp } from '@arrirpc/server';
import { serve } from '@arrirpc/server/serve';

const app = new ArriApp();
app.rpc('sayHello', sayHello);

const server = serve(app, { port: 3000 });
await server.ready();
await app.start();
```

On other runtimes, `createServeHandlers` returns what a fetch-style server needs: a `fetch` function for HTTP, and the [crossws](https://crossws.h3.dev) hooks for WebSockets.

```ts
// Cloudflare Workers, Bun, Deno, ...
import { createServeHandlers } from '@arrirpc/server';

const handlers = createServeHandlers(app);
export default { fetch: handlers.fetch };
```

File-based routing is a feature of the CLI. Without it, register procedures [manually](#registering-procedures-manually).

### Non-RPC Routes

The HTTP adapter only answers its own paths. To serve other routes alongside it, handle them before handing the request to the adapter. `handleRequest` returns `undefined` for requests that aren't Arri's:

```ts
const http = new HttpAdapter();
app.transport(http);

async function fetch(request: Request): Promise<Response> {
    const response = await http.handleRequest(request);
    if (response) return response;
    if (new URL(request.url).pathname === '/health') return new Response('ok');
    return new Response('not found', { status: 404 });
}
```

Wrapping the adapter is also the way to do anything that needs the raw request, such as checking a webhook's signature over the exact bytes it sent. See the `HttpAdapter` docs for an example.

### Starting and Stopping

- `app.start()` runs the `onStart` hooks, then starts the transports and the [workers](#workers). Calls are served even if it's never called, since some platforms (serverless) never start anything.
- `app.stop()` stops gracefully: clients are told to move to a new connection, and calls in progress get 10 seconds to finish (`timeoutMs`) before they're aborted. `app.stop({ graceful: false })` aborts them right away. Then the workers stop and the `onStop` hooks run.
- The CLI's server starts the app once it's listening, and stops it on `SIGINT` and `SIGTERM`. `arri dev` stops the old app and starts the new one each time it reloads.
- `app.onConnectionClose(listener)` runs whenever a connection closes, and `call.connection.onClose(listener)` when a specific call's connection does. Use them to clean up anything stored per connection.

## Workers and Lifecycle Hooks

Lifecycle hooks and workers run while the app is running: from `app.start()` to `app.stop()`. That's what lets `arri dev` restart them on every reload, instead of leaving the old ones running. Nothing runs when the app is only imported, e.g. when `arri build` reads its definition, and nothing runs on platforms that never call `app.start()`.

### Lifecycle Hooks

```ts
const app = new ArriApp({
    async onStart() {
        await db.connect();
    },
    async onStop() {
        await db.close();
    },
});

// or
app.onStart(() => cache.warm());
app.onStop(() => cache.flush());
```

- `onStart` hooks run one at a time, in the order they were added, before the transports start. If one throws, `app.start()` rejects with its error and nothing else starts.
- `onStop` hooks run one at a time, in reverse order, after the connections, transports and workers have stopped, so they can release what those used. They only run if every `onStart` hook did. Errors they throw are reported to [`onError`](#reporting-unexpected-errors) with the source `stop_hook`, and the other hooks still run.
- `app.onStart()` and `app.onStop()` return a function that removes the hook.

### Workers

Workers are background tasks, such as queue consumers or scheduled cleanups. Each one's `start()` is called when the app starts, with an `AbortSignal` that's aborted when the app stops:

```ts
import { setTimeout } from 'node:timers/promises';

import { defineWorker } from '@arrirpc/server';

app.registerWorker(
    defineWorker({
        name: 'session-cleanup',
        async start(signal) {
            while (!signal.aborted) {
                await deleteExpiredSessions();
                await setTimeout(60_000, undefined, { signal });
            }
        },
    }),
);

// a worker that sets something up and tears it down
app.registerWorker(
    defineWorker({
        name: 'emails',
        start() {
            emailWorker = new Worker('emails', sendEmail);
        },
        async stop() {
            await emailWorker.close();
        },
    }),
);

// a function is shorthand for a worker with only a start()
app.registerWorker(async (signal) => {
    // ...
});
```

Services can register workers too. They run when the service is added to an app:

```ts
const sessions = new ArriService('sessions');
sessions.registerWorker(sessionCleanup);
app.service(sessions);
```

- `app.start()` doesn't wait for workers, so a worker can run until its signal is aborted. A worker registered while the app is running starts right away.
- `app.stop()` aborts the signal, calls each worker's `stop()`, then waits for their `start()` to return, for up to `timeoutMs` (10 seconds by default).
- Errors from `start()` and `stop()` are reported to [`onError`](#reporting-unexpected-errors) with the source `worker`, and the worker in `context.worker`. A worker that hasn't returned by the deadline is reported the same way, and left running.
- An `AbortError` thrown once the app is stopping (e.g. by `setTimeout` from `node:timers/promises`) isn't reported, since that's the worker stopping as asked.

## App Options

```ts
const app = new ArriApp({
    info: { title: 'My API', version: '12' },
});
```

Limits and timeouts that can be turned off, here and on the transports, take `null` to turn them off. Leaving one out uses its default.

| Option                   | Description                                                                                                                                                         |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `info`                   | Included in the app definition. `info.version` becomes the generated clients' version, which they send with every call as `call.clientVersion`.                     |
| `validatorMode`          | `auto` (the default) compiles validators where the runtime allows `new Function()` and interprets them where it doesn't. `compiled` or `interpreted` forces one.    |
| `codecs`                 | Additional content types. JSON is always supported.                                                                                                                 |
| `onError`                | Receives unexpected errors. See [Reporting Unexpected Errors](#reporting-unexpected-errors).                                                                        |
| `exposeUnexpectedErrors` | Send the details of unexpected errors to clients. For development only. See [Unexpected Errors](#unexpected-errors).                                                |
| `maxQueuedInputItems`    | How many input stream items a call may have waiting for its handler. Defaults to 1000. `null` turns the limit off.                                                  |
| `maxConcurrentCalls`     | How many calls a connection may have in progress at once. Defaults to 100. `null` turns the limit off. See [Limiting Concurrent Calls](#limiting-concurrent-calls). |
| `onStart`, `onStop`      | Lifecycle hooks. See [Lifecycle Hooks](#lifecycle-hooks).                                                                                                           |
| `discovery`              | Set to `false` to stop serving the app definition from `arri.describe`. See [The App Definition](#the-app-definition).                                              |

Validators are compiled the first time a procedure is called, so importing an app (e.g. to read its definition) doesn't pay for compiling them.

## The App Definition

The app definition describes the app's procedures, types and transports. The CLI passes it to the client generators. It looks like this:

```json
{
    "schemaVersion": "0.1.0",
    "transports": {
        "http": {},
        "ws": { "path": "/arri/ws" }
    },
    "procedures": {
        "sayHello": {
            "kind": "unary",
            "input": "SayHelloParams",
            "output": "SayHelloResponse",
            "httpPath": "/say-hello"
        }
    },
    "definitions": {
        "SayHelloParams": {
            "properties": {
                "name": { "type": "string", "metadata": {} }
            },
            "metadata": { "id": "SayHelloParams" }
        },
        "SayHelloResponse": {
            "properties": {
                "message": { "type": "string", "metadata": {} }
            },
            "metadata": { "id": "SayHelloResponse" }
        }
    }
}
```

Running servers serve it as the built-in `arri.describe` procedure, at `POST /arri/describe` (after the HTTP prefix). `app.getAppDefinition()` returns it in code. Types that no procedure uses can be added with `app.registerDefinitions({ MyType })`.

To keep the definition private, either:

- **Restrict it** with middleware, e.g. require auth for `arri.describe`. Your own tools can still discover the API by sending credentials.
- **Turn it off** with `new ArriApp({ discovery: false })`. `arri.describe` then fails with `UNIMPLEMENTED`, and anything that discovers the API from the server stops working, such as running `arri codegen` against the server's URL or the Arri CLI's generic client. Give those tools the definition as a file instead. The CLI still writes it during `arri build`.

## Testing

`TestAdapter` is an in-memory transport for testing an app without a network. Each client it creates is one connection, which sends Arri messages straight to the app and records the ones sent back. Calls go through the app's middleware, validation and error handling like any other.

```ts
import { TestAdapter } from '@arrirpc/server';

test('getUser', async () => {
    const app = createApp(); // however your app is built
    const transport = new TestAdapter();
    app.transport(transport);
    const client = transport.connect();
    // what onConnectionOpen would read from the request (see Authentication)
    client.connection.data.sessionToken = 'test-session';

    await client.invoke('1', 'users.getUser', { id: '1' });
    const result = await client.waitForEnd('1'); // OK, ERROR or STREAM_END
    expect(result.type).toBe('OK');
});
```

- `client.invoke()`, `startStream()`, `sendData()`, `endStream()` and `cancel()` send messages for a call.
- `client.messages` has every message the server sent, and `client.messagesFor(reqId)` those for one call.
- `client.waitFor(predicate)`, `waitForEnd(reqId)` and `waitForData(reqId, count)` wait for messages to arrive.
- Message bodies are encoded bytes: `JSON.parse(new TextDecoder().decode(msg.body))` reads a JSON one.

## Arri CLI

```bash
# start the dev server
arri dev [flags]

# create a production build
arri build [flags]

# create a new project
arri init [dir]

# run the generators on an app definition file
arri codegen [path-to-definition-file]
```

See the [CLI docs](/tooling/cli/README.md) for details.

## Development

```bash
# build the library
pnpm nx build ts-server

# run the unit tests
pnpm nx test ts-server
```
