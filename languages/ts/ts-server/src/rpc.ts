import { ASchema, InferSubType } from '@arrirpc/schema';

import { RpcCall, RpcMeta, RpcStreamingCall } from './context';
import { StreamOutput } from './stream_item';
import { MaybePromise } from './utils';

export type Rpc<TIn, TOut> =
    | UnaryRpc<TIn, TOut>
    | InStreamRpc<TIn, TOut>
    | OutStreamRpc<TIn, TOut>
    | DuplexStreamRpc<TIn, TOut>;

export interface RpcBase<TIn, TOut> {
    meta?: RpcMeta;
    tags?: string[];
    description?: string;
    isDeprecated?: boolean;
    deprecatedNote?: string;
    deprecatedSince?: string;
    input: ASchema<TIn> | undefined;
    output: ASchema<TOut> | undefined;
}

export interface UnaryRpc<TIn, TOut> extends RpcBase<TIn, TOut> {
    type: 'unary';
    handler: RpcHandlerUnary<TIn, TOut>;
}

export interface InStreamRpc<TIn, TOut> extends RpcBase<TIn, TOut> {
    type: 'in_stream';
    handler: RpcHandlerInStream<TIn, TOut>;
}

export interface OutStreamRpc<TIn, TOut> extends RpcBase<TIn, TOut> {
    type: 'out_stream';
    handler: RpcHandlerOutStream<TIn, TOut>;
}

export interface DuplexStreamRpc<TIn, TOut> extends RpcBase<TIn, TOut> {
    type: 'duplex_stream';
    handler: RpcHandlerDuplexStream<TIn, TOut>;
}

export type RpcHandlerUnary<TIn, TOut> = (
    input: TIn,
    call: RpcCall,
) => MaybePromise<TOut>;

export type RpcHandlerInStream<TIn, TOut> = (
    input: AsyncIterable<TIn>,
    call: RpcCall,
) => MaybePromise<TOut>;

export type RpcHandlerOutStream<TIn, TOut> = (
    input: TIn,
    call: RpcStreamingCall,
) => MaybePromise<
    AsyncIterable<StreamOutput<TOut>> | Iterable<StreamOutput<TOut>>
>;

export type RpcHandlerDuplexStream<TIn, TOut> = (
    input: AsyncIterable<TIn>,
    call: RpcStreamingCall,
) => MaybePromise<
    AsyncIterable<StreamOutput<TOut>> | Iterable<StreamOutput<TOut>>
>;

type RpcBuilder<TIn, TOut, TType extends Rpc<TIn, TOut>['type']> = Omit<
    InferSubType<Rpc<TIn, TOut>, 'type', TType>,
    'type'
>;

export function defineRpc<TIn, TOut>(
    input: RpcBuilder<TIn, TOut, 'unary'>,
): UnaryRpc<TIn, TOut> {
    return { type: 'unary', ...input };
}

export function defineInStreamRpc<TIn, TOut>(
    input: RpcBuilder<TIn, TOut, 'in_stream'>,
): InStreamRpc<TIn, TOut> {
    return { type: 'in_stream', ...input };
}

export function defineOutStreamRpc<TIn, TOut>(
    input: RpcBuilder<TIn, TOut, 'out_stream'>,
): OutStreamRpc<TIn, TOut> {
    return { type: 'out_stream', ...input };
}

export function defineDuplexStreamRpc<TIn, TOut>(
    input: RpcBuilder<TIn, TOut, 'duplex_stream'>,
): DuplexStreamRpc<TIn, TOut> {
    return { type: 'duplex_stream', ...input };
}
