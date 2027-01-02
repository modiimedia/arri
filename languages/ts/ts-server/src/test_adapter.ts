import {
    ArriHeaders,
    ClientMessage,
    RPC_KINDS,
    RpcKind,
    ServerMessage,
    unwrapReqId,
} from '@arrirpc/core';

import { Connection, TransportAdapter, TransportHost } from './transport';
import { textEncoder } from './utils';

/**
 * An in-memory transport for testing an app without a network. Each {@link TestClient} is one
 * connection, which sends Arri messages straight to the app and records the ones it sends back.
 *
 * ```ts
 * const transport = new TestAdapter();
 * app.transport(transport);
 * const client = transport.connect();
 * await client.invoke('1', 'users.getUser', { id: '1' });
 * const result = await client.waitForEnd('1'); // OK, ERROR or STREAM_END
 * expect(result.type).toBe('OK');
 * ```
 *
 * Calls run through the app's middleware, validation and error handling like any other. There's no
 * request for anything to read auth from, so set what a real transport would on
 * `client.connection.data` before calling.
 */
export class TestAdapter implements TransportAdapter {
    private host: TransportHost | undefined;
    private readonly clients = new Set<TestClient>();
    isStarted = false;
    startCount = 0;
    stopCount = 0;

    readonly supportedKinds: readonly RpcKind[];

    /**
     * @param options.supportedKinds the kinds this transport carries, to test how an app behaves
     * with a transport that doesn't carry every kind. Defaults to every kind.
     */
    constructor(
        readonly name: string = 'test',
        options: { supportedKinds?: readonly RpcKind[] } = {},
    ) {
        this.supportedKinds = options.supportedKinds ?? RPC_KINDS;
    }

    attach(host: TransportHost): void {
        if (this.host) {
            throw new Error(
                `TestAdapter "${this.name}" is already attached to an app`,
            );
        }
        this.host = host;
    }

    start() {
        this.isStarted = true;
        this.startCount++;
    }

    stop() {
        this.isStarted = false;
        this.stopCount++;
        for (const client of this.clients) client.disconnect();
        this.clients.clear();
    }

    connect(): TestClient {
        if (!this.host) {
            throw new Error(
                `TestAdapter "${this.name}" must be registered with an app before connecting`,
            );
        }
        const client = new TestClient();
        client.connection = this.host.openConnection({
            send: (msg) => client.push(msg),
            close: (reason) => {
                client.closedByServer = true;
                client.closeReason = reason;
                this.clients.delete(client);
            },
        });
        this.clients.add(client);
        return client;
    }
}

type Waiter = {
    predicate: (msg: ServerMessage) => boolean;
    resolve: (msg: ServerMessage) => void;
};

/**
 * The client side of a test connection. Records everything the server sends.
 */
export class TestClient {
    connection!: Connection;
    readonly messages: ServerMessage[] = [];
    closedByServer = false;
    closeReason: string | undefined;
    private waiters: Waiter[] = [];

    /** @internal */
    push(msg: ServerMessage) {
        this.messages.push(msg);
        this.waiters = this.waiters.filter((w) => {
            if (!w.predicate(msg)) return true;
            w.resolve(msg);
            return false;
        });
    }

    send(msg: ClientMessage): Promise<void> {
        return this.connection.receive(msg);
    }

    invoke(
        reqId: string,
        rpcName: string,
        body?: unknown,
        options: Partial<
            Omit<Extract<ClientMessage, { type: 'INVOCATION' }>, 'type'>
        > = {},
    ) {
        return this.send({
            type: 'INVOCATION',
            reqId,
            rpcName,
            headers: new ArriHeaders(),
            body: typeof body === 'undefined' ? undefined : json(body),
            ...options,
        });
    }

    startStream(reqId: string, contentType?: string) {
        return this.send({
            type: 'STREAM_START',
            reqId,
            contentType,
            headers: new ArriHeaders(),
        });
    }

    sendData(reqId: string, body: unknown) {
        return this.send({ type: 'STREAM_DATA', reqId, body: json(body) });
    }

    endStream(reqId: string) {
        return this.send({ type: 'STREAM_END', reqId });
    }

    cancel(reqId: string, reason?: string) {
        return this.send({ type: 'CANCEL', reqId, reason });
    }

    /**
     * The client went away
     */
    disconnect() {
        this.connection.close('client disconnected');
    }

    messagesFor(reqId: string | undefined): ServerMessage[] {
        return this.messages.filter((m) => unwrapReqId(m) === reqId);
    }

    waitFor(
        predicate: (msg: ServerMessage) => boolean,
        timeoutMs = 1000,
    ): Promise<ServerMessage> {
        const existing = this.messages.find(predicate);
        if (existing) return Promise.resolve(existing);
        return new Promise((resolve, reject) => {
            const timer = setTimeout(() => {
                this.waiters = this.waiters.filter((w) => w !== waiter);
                reject(new Error(`timed out after ${timeoutMs}ms`));
            }, timeoutMs);
            const waiter: Waiter = {
                predicate,
                resolve: (msg) => {
                    clearTimeout(timer);
                    resolve(msg);
                },
            };
            this.waiters.push(waiter);
        });
    }

    /**
     * Wait for the message that terminates a call (OK, ERROR, or STREAM_END)
     */
    waitForEnd(reqId: string, timeoutMs?: number): Promise<ServerMessage> {
        return this.waitFor(
            (m) =>
                unwrapReqId(m) === reqId &&
                (m.type === 'OK' ||
                    m.type === 'ERROR' ||
                    m.type === 'STREAM_END'),
            timeoutMs,
        );
    }

    /**
     * Wait for the nth STREAM_DATA message (1-indexed) of a call
     */
    waitForData(reqId: string, count: number, timeoutMs?: number) {
        let seen = 0;
        return this.waitFor((m) => {
            if (m.type !== 'STREAM_DATA' || m.reqId !== reqId) return false;
            seen++;
            return seen >= count;
        }, timeoutMs);
    }
}

/**
 * Encodes a value as a JSON message body
 */
export function json(input: unknown): Uint8Array {
    return textEncoder.encode(JSON.stringify(input));
}
