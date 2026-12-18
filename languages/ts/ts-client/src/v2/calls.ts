import { ArriHeaders } from '@arrirpc/core';

import {
    CallRequest,
    CallResponse,
    DispatchedCall,
    RpcDispatcher,
    RpcKind,
} from './dispatcher';
import { ArriClientError } from './errors';

/**
 * How a generated client encodes one procedure's input and decodes its output
 */
export interface ProcedureCodec<TIn, TOut> {
    rpcName: string;
    /** Returns `undefined` for procedures without an input */
    encodeInput(input: TIn): Uint8Array | undefined;
    /** `body` is `undefined` for procedures without an output */
    decodeOutput(body: Uint8Array | undefined): TOut;
    contentType?: string;
}

export interface CallOptions {
    headers?: ArriHeaders | Record<string, string>;
    signal?: AbortSignal;
    clientVersion?: string;
}

export interface OutStreamOptions extends CallOptions {
    /** Resume a stream after this item */
    lastMsgId?: string;
}

function request(
    kind: RpcKind,
    codec: ProcedureCodec<any, any>,
    options: OutStreamOptions | undefined,
    body?: Uint8Array,
): CallRequest {
    return {
        rpcName: codec.rpcName,
        kind,
        body,
        contentType: codec.contentType,
        headers:
            options?.headers instanceof ArriHeaders
                ? options.headers
                : new ArriHeaders(options?.headers),
        clientVersion: options?.clientVersion,
        lastMsgId: options?.lastMsgId,
        signal: options?.signal,
    };
}

function decode<TOut>(
    codec: ProcedureCodec<any, TOut>,
    body: Uint8Array | undefined,
): TOut {
    try {
        return codec.decodeOutput(body);
    } catch (err) {
        throw new ArriClientError('INVALID_RESPONSE', {
            message: `could not decode the output of "${codec.rpcName}": ${err instanceof Error ? err.message : err}`,
            cause: err,
        });
    }
}

/**
 * Resolves with the call's OK body
 */
async function result(call: DispatchedCall): Promise<Uint8Array | undefined> {
    for await (const msg of call.responses) {
        if (msg.type === 'OK') return msg.body;
    }
    throw new ArriClientError('INVALID_RESPONSE', {
        message: 'the call ended without a result',
    });
}

export async function callUnary<TIn, TOut>(
    dispatcher: RpcDispatcher,
    codec: ProcedureCodec<TIn, TOut>,
    input: TIn,
    options?: CallOptions,
): Promise<TOut> {
    const call = dispatcher.dispatch(
        request('unary', codec, options, codec.encodeInput(input)),
    );
    return decode(codec, await result(call));
}

/**
 * A stream of outputs. Iterate it once. Breaking out of the loop cancels the call.
 */
export interface OutputStream<TOut> extends AsyncIterable<TOut> {
    /** The id of the last item received. Pass it as `lastMsgId` to resume. */
    readonly lastMsgId: string | undefined;
    cancel(reason?: string): void;
}

function outputStream<TOut>(
    codec: ProcedureCodec<any, TOut>,
    call: DispatchedCall,
): OutputStream<TOut> {
    let lastMsgId: string | undefined;
    return {
        get lastMsgId() {
            return lastMsgId;
        },
        cancel: (reason) => call.cancel(reason),
        async *[Symbol.asyncIterator]() {
            for await (const msg of call.responses) {
                if (msg.type !== 'STREAM_DATA') continue;
                if (msg.msgId !== undefined) lastMsgId = msg.msgId;
                yield decode(codec, msg.body);
            }
        },
    };
}

export function callOutStream<TIn, TOut>(
    dispatcher: RpcDispatcher,
    codec: ProcedureCodec<TIn, TOut>,
    input: TIn,
    options?: OutStreamOptions,
): OutputStream<TOut> {
    const call = dispatcher.dispatch(
        request('out_stream', codec, options, codec.encodeInput(input)),
    );
    return outputStream(codec, call);
}

/**
 * A call that takes a stream of inputs and returns one output
 */
export interface InputStreamCall<TIn, TOut> {
    /** Resolves once the item has been handed to the transport */
    send(item: TIn): Promise<void>;
    /** Finish the input and wait for the result */
    end(): Promise<TOut>;
    /** The output. The server may respond before the input is finished. */
    readonly result: Promise<TOut>;
    cancel(reason?: string): void;
}

export function callInStream<TIn, TOut>(
    dispatcher: RpcDispatcher,
    codec: ProcedureCodec<TIn, TOut>,
    options?: CallOptions,
): InputStreamCall<TIn, TOut> {
    const call = dispatcher.dispatch(request('in_stream', codec, options));
    const output = result(call).then((body) => decode(codec, body));
    // the caller may only look at end(); don't report a failure twice
    output.catch(() => {});
    return {
        send: (item) => call.send(encodeItem(codec, item)),
        end: async () => {
            try {
                await call.end();
            } catch (err) {
                // If the server already responded (e.g. it stopped reading input early), that response
                // is the answer. Otherwise report why the input couldn't be finished.
                return Promise.race([output, Promise.reject(err)]);
            }
            return output;
        },
        result: output,
        cancel: (reason) => call.cancel(reason),
    };
}

/**
 * A call with a stream of inputs and a stream of outputs. Iterate it for the outputs.
 */
export interface DuplexStreamCall<TIn, TOut> extends OutputStream<TOut> {
    send(item: TIn): Promise<void>;
    /** Finish the input. Outputs may keep arriving. */
    end(): Promise<void>;
}

export function callDuplexStream<TIn, TOut>(
    dispatcher: RpcDispatcher,
    codec: ProcedureCodec<TIn, TOut>,
    options?: CallOptions,
): DuplexStreamCall<TIn, TOut> {
    const call = dispatcher.dispatch(request('duplex_stream', codec, options));
    const output = outputStream(codec, call);
    return {
        get lastMsgId() {
            return output.lastMsgId;
        },
        cancel: output.cancel,
        [Symbol.asyncIterator]: () => output[Symbol.asyncIterator](),
        send: (item) => call.send(encodeItem(codec, item)),
        end: () => call.end(),
    };
}

function encodeItem<TIn>(codec: ProcedureCodec<TIn, any>, item: TIn) {
    return codec.encodeInput(item) ?? new Uint8Array();
}

export type { CallResponse };
