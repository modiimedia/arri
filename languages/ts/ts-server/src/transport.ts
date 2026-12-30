import { ClientMessage, RpcKind, ServerMessage } from '@arrirpc/core';

import { ConnectionCloseListener, ConnectionData } from './context';
import { ErrorContext } from './error_reporting';
import { Rpc } from './rpc';
import { MaybePromise } from './utils';

/**
 * Carries Arri messages over a specific transport (HTTP, WebSockets, TCP, etc).
 *
 * An adapter's job is limited to:
 *
 * 1. Opening a {@link Connection} (via {@link TransportHost.openConnection}) whenever a client connects.
 * 2. Translating the transport's native frames into {@link ClientMessage}s and passing them to {@link Connection.receive}.
 * 3. Writing the {@link ServerMessage}s core hands to its {@link ConnectionSink} back to that client.
 * 4. Calling {@link Connection.close} when the client goes away.
 *
 * Everything that depends on protocol state (request ids, call tracking, cancellation, encoding,
 * validation, GOAWAY) is handled by core.
 *
 * Adapters must not have side effects when constructed. Tools import the app module just to read
 * its definition, so ports should only be bound in {@link start}.
 */
export interface TransportAdapter {
    /**
     * A label for this transport. Exposed to handlers as `call.connection.transport`, and the key of this
     * transport's entry in the app definition's `transports`. It is not an identity, so two instances
     * of the same adapter may share a name.
     */
    readonly name: string;

    /**
     * This transport's entry in the app definition's `transports`: whatever its clients need to know,
     * such as paths. Must be JSON. Code generators copy it into clients unchanged, and the client's
     * dispatcher for this transport reads it.
     */
    describe?(): Record<string, unknown> | undefined;

    /**
     * The procedure kinds this transport carries (`RPC_KINDS` from `@arrirpc/core` for all of
     * them). Core publishes it in the app definition as the entry's `supportedKinds`, so clients
     * pick another transport for the other kinds, and rejects calls of other kinds with
     * `UNIMPLEMENTED`.
     */
    readonly supportedKinds: readonly RpcKind[];

    /**
     * Called once, when the adapter is registered with an app. The adapter can accept connections from
     * this point on, even if {@link start} is never called (e.g. serverless platforms where the
     * platform owns the listener).
     */
    attach(host: TransportHost): void;

    /**
     * Start any resources this adapter owns, such as a listener on a port.
     */
    start?(): MaybePromise<void>;

    /**
     * Release everything {@link start} acquired. Called after core has drained and closed every
     * connection, so it should not need to wait for clients.
     *
     * The app may be started again afterwards (dev servers restart on file changes), so this must
     * leave nothing behind: listeners, sockets, timers.
     */
    stop?(): MaybePromise<void>;
}

/**
 * What core gives an adapter when it is attached.
 */
export interface TransportHost {
    /**
     * Open a connection. Call this once per client connection: a socket, a single HTTP request, or a
     * logical connection that spans multiple requests.
     */
    openConnection(sink: ConnectionSink): Connection;

    /**
     * Look up a procedure. Adapters may need this to translate native requests, for example to tell
     * whether an HTTP request body is a single input or a stream of inputs.
     */
    getRpc(rpcName: string): Rpc<any, any> | undefined;

    /**
     * Every registered procedure, keyed by name. Adapters that route by something other than the rpc
     * name (e.g. HTTP paths) build their routing table from this. Procedures can be registered after
     * the adapter is attached, so adapters should not assume this never changes.
     */
    getRpcs(): ReadonlyMap<string, Rpc<any, any>>;

    /**
     * Report an error that means the server has a bug, e.g. a hook the app gave the adapter threw
     * something other than an `ArriError`. Goes to the app's `onError`, with this adapter's name as
     * the context's `transport`. Never throws.
     */
    reportError(
        error: unknown,
        context: Omit<ErrorContext, 'transport' | 'call' | 'callError'>,
    ): void;
}

/**
 * Where core writes the messages for one connection.
 */
export interface ConnectionSink {
    /**
     * Write a message to the client. Messages for a single call are sent in order and never
     * concurrently. If this throws or rejects core treats the connection as lost and closes it.
     */
    send(msg: ServerMessage): MaybePromise<void>;

    /**
     * Core is closing the connection (e.g. the app is stopping). Release the native connection.
     * Not called when the adapter itself closed the connection via {@link Connection.close}.
     */
    close?(reason?: string): MaybePromise<void>;
}

/**
 * A connection as seen by an adapter. Request ids are scoped to a connection.
 */
export interface Connection {
    /**
     * A random, unguessable id issued by core. Bindings that need a logical connection id on the wire
     * (e.g. HTTP's `arri-connection-id`) should use this one.
     */
    readonly id: string;
    readonly transport: string;
    readonly isClosed: boolean;
    /**
     * Shared by every call on this connection, as `call.connection.data`. Set it when the connection
     * opens, before any call on it is dispatched. See {@link ConnectionData}.
     */
    readonly data: ConnectionData;

    /**
     * Hand a message from the client to core. Resolves once the message has been dispatched, not
     * when the call it belongs to finishes. Never rejects.
     *
     * Messages are handled in the order `receive` is called, so there's no need to await one before
     * passing the next: call it for each message as it arrives (e.g. a STREAM_DATA right behind its
     * INVOCATION finds the call already started).
     */
    receive(msg: ClientMessage): Promise<void>;

    /**
     * A message from the client could not be used: it failed to parse, or it exceeded a size limit.
     *
     * Pass the request id if it could be recovered (`parseClientMessage` returns it when it can) so
     * core fails that call rather than leaving it hanging. Without one, core sends a connection-level
     * ERROR. The connection stays open. If the transport's framing itself is broken, the adapter
     * should close the connection after reporting.
     */
    reportInvalidMessage(details: InvalidMessageDetails): Promise<void>;

    /**
     * The client is gone. Terminates every call on this connection.
     */
    close(reason?: string): void;

    /**
     * Run `listener` when this connection closes, whoever closed it. If it is already closed the
     * listener runs on the next microtask. Returns a function that removes the listener.
     */
    onClose(listener: ConnectionCloseListener): () => void;
}

export interface InvalidMessageDetails {
    /**
     * Why the message was rejected. Sent to the client as the error message.
     */
    description: string;
    reqId?: string;
    /**
     * Defaults to `PROTOCOL_ERROR`
     */
    errorCode?: 'PROTOCOL_ERROR' | 'MESSAGE_TOO_LARGE';
}
