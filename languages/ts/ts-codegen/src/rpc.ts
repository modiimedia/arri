import { pascalCase, RpcDefinition } from '@arrirpc/codegen-utils';

import { CodegenContext, getJsDocComment, validVarName } from './common';

export type RpcGenerator = (
    def: RpcDefinition,
    context: CodegenContext,
) => string;

export function defineRpcGenerator(fn: RpcGenerator): RpcGenerator {
    return fn;
}

export function tsRpcFromDefinition(
    def: RpcDefinition,
    context: CodegenContext,
): string {
    const customFn = context.rpcGenerators[def.kind];
    if (customFn) return customFn(def, context);
    context.useRpcTypes[def.kind] = true;
    const key = getRpcKey(context);
    const input = def.input
        ? `${context.typePrefix}${pascalCase(validVarName(def.input))}`
        : undefined;
    const output = def.output
        ? `${context.typePrefix}${pascalCase(validVarName(def.output), { normalize: true })}`
        : undefined;
    const inputType = input ?? 'undefined';
    const outputType = output ?? 'undefined';
    const codecFields = [
        `rpcName: ${JSON.stringify(getRpcName(context))},`,
        def.httpPath ? `httpPath: ${JSON.stringify(def.httpPath)},` : '',
        input ? `inputToJsonString: ${input}ToJsonString,` : '',
        output ? `outputFromJsonString: ${output}FromJsonString,` : '',
    ].filter(Boolean);
    const codec = `jsonProcedureCodec<${inputType}, ${outputType}>({
            ${codecFields.join('\n            ')}
        })`;
    const docs = getJsDocComment({
        description: def.description,
        isDeprecated: def.isDeprecated,
    });
    switch (def.kind) {
        case 'unary':
            return `${docs}    ${key}(${input ? `input: ${input}, ` : ''}options?: ArriCallOptions): Promise<${outputType}> {
        return this._ctx.unary(
            ${codec},
            ${input ? 'input' : 'undefined'},
            options,
        );
    }`;
        case 'out_stream':
            return `${docs}    ${key}(${input ? `input: ${input}, ` : ''}options?: ArriOutStreamOptions<${outputType}>): ArriOutputStream<${outputType}> {
        return this._ctx.outStream(
            ${codec},
            ${input ? 'input' : 'undefined'},
            options,
        );
    }`;
        case 'in_stream':
            return `${docs}    ${key}(options?: ArriCallOptions): ArriInputStreamCall<${inputType}, ${outputType}> {
        return this._ctx.inStream(${codec}, options);
    }`;
        case 'duplex_stream':
            return `${docs}    ${key}(options?: ArriDuplexStreamOptions<${outputType}>): ArriDuplexStreamCall<${inputType}, ${outputType}> {
        return this._ctx.duplexStream(${codec}, options);
    }`;
        default:
            def.kind satisfies never;
            console.warn(
                `[ts-codegen] Warning: unsupported procedure kind "${(def as RpcDefinition).kind}". Ignoring ${context.instancePath}.`,
            );
            return '';
    }
}

export function getRpcKey(context: CodegenContext): string {
    const name = context.instancePath.split('.').pop() ?? '';
    return validVarName(name);
}

/**
 * The procedure's full name, as the server knows it
 */
export function getRpcName(context: CodegenContext): string {
    const path = context.instancePath.replace(/^\./, '');
    return context.rpcNamePrefix ? `${context.rpcNamePrefix}.${path}` : path;
}
