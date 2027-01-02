import {
    isReservedRpcName,
    isRpcKind,
    isValidRpcName,
    nullableOption,
    RESERVED_RPC_NAME_PREFIX,
    RpcKind,
} from '@arrirpc/core';
import { ASchema } from '@arrirpc/schema';
import {
    type AppDefinition,
    type Schema,
    SCHEMA_VERSION,
    type TransportDefinitions,
} from '@arrirpc/type-defs';
import { pascalCase } from 'scule';
import { randomUUID } from 'uncrypto';

import { createBuiltInRpcs } from './builtins';
import { Codec, CodecRegistry, jsonCodec } from './codecs';
import {
    ArriConnection,
    ConnectionContext,
    notifyConnectionCloseListener,
} from './connection';
import { ConnectionCloseListener } from './context';
import {
    defaultErrorReporter,
    ErrorReporter,
    safelyReport,
} from './error_reporting';
import { Middleware, MiddlewareChain } from './middleware';
import { Rpc } from './rpc';
import { PreparedRpc, ValidatorMode } from './schemas';
import { ArriService } from './service';
import { Connection, ConnectionSink, TransportAdapter } from './transport';
import { HttpAdapter } from './transport_http';
import { MaybePromise } from './utils';
import {
    type ArriWorker,
    defineWorker,
    type WorkerHandler,
    WorkerPool,
} from './worker';

/**
 * Runs when the app starts or stops. See {@link ArriApp.onStart} and {@link ArriApp.onStop}.
 */
export type LifecycleHook = () => MaybePromise<void>;

export interface ArriAppOptions {
    /**
     * Included in the app definition. `info.version` becomes the generated clients' version.
     */
    info?: AppDefinition['info'];
    /**
     * Additional codecs. JSON is always supported.
     */
    codecs?: Codec[];
    /**
     * How input and output schemas are validated. Defaults to `auto`: compiled validators
     * (`a.compile()`) where the runtime allows `new Function()`, interpreted validators where it doesn't.
     */
    validatorMode?: ValidatorMode;
    /**
     * How many input stream items a call may have waiting for its handler to read them. A client
     * that sends more fails the call with `RATE_LIMITED`, so a slow handler can't be made to buffer
     * unbounded input. Applies to input and bidirectional streams. Defaults to 1000. `null` turns
     * the limit off.
     */
    maxQueuedInputItems?: number | null;
    /**
     * How many calls a connection may have in progress at once. A call over the limit fails with
     * `RATE_LIMITED` before any middleware runs, so one client can't make the server run unbounded
     * handlers. Defaults to 100. `null` turns the limit off.
     *
     * This counts calls per connection: the calls on one WebSocket, or the input and bidirectional
     * streams on one HTTP logical connection. Every other HTTP call is its own connection, so this
     * never limits them. To limit calls per user, or across the server, use middleware (see the
     * README).
     */
    maxConcurrentCalls?: number | null;
    /**
     * Receives errors that mean the server has a bug, wherever they happen: calls that fail with
     * `INTERNAL` or `OUTPUT_ENCODING_ERROR` (which is what any thrown non-`ArriError` becomes),
     * including after the call ended, transport hooks that throw, and close listeners that throw.
     * Defaults to `console.error`.
     *
     * Expected failures (`NOT_FOUND`, `INVALID_INPUT`, ...) aren't sent here: they're call outcomes,
     * which middleware can log. See {@link ErrorContext} for where each error came from.
     *
     * @example
     * new ArriApp({
     *     onError(error, context) {
     *         Sentry.captureException(error, { tags: { source: context.source } });
     *     },
     * })
     */
    onError?: ErrorReporter;
    /**
     * Send the message and stack trace of unexpected errors to clients, instead of a generic
     * `internal server error`. For development only: they can contain anything, e.g. database
     * details. Defaults to false.
     *
     * Only applies to errors that wrap something that was thrown (an `ArriError`'s `cause`). To
     * decide what clients see case by case, replace the error in a middleware.
     */
    exposeUnexpectedErrors?: boolean;
    /**
     * Whether the built-in `arri.describe` procedure serves the app definition. Defaults to true.
     * When false it fails with `UNIMPLEMENTED`, and anything that discovers the API from the
     * server stops working, e.g. `arri codegen` and the Arri CLI's generic client pointed at its
     * URL. They need the definition as a file instead.
     *
     * To keep the definition from the public but not from your own tools, restrict
     * `arri.describe` with middleware (e.g. require auth) instead.
     */
    discovery?: boolean;
    /** Same as calling {@link ArriApp.onStart} */
    onStart?: LifecycleHook;
    /** Same as calling {@link ArriApp.onStop} */
    onStop?: LifecycleHook;
}

/** See {@link ArriAppOptions.maxQueuedInputItems} */
export const DEFAULT_MAX_QUEUED_INPUT_ITEMS = 1000;

/** See {@link ArriAppOptions.maxConcurrentCalls} */
export const DEFAULT_MAX_CONCURRENT_CALLS = 100;

export interface StopOptions {
    /**
     * When true (the default) every connection is sent GOAWAY and in-flight calls get `timeoutMs` to
     * finish before they are aborted. When false in-flight calls are aborted immediately, which is
     * what a dev server reloading on save wants.
     */
    graceful?: boolean;
    /**
     * How long a graceful stop waits for in-flight calls, and how long any stop waits for workers to
     * return. Defaults to 10 seconds. Long-lived output streams never finish on their own, so an
     * unbounded wait is a footgun.
     */
    timeoutMs?: number;
}

/**
 * - `idle`: never started. Calls are still served, because on some platforms (serverless) nothing ever calls `start()`.
 * - `running`: started.
 * - `stopping`: draining. New calls are rejected with `UNAVAILABLE`.
 * - `stopped`: new calls are rejected with `UNAVAILABLE` until `start()` is called again.
 */
export type ArriAppState = 'idle' | 'running' | 'stopping' | 'stopped';

export class ArriApp {
    private readonly procedures = new Map<string, PreparedRpc>();
    /** Spec-defined `arri.*` procedures. Served like any other, but not listed by {@link getRpcs}. */
    private readonly builtInProcedures = new Map<string, PreparedRpc>();
    private readonly validatorMode: ValidatorMode;
    private readonly info: AppDefinition['info'];
    private readonly extraDefinitions = new Map<string, ASchema>();
    private readonly middlewares: Middleware[] = [];
    private readonly transports: TransportAdapter[] = [];
    /** Each adapter's `supportedKinds` */
    private readonly supportedKinds = new Map<
        TransportAdapter,
        ReadonlySet<RpcKind>
    >();
    private readonly connections = new Set<ArriConnection>();
    private readonly connectionCloseListeners =
        new Set<ConnectionCloseListener>();
    private readonly connectionContext: ConnectionContext;
    private _state: ArriAppState = 'idle';
    private readonly reportError: ErrorReporter;
    private stopping: Promise<void> | undefined;
    private readonly startHooks: LifecycleHook[] = [];
    private readonly stopHooks: LifecycleHook[] = [];
    /** Whether every `onStart` hook ran since the last stop, so the `onStop` hooks should run */
    private startHooksRan = false;
    private readonly workers: WorkerPool;

    constructor(options: ArriAppOptions = {}) {
        this.validatorMode = options.validatorMode ?? 'auto';
        this.info = options.info;
        for (const [name, rpc] of createBuiltInRpcs({
            getAppDefinition: () => this.getAppDefinition(),
            discovery: options.discovery ?? true,
        })) {
            // app middleware applies to built-ins too, so e.g. auth can restrict arri.describe
            this.builtInProcedures.set(
                name,
                new PreparedRpc(rpc, this.validatorMode, [this.middlewares]),
            );
        }
        const codecs = new CodecRegistry([
            jsonCodec,
            ...(options.codecs ?? []),
        ]);
        const maxQueuedInputItems = nullableOption(
            'maxQueuedInputItems',
            options.maxQueuedInputItems,
            {
                default: DEFAULT_MAX_QUEUED_INPUT_ITEMS,
                allowed: 'positive_integer',
                nullMeans: 'for no limit',
            },
        );
        const maxConcurrentCalls = nullableOption(
            'maxConcurrentCalls',
            options.maxConcurrentCalls,
            {
                default: DEFAULT_MAX_CONCURRENT_CALLS,
                allowed: 'positive_integer',
                nullMeans: 'for no limit',
            },
        );
        const onError = options.onError ?? defaultErrorReporter;
        this.reportError = (error, context) =>
            safelyReport(onError, error, context);
        this.workers = new WorkerPool((error, worker) =>
            this.reportError(error, { source: 'worker', worker }),
        );
        if (options.onStart) this.onStart(options.onStart);
        if (options.onStop) this.onStop(options.onStop);
        this.connectionContext = {
            codecs,
            maxQueuedInputItems,
            maxConcurrentCalls,
            exposeUnexpectedErrors: options.exposeUnexpectedErrors ?? false,
            reportError: this.reportError,
            getRpc: (name) => this.getPreparedRpc(name),
            transportsSupporting: (kind) => {
                const names = this.transports
                    .filter((t) => t.supportedKinds.includes(kind))
                    .map((t) => t.name);
                return [...new Set(names)];
            },
            isAccepting: () =>
                this._state === 'idle' || this._state === 'running',
            onClose: (connection, event) => {
                this.connections.delete(connection);
                for (const listener of this.connectionCloseListeners) {
                    notifyConnectionCloseListener(
                        listener,
                        event,
                        this.reportError,
                    );
                }
            },
        };
    }

    get state(): ArriAppState {
        return this._state;
    }

    /**
     * The number of open connections across every transport
     */
    get connectionCount(): number {
        return this.connections.size;
    }

    rpc<TIn, TOut>(name: string, rpc: Rpc<TIn, TOut>): void {
        this.registerRpc(name, rpc, [this.middlewares]);
    }

    /**
     * Add a service: its procedures (and those of its child services) are registered under its name.
     * Procedures added to the service later are registered too.
     */
    service(service: ArriService): void {
        service.claimParent('the app');
        service.attach({
            registry: this,
            prefix: '',
            middleware: [this.middlewares],
        });
    }

    /**
     * @internal Used by {@link ArriService}
     */
    registerRpc(
        name: string,
        rpc: Rpc<any, any>,
        middleware: MiddlewareChain,
    ): void {
        if (!isValidRpcName(name)) {
            throw new Error(`"${name}" is not a valid rpc name`);
        }
        if (isReservedRpcName(name)) {
            throw new Error(
                `"${name}" is a reserved rpc name. Names starting with "${RESERVED_RPC_NAME_PREFIX}" are reserved for built-in procedures.`,
            );
        }
        if (this.procedures.has(name)) {
            throw new Error(`An rpc named "${name}" is already registered`);
        }
        this.procedures.set(
            name,
            new PreparedRpc(rpc, this.validatorMode, middleware),
        );
    }

    getRpc(name: string): Rpc<any, any> | undefined {
        return this.procedures.get(name)?.rpc;
    }

    private getPreparedRpc(name: string): PreparedRpc | undefined {
        return this.procedures.get(name) ?? this.builtInProcedures.get(name);
    }

    /**
     * Every registered procedure. This is what app definition generation reads, and it is available
     * without starting the app. Built-in `arri.*` procedures are not included.
     */
    getRpcs(): ReadonlyMap<string, Rpc<any, any>> {
        const result = new Map<string, Rpc<any, any>>();
        for (const [name, procedure] of this.procedures) {
            result.set(name, procedure.rpc);
        }
        return result;
    }

    /**
     * Add types to the app definition that no procedure references, so generated clients include
     * them too
     */
    registerDefinitions(definitions: Record<string, ASchema>): void {
        for (const [name, schema] of Object.entries(definitions)) {
            this.extraDefinitions.set(name, schema);
        }
    }

    /**
     * Describes every registered procedure and the types they use. This is what client generators
     * read and what `arri.describe` returns. Built-in `arri.*` procedures are not included.
     *
     * Each procedure's `httpPath` comes from the app's first {@link HttpAdapter}. It's relative to the
     * adapter's prefix, so clients use a base URL that includes the prefix. Without an HTTP adapter
     * it's left out.
     */
    getAppDefinition(): AppDefinition {
        const definitions: Record<string, Schema> = {};
        const procedures: AppDefinition['procedures'] = {};
        const http = this.transports.find(
            (t): t is HttpAdapter => t instanceof HttpAdapter,
        );
        for (const [name, { rpc }] of this.procedures) {
            const input = rpc.input
                ? definitionName(name, 'input', rpc.input)
                : undefined;
            const output = rpc.output
                ? definitionName(name, 'output', rpc.output)
                : undefined;
            if (input) definitions[input] = rpc.input as Schema;
            if (output) definitions[output] = rpc.output as Schema;
            procedures[name] = {
                kind: rpc.type,
                input,
                output,
                description: rpc.description,
                isDeprecated: rpc.isDeprecated,
                deprecatedNote: rpc.deprecatedNote,
                deprecatedSince: rpc.deprecatedSince,
                httpPath: http?.getHttpPath(name),
            };
        }
        for (const [name, schema] of this.extraDefinitions) {
            definitions[name] = schema as Schema;
        }
        const transports: TransportDefinitions = {};
        for (const transport of this.transports) {
            // like httpPath, the first adapter with a name wins
            if (transport.name in transports) continue;
            transports[transport.name] = {
                ...transport.describe?.(),
                supportedKinds: [...transport.supportedKinds],
            };
        }
        return {
            schemaVersion: SCHEMA_VERSION,
            info: this.info,
            transports,
            procedures,
            definitions,
        };
    }

    /**
     * The registered transport adapters, in registration order
     */
    getTransports(): readonly TransportAdapter[] {
        return [...this.transports];
    }

    /**
     * Run `listener` whenever any connection closes, on any transport. Runs after the connection's own
     * listeners. Returns a function that removes the listener.
     */
    onConnectionClose(listener: ConnectionCloseListener): () => void {
        this.connectionCloseListeners.add(listener);
        return () => {
            this.connectionCloseListeners.delete(listener);
        };
    }

    /**
     * Runs for every call to every procedure, including those in services and built-in `arri.*`
     * procedures. Middleware runs in the order it was added, before any service's middleware.
     */
    use(middleware: Middleware): void {
        this.middlewares.push(middleware);
    }

    /**
     * Register a background worker. It's started by `start()` (or right away if the app is running)
     * and stopped by `stop()`. Errors it throws are reported to `onError`. See {@link ArriWorker}.
     *
     * ```ts
     * app.registerWorker({
     *     name: 'cleanup',
     *     async start(signal) {
     *         while (!signal.aborted) {
     *             await deleteExpiredSessions();
     *             await setTimeout(60_000, undefined, { signal });
     *         }
     *     },
     * });
     * ```
     */
    registerWorker(worker: ArriWorker | WorkerHandler): void {
        this.workers.add(defineWorker(worker));
    }

    /**
     * Run `hook` each time the app starts, before its transports and workers start. Hooks run one
     * at a time, in the order they were added. If one throws, `start()` rejects with that error.
     * Returns a function that removes the hook.
     */
    onStart(hook: LifecycleHook): () => void {
        this.startHooks.push(hook);
        return () => removeItem(this.startHooks, hook);
    }

    /**
     * Run `hook` each time the app stops, after its connections, transports and workers have
     * stopped, so it can release what they used (e.g. a database pool). Hooks run one at a time, in
     * the reverse of the order they were added, and only if the `onStart` hooks all ran. Errors
     * they throw are reported to `onError`. Returns a function that removes the hook.
     */
    onStop(hook: LifecycleHook): () => void {
        this.stopHooks.push(hook);
        return () => removeItem(this.stopHooks, hook);
    }

    /**
     * Register a transport. The adapter is attached immediately and may begin serving connections
     * whether or not `start()` is ever called.
     */
    transport(adapter: TransportAdapter): void {
        if (this.transports.includes(adapter)) {
            throw new Error(
                `Transport "${adapter.name}" is already registered with this app`,
            );
        }
        if (this._state === 'running' || this._state === 'stopping') {
            throw new Error(
                `Transports must be registered before the app is started`,
            );
        }
        validateSupportedKinds(adapter);
        this.transports.push(adapter);
        this.supportedKinds.set(adapter, new Set(adapter.supportedKinds));
        adapter.attach({
            openConnection: (sink) => this.openConnection(adapter, sink),
            reportError: (error, context) =>
                this.reportError(error, {
                    ...context,
                    transport: adapter.name,
                }),
            getRpc: (name) => this.getPreparedRpc(name)?.rpc,
            // adapters route built-in procedures too
            getRpcs: () => {
                const rpcs = new Map(this.getRpcs());
                for (const [name, procedure] of this.builtInProcedures) {
                    rpcs.set(name, procedure.rpc);
                }
                return rpcs;
            },
        });
    }

    async start(): Promise<void> {
        if (this._state === 'running') return;
        if (this._state === 'stopping') {
            throw new Error(`Cannot start the app while it is stopping`);
        }
        this._state = 'running';
        try {
            for (const hook of this.startHooks) await hook();
        } catch (err) {
            this._state = 'stopped';
            throw err;
        }
        this.startHooksRan = true;
        const started: TransportAdapter[] = [];
        try {
            for (const adapter of this.transports) {
                await adapter.start?.();
                started.push(adapter);
            }
        } catch (err) {
            for (const adapter of started.reverse()) {
                await adapter.stop?.();
            }
            await this.runStopHooks();
            this._state = 'stopped';
            throw err;
        }
        this.workers.start();
    }

    /**
     * Stop serving calls and release every transport's resources. The app can be started again afterwards.
     *
     * Order:
     * 1. stop accepting new calls and send GOAWAY on every connection
     * 2. (graceful) wait for in-flight calls, up to `timeoutMs`
     * 3. abort whatever is left and close every connection
     * 4. stop each transport, in reverse registration order
     * 5. stop the workers, and wait up to `timeoutMs` for them to return
     * 6. run the `onStop` hooks
     */
    stop(options: StopOptions = {}): Promise<void> {
        if (this.stopping) return this.stopping;
        this.stopping = this.performStop(options).finally(() => {
            this.stopping = undefined;
        });
        return this.stopping;
    }

    private async performStop(options: StopOptions) {
        const graceful = options.graceful ?? true;
        const timeoutMs = options.timeoutMs ?? 10_000;
        this._state = 'stopping';
        const connections = [...this.connections];
        await Promise.all(
            connections.map((c) => c.goAway('server is shutting down')),
        );
        if (graceful) {
            await withTimeout(
                Promise.all(connections.map((c) => c.idle())),
                timeoutMs,
            );
        }
        // includes connections opened while draining
        await Promise.all(
            [...this.connections].map((c) => c.shutdown('server stopped')),
        );
        for (const adapter of [...this.transports].reverse()) {
            await adapter.stop?.();
        }
        await this.workers.stop(timeoutMs);
        await this.runStopHooks();
        this._state = 'stopped';
    }

    private async runStopHooks() {
        if (!this.startHooksRan) return;
        this.startHooksRan = false;
        for (const hook of [...this.stopHooks].reverse()) {
            try {
                await hook();
            } catch (err) {
                this.reportError(err, { source: 'stop_hook' });
            }
        }
    }

    private openConnection(
        adapter: TransportAdapter,
        sink: ConnectionSink,
    ): Connection {
        const connection = new ArriConnection(
            randomUUID(),
            adapter.name,
            sink,
            this.connectionContext,
            this.supportedKinds.get(adapter)!,
        );
        this.connections.add(connection);
        if (!this.connectionContext.isAccepting()) {
            void connection.goAway('server is shutting down');
        }
        return connection;
    }
}

function validateSupportedKinds(adapter: TransportAdapter) {
    const kinds: unknown = adapter.supportedKinds;
    if (!Array.isArray(kinds)) {
        throw new Error(
            `Transport "${adapter.name}" must list the kinds of procedure it carries in supportedKinds`,
        );
    }
    if (kinds.length === 0) {
        throw new Error(
            `Transport "${adapter.name}" must support at least one kind of procedure`,
        );
    }
    for (const kind of kinds) {
        if (!isRpcKind(kind)) {
            throw new Error(
                `Transport "${adapter.name}" lists an unknown procedure kind: ${JSON.stringify(kind)}`,
            );
        }
    }
}

function removeItem<T>(items: T[], item: T) {
    const index = items.indexOf(item);
    if (index !== -1) items.splice(index, 1);
}

async function withTimeout(promise: Promise<unknown>, timeoutMs: number) {
    let timer: ReturnType<typeof setTimeout> | undefined;
    const timeout = new Promise<void>((resolve) => {
        timer = setTimeout(resolve, timeoutMs);
    });
    try {
        await Promise.race([promise, timeout]);
    } finally {
        clearTimeout(timer);
    }
}

/**
 * A schema's name in the app definition: its `id`, or one derived from the procedure name
 * (`users.getUser` → `UsersGetUserInput`)
 */
function definitionName(
    rpcName: string,
    kind: 'input' | 'output',
    schema: ASchema,
): string {
    return (
        schema.metadata?.id ??
        pascalCase(`${rpcName.split('.').join('_')}_${kind}`, {
            normalize: true,
        })
    );
}
