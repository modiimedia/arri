import {
    ArriHeaders,
    CancelMessage,
    ClientMessage,
    InvocationMessage,
    isValidHeaderValue,
    isValidReqId,
    Ok,
    Result,
    RpcKind,
    ServerMessage,
    StreamDataMessage,
    StreamEndMessage,
    StreamStartMessage,
    unsupportedKindError,
} from '@arrirpc/core';
import { errorMessageFromErrors, ValueError } from '@arrirpc/schema';

import { Codec, CodecRegistry } from './codecs';
import {
    CallConnection,
    ConnectionCloseEvent,
    ConnectionCloseListener,
    ConnectionData,
    RpcStreamingCall,
} from './context';
import {
    defaultErrorReporter,
    ErrorReporter,
    isServerFault,
    safelyReport,
} from './error_reporting';
import { ArriError, exposeCause } from './errors';
import { runMiddlewareChain } from './middleware';
import { Rpc } from './rpc';
import { PreparedRpc, PreparedSchema } from './schemas';
import { InputStream } from './stream';
import { isStreamItem } from './stream_item';
import { Connection, ConnectionSink, InvalidMessageDetails } from './transport';

/**
 * What a connection needs from the app that owns it.
 */
export interface ConnectionContext {
    getRpc(rpcName: string): PreparedRpc | undefined;
    /** The names of the app's transports that carry `kind`, in registration order */
    transportsSupporting(kind: RpcKind): string[];
    isAccepting(): boolean;
    readonly codecs: CodecRegistry;
    /** See `ArriAppOptions.maxQueuedInputItems`. `null` means no limit. */
    readonly maxQueuedInputItems: number | null;
    /** See `ArriAppOptions.maxConcurrentCalls`. `null` means no limit. */
    readonly maxConcurrentCalls: number | null;
    /** See `ArriAppOptions.exposeUnexpectedErrors` */
    readonly exposeUnexpectedErrors: boolean;
    /** See `ArriAppOptions.onError`. Never throws. */
    reportError: ErrorReporter;
    onClose(connection: ArriConnection, event: ConnectionCloseEvent): void;
}

type InputState =
    /** the procedure's input is not a stream */
    | 'none'
    /** waiting for the client's STREAM_START */
    | 'awaiting_start'
    | 'open'
    /** the client sent STREAM_END */
    | 'ended';

interface ActiveCall {
    readonly reqId: string;
    readonly rpc: Rpc<any, any>;
    readonly procedure: PreparedRpc;
    /** Every call gets the streaming variant; non-streaming handlers are typed without `sendStreamStart` */
    readonly ctx: RpcStreamingCall;
    readonly abortController: AbortController;
    readonly requestCodec: Codec;
    /** The INVOCATION body. Decoded inside the middleware chain, for procedures without a stream input */
    readonly body: Uint8Array | undefined;
    readonly outputCodec: Codec;
    readonly input: InputStream<unknown> | undefined;
    inputState: InputState;
    inputCodec: Codec | undefined;
    isTerminated: boolean;
    /** Set once STREAM_START has been sent (or is being sent) for the server's output stream */
    streamStart: Promise<void> | undefined;
    /** Resolves once the call is terminated and its final message (if any) has been handed to the sink */
    readonly terminated: Promise<void>;
    readonly resolveTerminated: () => void;
}

/**
 * Core's side of a connection. Owns every call on it, keyed by request id.
 */
function unsupportedContentType(
    contentType: string | undefined,
    codecs: CodecRegistry,
): ArriError {
    return new ArriError('UNSUPPORTED_CONTENT_TYPE', {
        message: `"${contentType}" is not a supported content type. Supported content types: ${codecs.contentTypes.join(', ')}`,
    });
}

export class ArriConnection implements Connection {
    private readonly calls = new Map<string, ActiveCall>();
    private _isClosed = false;
    private isGoingAway = false;
    private readonly closeListeners = new Set<ConnectionCloseListener>();
    private closeEvent: ConnectionCloseEvent | undefined;
    readonly data: ConnectionData = {};
    /** What calls on this connection see as `call.connection` */
    private readonly callConnection: CallConnection;

    constructor(
        readonly id: string,
        readonly transport: string,
        private readonly sink: ConnectionSink,
        private readonly context: ConnectionContext,
        /** The kinds the transport carries */
        private readonly supportedKinds: ReadonlySet<RpcKind>,
    ) {
        this.callConnection = Object.freeze({
            id,
            transport,
            data: this.data,
            onClose: (listener: ConnectionCloseListener) =>
                this.onClose(listener),
        });
    }

    get isClosed() {
        return this._isClosed;
    }

    get activeCallCount() {
        return this.calls.size;
    }

    async receive(msg: ClientMessage): Promise<void> {
        if (this._isClosed) return;
        try {
            await this.dispatch(msg);
        } catch (err) {
            // Only reachable through a bug in core. Report it without taking the connection down.
            this.context.reportError(err, {
                source: 'internal',
                connection: this.callConnection,
                transport: this.transport,
            });
            await this.send(ArriError.fromUnknown(err).toMessage(undefined));
        }
    }

    async reportInvalidMessage(details: InvalidMessageDetails): Promise<void> {
        if (this._isClosed) return;
        const err = new ArriError(details.errorCode ?? 'PROTOCOL_ERROR', {
            message: details.description,
        });
        const reqId =
            typeof details.reqId === 'string' && isValidReqId(details.reqId)
                ? details.reqId
                : undefined;
        const call = reqId ? this.calls.get(reqId) : undefined;
        if (call) return this.fail(call, err);
        // no active call: either a malformed INVOCATION (the client is waiting on this id) or a
        // connection-level error
        await this.send(err.toMessage(reqId));
    }

    close(reason?: string): void {
        if (this._isClosed) return;
        this._isClosed = true;
        // most connections close with no calls left (e.g. every HTTP call that isn't split), so the
        // error, and its stack trace, are only made when there's a call to give it to
        if (this.calls.size > 0) {
            const err = new ArriError('CANCELLED', {
                message: reason ?? 'connection closed',
            });
            for (const call of [...this.calls.values()]) {
                void this.terminate(call, undefined, err);
            }
        }
        const event: ConnectionCloseEvent = {
            connectionId: this.id,
            transport: this.transport,
            reason,
        };
        this.closeEvent = event;
        const listeners = [...this.closeListeners];
        this.closeListeners.clear();
        for (const listener of listeners) {
            notifyConnectionCloseListener(
                listener,
                event,
                this.context.reportError,
            );
        }
        this.context.onClose(this, event);
    }

    onClose(listener: ConnectionCloseListener): () => void {
        if (this.closeEvent) {
            const event = this.closeEvent;
            queueMicrotask(() =>
                notifyConnectionCloseListener(
                    listener,
                    event,
                    this.context.reportError,
                ),
            );
            return () => {};
        }
        this.closeListeners.add(listener);
        return () => {
            this.closeListeners.delete(listener);
        };
    }

    /**
     * Tell the client to stop starting calls on this connection. In-flight calls continue.
     */
    async goAway(reason?: string): Promise<void> {
        if (this._isClosed || this.isGoingAway) return;
        this.isGoingAway = true;
        await this.send({ type: 'GOAWAY', reason });
    }

    /**
     * Resolves once every call that is currently in flight has terminated.
     */
    async idle(): Promise<void> {
        await Promise.all([...this.calls.values()].map((c) => c.terminated));
    }

    /**
     * Core-initiated close. Terminates every call and asks the adapter to release the native connection.
     */
    async shutdown(reason?: string): Promise<void> {
        if (this._isClosed) return;
        this.close(reason);
        try {
            await this.sink.close?.(reason);
        } catch {
            // the connection is already gone as far as core is concerned
        }
    }

    private async dispatch(msg: ClientMessage): Promise<void> {
        if (typeof msg.reqId !== 'string' || !isValidReqId(msg.reqId)) {
            await this.send(
                new ArriError('PROTOCOL_ERROR', {
                    message: `"${msg.type}" message has a missing or invalid req-id`,
                }).toMessage(undefined),
            );
            return;
        }
        switch (msg.type) {
            case 'INVOCATION':
                return this.handleInvocation(msg);
            case 'STREAM_START':
                return this.handleStreamStart(msg);
            case 'STREAM_DATA':
                return this.handleStreamData(msg);
            case 'STREAM_END':
                return this.handleStreamEnd(msg);
            case 'CANCEL':
                return this.handleCancel(msg);
            default: {
                msg satisfies never;
                await this.send(
                    new ArriError('PROTOCOL_ERROR', {
                        message: `"${(msg as any).type}" is not a message clients can send`,
                    }).toMessage((msg as any).reqId),
                );
            }
        }
    }

    private async handleInvocation(msg: InvocationMessage) {
        const reject = (err: ArriError) => this.send(err.toMessage(msg.reqId));
        if (this.calls.has(msg.reqId)) {
            // the call already using this id keeps going
            return reject(
                new ArriError('PROTOCOL_ERROR', {
                    message: `req-id "${msg.reqId}" is already in use on this connection`,
                }),
            );
        }
        if (this.isGoingAway || !this.context.isAccepting()) {
            return reject(
                new ArriError('UNAVAILABLE', {
                    message: 'server is not accepting new calls',
                }),
            );
        }
        const callLimit = this.context.maxConcurrentCalls;
        if (callLimit !== null && this.calls.size >= callLimit) {
            return reject(
                new ArriError('RATE_LIMITED', {
                    message: `"${msg.rpcName}" would be call ${this.calls.size + 1} in progress on this connection, more than the maxConcurrentCalls limit of ${callLimit}`,
                    data: { limit: callLimit },
                }),
            );
        }
        const procedure = this.context.getRpc(msg.rpcName);
        const rpc = procedure?.rpc;
        if (!procedure || !rpc) {
            return reject(
                new ArriError('PROCEDURE_NOT_FOUND', {
                    message: `procedure "${msg.rpcName}" not found`,
                }),
            );
        }
        if (!this.supportedKinds.has(rpc.type)) {
            return reject(
                new ArriError(
                    'UNIMPLEMENTED',
                    unsupportedKindError(msg.rpcName, {
                        transport: this.transport,
                        kind: rpc.type,
                        availableTransports: this.context.transportsSupporting(
                            rpc.type,
                        ),
                    }),
                ),
            );
        }
        const requestCodec = this.context.codecs.forContentType(
            msg.contentType,
        );
        if (!requestCodec) {
            return reject(
                unsupportedContentType(msg.contentType, this.context.codecs),
            );
        }
        const outputCodec = this.context.codecs.negotiate(
            msg.accept,
            requestCodec,
        );
        if (!outputCodec) {
            return reject(
                new ArriError('NOT_ACCEPTABLE', {
                    message: `cannot produce any of the accepted content types "${msg.accept}"`,
                }),
            );
        }

        const isInputStream =
            rpc.type === 'in_stream' || rpc.type === 'duplex_stream';

        const abortController = new AbortController();
        let resolveTerminated!: () => void;
        const terminated = new Promise<void>((res) => {
            resolveTerminated = res;
        });
        const call: ActiveCall = {
            reqId: msg.reqId,
            rpc,
            procedure,
            ctx: {
                sendStreamStart: () => this.sendStreamStart(call),
                rpcName: msg.rpcName,
                reqId: msg.reqId,
                connection: this.callConnection,
                clientVersion: msg.clientVersion,
                contentType: requestCodec.contentType,
                responseContentType: outputCodec.contentType,
                headers: msg.headers,
                lastMsgId: msg.lastMsgId,
                signal: abortController.signal,
                meta: { ...rpc.meta },
            },
            abortController,
            requestCodec,
            body: isInputStream ? undefined : msg.body,
            outputCodec,
            input: isInputStream ? new InputStream() : undefined,
            inputState: isInputStream ? 'awaiting_start' : 'none',
            inputCodec: undefined,
            isTerminated: false,
            streamStart: undefined,
            terminated,
            resolveTerminated,
        };
        this.calls.set(call.reqId, call);
        void this.run(call);
    }

    private async handleStreamStart(msg: StreamStartMessage) {
        const call = this.calls.get(msg.reqId);
        // Unknown ids belong to calls that already terminated. The spec says to discard these.
        if (!call) return;
        if (call.inputState !== 'awaiting_start') {
            return this.fail(
                call,
                new ArriError('PROTOCOL_ERROR', {
                    message: `unexpected STREAM_START for "${call.ctx.rpcName}"`,
                }),
            );
        }
        const codec = this.context.codecs.forContentType(msg.contentType);
        if (!codec) {
            return this.fail(
                call,
                unsupportedContentType(msg.contentType, this.context.codecs),
            );
        }
        call.inputCodec = codec;
        call.inputState = 'open';
    }

    private async handleStreamData(msg: StreamDataMessage) {
        const call = this.calls.get(msg.reqId);
        if (!call) return;
        if (call.inputState !== 'open') {
            return this.fail(
                call,
                new ArriError('PROTOCOL_ERROR', {
                    message:
                        call.inputState === 'none'
                            ? `"${call.ctx.rpcName}" does not accept a stream`
                            : `STREAM_DATA must come after STREAM_START and before STREAM_END`,
                }),
            );
        }
        const decoded = decode(
            call.procedure.input,
            call.inputCodec!,
            msg.body,
        );
        if (!decoded.ok) {
            return this.fail(call, invalidInputError(decoded.error));
        }
        const limit = this.context.maxQueuedInputItems;
        if (limit !== null && call.input!.queuedCount >= limit) {
            return this.fail(
                call,
                new ArriError('RATE_LIMITED', {
                    message: `more than ${limit} input items are waiting for "${call.ctx.rpcName}" to read them`,
                }),
            );
        }
        call.input!.push(decoded.value);
    }

    private async handleStreamEnd(msg: StreamEndMessage) {
        const call = this.calls.get(msg.reqId);
        if (!call) return;
        if (call.inputState !== 'open') {
            return this.fail(
                call,
                new ArriError('PROTOCOL_ERROR', {
                    message: `unexpected STREAM_END for "${call.ctx.rpcName}"`,
                }),
            );
        }
        call.inputState = 'ended';
        call.input!.end();
    }

    private async handleCancel(msg: CancelMessage) {
        const call = this.calls.get(msg.reqId);
        if (!call) return;
        await this.terminate(
            call,
            undefined,
            new ArriError('CANCELLED', {
                message: msg.reason ?? 'cancelled by client',
            }),
        );
    }

    /**
     * Runs the call inside its middleware chain and sends its final message. Never rejects.
     *
     * Everything that can fail once the call is accepted (decoding the input, the handler, encoding
     * the output, sending stream items) happens inside the chain, so middleware sees the error. The
     * terminating message is sent after the chain finishes, so middleware can replace it.
     */
    private async run(call: ActiveCall) {
        const { rpc, ctx } = call;
        let output: Uint8Array | undefined;
        let isInnerSettled = false;
        const inner = async () => {
            try {
                const input = call.input ?? this.decodeInput(call);
                switch (rpc.type) {
                    case 'unary':
                    case 'in_stream':
                        output = this.encodeOutput(
                            call,
                            await rpc.handler(input as any, ctx),
                        );
                        return;
                    case 'out_stream':
                    case 'duplex_stream':
                        return await this.streamOutput(
                            call,
                            await rpc.handler(input as any, ctx),
                        );
                    default:
                        rpc satisfies never;
                }
            } finally {
                isInnerSettled = true;
            }
        };
        const result = await runMiddlewareChain(
            call.procedure.middleware,
            ctx,
            inner,
        );
        if (!result.ok && isServerFault(result.error)) {
            this.context.reportError(result.error.cause ?? result.error, {
                source: call.isTerminated ? 'call_after_end' : 'call',
                call: ctx,
                callError: result.error,
                connection: this.callConnection,
                transport: this.transport,
            });
        }
        if (call.isTerminated) return;
        if (!result.ok) {
            const err = result.error;
            const sent = this.context.exposeUnexpectedErrors
                ? exposeCause(err)
                : err;
            // a middleware can fail while the handler is still running (it didn't await next())
            return this.terminate(
                call,
                sent.toMessage(call.reqId),
                isInnerSettled ? undefined : err,
            );
        }
        if (rpc.type === 'unary' || rpc.type === 'in_stream') {
            return this.terminate(call, {
                type: 'OK',
                reqId: call.reqId,
                contentType: call.outputCodec.contentType,
                headers: new ArriHeaders(),
                body: output,
            });
        }
        // an empty stream still opens before it ends
        await this.sendStreamStart(call);
        await this.terminate(call, { type: 'STREAM_END', reqId: call.reqId });
    }

    private decodeInput(call: ActiveCall): unknown {
        const decoded = decode(
            call.procedure.input,
            call.requestCodec,
            call.body,
        );
        if (!decoded.ok) throw invalidInputError(decoded.error);
        return decoded.value;
    }

    private encodeOutput(call: ActiveCall, value: unknown): Uint8Array {
        const body = encode(call.procedure.output, call.outputCodec, value);
        if (!body.ok) throw outputEncodingError(body.error);
        return body.value;
    }

    /**
     * Sends each item as it is produced. Resolves when the handler's stream is done. Throws if an item
     * can't be encoded, the handler's stream throws, or the call is terminated first.
     */
    private async streamOutput(
        call: ActiveCall,
        output: AsyncIterable<unknown> | Iterable<unknown>,
    ) {
        const result = await forEachUntilAborted(
            output,
            call.abortController.signal,
            async (item) => {
                if (call.isTerminated) return false;
                let msgId: string | undefined;
                if (isStreamItem(item)) {
                    msgId = item.msgId;
                    item = item.value;
                    if (msgId !== undefined && !isValidHeaderValue(msgId)) {
                        throw new ArriError('OUTPUT_ENCODING_ERROR', {
                            message: `invalid msgId ${JSON.stringify(msgId)}. It must be a valid header value.`,
                        });
                    }
                }
                const body = this.encodeOutput(call, item);
                await this.sendStreamStart(call);
                if (call.isTerminated) return false;
                const msg: StreamDataMessage = {
                    type: 'STREAM_DATA',
                    reqId: call.reqId,
                    body,
                };
                if (msgId !== undefined) msg.msgId = msgId;
                await this.send(msg);
                return !call.isTerminated;
            },
        );
        if (result !== 'done') {
            throw (
                call.abortController.signal.reason ??
                new ArriError('CANCELLED', { message: 'call was terminated' })
            );
        }
    }

    /**
     * Sends STREAM_START for the server's output stream, once. Every message that follows it awaits
     * the same promise so STREAM_START is always handed to the sink first.
     */
    private sendStreamStart(call: ActiveCall): Promise<void> {
        if (
            call.rpc.type !== 'out_stream' &&
            call.rpc.type !== 'duplex_stream'
        ) {
            return Promise.resolve();
        }
        if (!call.streamStart) {
            if (call.isTerminated) return Promise.resolve();
            call.streamStart = this.send({
                type: 'STREAM_START',
                reqId: call.reqId,
                contentType: call.outputCodec.contentType,
                headers: new ArriHeaders(),
            });
        }
        return call.streamStart;
    }

    /**
     * Terminates a call that is still running: tells the client why and aborts the handler.
     */
    private fail(call: ActiveCall, err: ArriError) {
        return this.terminate(call, err.toMessage(call.reqId), err);
    }

    /**
     * Ends a call. Idempotent: only the first termination sends a message.
     *
     * @param finalMessage the call's terminating message, if the client should be sent one
     * @param abortReason set when the handler may still be running and should stop
     */
    private async terminate(
        call: ActiveCall,
        finalMessage: ServerMessage | undefined,
        abortReason?: ArriError,
    ) {
        if (call.isTerminated) return;
        call.isTerminated = true;
        // the client may reuse the id once it sees the final message
        this.calls.delete(call.reqId);
        if (abortReason) {
            call.abortController.abort(abortReason);
            call.input?.fail(abortReason);
        } else {
            call.input?.end();
        }
        if (finalMessage) await this.send(finalMessage);
        call.resolveTerminated();
    }

    private async send(msg: ServerMessage) {
        if (this._isClosed) return;
        try {
            await this.sink.send(msg);
        } catch (err) {
            this.close(
                `failed to send message: ${err instanceof Error ? err.message : `${err}`}`,
            );
        }
    }
}

/**
 * Runs a close listener without letting it throw into whoever closed the connection.
 */
export function notifyConnectionCloseListener(
    listener: ConnectionCloseListener,
    event: ConnectionCloseEvent,
    reportError: ErrorReporter = defaultErrorReporter,
) {
    const report = (err: unknown) =>
        safelyReport(reportError, err, {
            source: 'close_listener',
            transport: event.transport,
        });
    try {
        const result: unknown = listener(event);
        if (result instanceof Promise) result.catch(report);
    } catch (err) {
        report(err);
    }
}

function decode(
    schema: PreparedSchema | undefined,
    codec: Codec,
    body: Uint8Array | undefined,
): Result<unknown, ValueError[]> {
    if (!schema) return Ok(undefined);
    return codec.decode(schema, body);
}

function encode(
    schema: PreparedSchema | undefined,
    codec: Codec,
    value: unknown,
): Result<Uint8Array, ValueError[]> {
    if (!schema) return Ok(new Uint8Array());
    return codec.encode(schema, value);
}

function invalidInputError(errors: ValueError[]) {
    return new ArriError('INVALID_INPUT', {
        message: errorMessageFromErrors(errors),
        data: errors,
    });
}

function outputEncodingError(errors: ValueError[]) {
    return new ArriError('OUTPUT_ENCODING_ERROR', {
        message: errorMessageFromErrors(errors),
        data: errors,
    });
}

/**
 * Iterates until the iterable is done, `onItem` returns false, or `signal` aborts.
 *
 * Unlike `for await`, an abort is noticed while waiting for the next item, so a generator that is
 * idle (e.g. waiting for the next chat message) doesn't keep a cancelled call alive. The iterator's
 * `return()` is called whenever iteration stops early so `finally` blocks in generators run.
 */
async function forEachUntilAborted<T>(
    iterable: AsyncIterable<T> | Iterable<T>,
    signal: AbortSignal,
    onItem: (item: T) => Promise<boolean>,
): Promise<'done' | 'stopped' | 'aborted'> {
    const iterator: AsyncIterator<T> | Iterator<T> =
        Symbol.asyncIterator in iterable
            ? iterable[Symbol.asyncIterator]()
            : iterable[Symbol.iterator]();
    let removeListener = () => {};
    const aborted = new Promise<'aborted'>((resolve) => {
        if (signal.aborted) return resolve('aborted');
        const listener = () => resolve('aborted');
        signal.addEventListener('abort', listener, { once: true });
        removeListener = () => signal.removeEventListener('abort', listener);
    });
    let result: 'done' | 'stopped' | 'aborted' = 'aborted';
    try {
        while (!signal.aborted) {
            const next = Promise.resolve(iterator.next());
            // if we stop waiting because of an abort, a later rejection must not go unhandled
            next.catch(() => {});
            const item = await Promise.race([next, aborted]);
            if (item === 'aborted') break;
            if (item.done) {
                result = 'done';
                break;
            }
            if (!(await onItem(item.value))) {
                result = 'stopped';
                break;
            }
        }
    } finally {
        removeListener();
        if (result !== 'done') {
            // not awaited: a generator that is mid-await only finishes returning once it resumes
            try {
                Promise.resolve(iterator.return?.()).catch(() => {});
            } catch {
                // a sync iterator's return() threw; nothing left to clean up
            }
        }
    }
    return result;
}
