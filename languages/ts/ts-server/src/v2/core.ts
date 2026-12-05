import {
    ArriErrorPayload,
    ArriHeaders,
    ClientMessage,
    Err,
    InvocationMessage,
    Ok,
    Result,
} from '@arrirpc/core';
import {
    a,
    ASchema,
    errorMessageFromErrors,
    ValueError,
} from '@arrirpc/schema';

import { RpcCall } from './context';
import { ArriError, defineError } from './errors';
import { Middleware } from './middleware';
import { MessageReceiver } from './receiver';
import { Rpc } from './rpc';
import { TransportAdapter } from './transport';
import { textDecoder, textEncoder } from './utils';

export class ArriApp {
    private procedures: Map<string, Rpc<any, any>> = new Map();
    private middlewares: Middleware[] = [];
    private transports: Map<string, TransportAdapter> = new Map();
    private writeStreams: Map<string, AsyncIterable<any> | Iterable<any>> =
        new Map();
    private readStreams: Map<string, AsyncIterable<any> | Iterable<any>> =
        new Map();

    use(middleware: Middleware): void;
    use(transport: TransportAdapter): void;
    use(input: Middleware | TransportAdapter) {
        if (input instanceof TransportAdapter) {
            input.init(
                new AppMessageReceiver(input.name, (transportId, msg) =>
                    Promise.resolve(this.receive(transportId, msg)),
                ),
            );
            this.transports.set(input.name, input);
            return;
        }
        if (typeof input === 'function') {
            this.middlewares.push(input as any);
            return;
        }
        // todo
    }

    private parseBody(
        schema: ASchema<any> | undefined,
        contentType: string | undefined,
        body: Uint8Array | undefined,
    ): Result<any, ValueError[]> {
        if (typeof schema !== 'undefined') {
            switch (contentType) {
                case 'application/json':
                case undefined: {
                    const textBody =
                        typeof body !== 'undefined'
                            ? textDecoder.decode(body)
                            : undefined;
                    const result = a.parse(schema, textBody);
                    return result;
                }
                default: {
                    return Err([
                        {
                            instancePath: '',
                            schemaPath: '',
                            message: `Unsupported content type: ${contentType}`,
                        },
                    ]);
                }
            }
        }
        return Ok(undefined);
    }

    private serializeBody(
        schema: ASchema<any> | undefined,
        contentType: string | undefined,
        content: any,
    ): Result<Uint8Array, ValueError[]> {
        if (typeof schema !== 'undefined') {
            switch (contentType) {
                case 'application/json':
                case undefined: {
                    const result = a.serialize(schema, content);
                    const mappedResult = result.map((val) =>
                        textEncoder.encode(val),
                    );
                    return mappedResult;
                }
                default:
                    return Err([
                        {
                            message: `unsupported content type "${contentType}"`,
                            instancePath: '',
                        },
                    ]);
            }
        }
        return Ok(new Uint8Array());
    }

    private serializeError(
        contentType: string | undefined,
        error: ArriErrorPayload,
    ): Uint8Array {
        switch (contentType) {
            case 'application/json':
            case undefined:
                return textEncoder.encode(JSON.stringify(error));
            default: {
                const err: ArriErrorPayload = {
                    code: 'UNSUPPORTED_CONTENT_TYPE',
                    message: `"${contentType}" is not a supported content type`,
                    trace: new Error().stack?.split('\n'),
                };
                return textEncoder.encode(JSON.stringify(err));
            }
        }
    }

    private async handleInvocation(
        transport: TransportAdapter,
        msg: InvocationMessage,
    ) {
        const abortController = new AbortController();
        const call: RpcCall = {
            transport: transport.name,
            rpcName: msg.rpcName,
            clientVersion: msg.clientVersion,
            headers: msg.headers,
            signal: abortController.signal,
            contentType: msg.contentType ?? 'application/json',
            accept: msg.accept,
            meta: {},
        };
        const rpc = this.procedures.get(msg.rpcName);
        if (!rpc) {
            const errorPayload: ArriErrorPayload = {
                code: 'PROCEDURE_NOT_FOUND',
                message: 'procedure not found',
                trace: new Error().stack?.split('\n'),
            };
            await transport.send({
                type: 'ERROR',
                reqId: msg.reqId,
                headers: new ArriHeaders(),
                body: textEncoder.encode(JSON.stringify(errorPayload)),
            });
            return;
        }
        call.meta = rpc.meta ?? {};
        switch (rpc.type) {
            case 'unary': {
                const input = this.parseBody(
                    rpc.input,
                    msg.contentType,
                    msg.body,
                );
                if (!input.ok) {
                    const errorBody: ArriErrorPayload = {
                        code: 'INVALID_INPUT',
                        type: 'invalid_input',
                        data: input.error,
                        message: errorMessageFromErrors(input.error),
                    };
                    await transport.send({
                        type: 'ERROR',
                        reqId: msg.reqId,
                        headers: new ArriHeaders(),
                        body: textEncoder.encode(JSON.stringify(errorBody)),
                    });
                    return;
                }
                const output = await rpc.handler(input.value, call);
                const payload = this.serializeBody(
                    rpc.output,
                    call.contentType,
                    output,
                );

                switch (payload.ok) {
                    case true:
                        await transport.send({
                            type: 'OK',
                            reqId: msg.reqId,
                            contentType: call.contentType,
                            headers: new ArriHeaders(),
                            body: payload.value,
                        });
                        return;
                    case false: {
                        const errorBody = this.serializeError(
                            call.contentType,
                            {
                                code: 'INVALID_RESPONSE',
                                type: 'invalid_response',
                                data: payload.error,
                                message: errorMessageFromErrors(payload.error),
                            },
                        );
                        await transport.send({
                            type: 'ERROR',
                            reqId: msg.reqId,
                            contentType: call.contentType,
                            headers: new ArriHeaders(),
                            body: errorBody,
                        });
                        return;
                    }
                    default:
                        payload satisfies never;
                        return;
                }
            }
            case 'in_stream': {
                break;
            }
            case 'out_stream': {
                const input = this.parseBody(
                    rpc.input,
                    msg.contentType,
                    msg.body,
                );
                if (!input.ok) {
                    const errorBody: ArriErrorPayload = {
                        code: 'INVALID_INPUT',
                        type: 'invalid_input',
                        data: input.error,
                        message: errorMessageFromErrors(input.error),
                    };
                    await transport.send({
                        type: 'ERROR',
                        reqId: msg.reqId,
                        contentType: call.contentType,
                        headers: new ArriHeaders(),
                        body: textEncoder.encode(JSON.stringify(errorBody)),
                    });
                    return;
                }
                const output = await rpc.handler(input.value, call);
                await transport.send({
                    type: 'STREAM_START',
                    contentType: msg.contentType,
                    headers: new ArriHeaders(),
                    reqId: msg.reqId,
                });
                for await (const item of output) {
                    const serializeResult = this.serializeBody(
                        rpc.output,
                        msg.contentType,
                        item,
                    );
                    if (!serializeResult.ok) {
                        const error = defineError('OUTPUT_ENCODING_ERROR', {
                            data: serializeResult.error,
                            message: errorMessageFromErrors(
                                serializeResult.error,
                            ),
                        });
                        await transport.send(
                            error.toMessage({
                                reqId: msg.reqId,
                                contentType: msg.contentType,
                            }),
                        );
                        return;
                    }
                    await transport.send({
                        type: 'STREAM_DATA',
                        reqId: msg.reqId,
                        body: serializeResult.value,
                    });
                }
                await transport.send({
                    type: 'STREAM_END',
                    reqId: msg.reqId,
                    reason: undefined,
                });
                break;
            }
            case 'duplex_stream': {
                break;
            }
            default:
                rpc satisfies never;
        }
    }

    private async receive(transportId: string, msg: ClientMessage) {
        const transport = this.transports.get(transportId);
        if (!transport) return; // handle this somehow
        try {
            switch (msg.type) {
                case 'INVOCATION': {
                    await this.handleInvocation(transport, msg);
                    return;
                }
                case 'STREAM_START': {
                    break;
                }
                case 'STREAM_DATA': {
                    break;
                }
                case 'STREAM_END': {
                    break;
                }
                case 'CANCEL': {
                    break;
                }
                default: {
                    msg satisfies never;
                }
            }
        } catch (err) {
            let finalErr: ArriError;
            if (err instanceof ArriError) {
                finalErr = err;
            } else {
                finalErr = ArriError.fromUnknown(err);
            }
            await transport.send(
                finalErr.toMessage({
                    reqId: msg.reqId,
                    contentType: 'application/json',
                }),
            );
        }
    }

    rpc<TIn, TOut>(name: string, rpc: Rpc<TIn, TOut>) {
        this.procedures.set(name, rpc);
    }

    async start() {
        for (const transport of this.transports.values()) {
            await transport.start();
        }
    }

    async stop() {
        for (const transport of this.transports.values()) {
            await transport.stop();
        }
    }
}

class AppMessageReceiver implements MessageReceiver {
    constructor(
        readonly transportId: string,
        readonly receiveFn: (transportId: string, msg: ClientMessage) => void,
    ) {}
    receive(msg: ClientMessage): void {
        this.receiveFn(this.transportId, msg);
    }
}
