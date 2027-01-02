import {
    isRpcDefinition,
    isServiceDefinition,
    pascalCase,
    type RpcDefinition,
    type ServiceDefinition,
} from '@arrirpc/codegen-utils';

import {
    type CodegenContext,
    getCodeComment,
    indentTail,
    kotlinClassName,
    kotlinIdentifier,
} from './_common';

/**
 * The name of the property generated clients and services keep their `ArriClientContext` in.
 * Prefixed so it can't collide with a procedure or service name.
 */
export const CONTEXT_PROPERTY = '__context';

export function kotlinProcedureFromSchema(
    schema: RpcDefinition,
    context: CodegenContext,
): string {
    const name = getProcedureName(context);
    const input = schema.input
        ? kotlinClassName(`${context.typePrefix}_${schema.input}`)
        : undefined;
    const output = schema.output
        ? kotlinClassName(`${context.typePrefix}_${schema.output}`)
        : undefined;
    const inputType = input ?? 'Unit';
    const outputType = output ?? 'Unit';
    const codeComment = getCodeComment(
        {
            description: schema.description,
            isDeprecated: schema.isDeprecated,
        },
        '',
        'method',
    );
    const codecFields = [
        `rpcName = ${kotlinString(getRpcName(context))},`,
        `httpPath = ${schema.httpPath ? kotlinString(schema.httpPath) : 'null'},`,
        input
            ? `encodeInput = { it.toJson().encodeToByteArray() },`
            : `encodeInput = { null },`,
        output
            ? `decodeOutput = { ${output}.fromJson(it?.decodeToString() ?: "") },`
            : `decodeOutput = {},`,
    ];
    const codec = `ProcedureCodec<${inputType}, ${outputType}>(
        ${codecFields.join('\n        ')}
    )`;
    const ctx = CONTEXT_PROPERTY;
    const headersParam = `headers: Map<String, String> = emptyMap(),`;
    const timeoutParam = `timeout: Duration? = ${ctx}.config.timeout,`;
    const transportParam = `transport: String? = ${ctx}.config.transport,`;
    const onOpenParam = `onOpen: (() -> Unit)? = null,`;
    switch (schema.kind) {
        case 'unary':
            return `${codeComment}suspend fun ${name}(
    ${input ? `input: ${input},\n    ` : ''}${headersParam}
    ${timeoutParam}
    ${transportParam}
): ${outputType} = ${ctx}.unary(
    ${codec},
    ${input ? 'input' : 'Unit'},
    headers = headers,
    timeout = timeout,
    transport = transport,
)`;
        case 'out_stream':
            return `${codeComment}fun ${name}(
    ${input ? `input: ${input},\n    ` : ''}${headersParam}
    ${transportParam}
    lastMsgId: String? = null,
    autoReconnect: Boolean = ${ctx}.config.autoReconnect,
    ${onOpenParam}
): OutputStream<${outputType}> = ${ctx}.outStream(
    ${codec},
    ${input ? 'input' : 'Unit'},
    headers = headers,
    transport = transport,
    lastMsgId = lastMsgId,
    autoReconnect = autoReconnect,
    onOpen = onOpen,
)`;
        case 'in_stream':
            return `${codeComment}suspend fun ${name}(
    input: Flow<${inputType}>,
    ${headersParam}
    ${timeoutParam}
    ${transportParam}
): ${outputType} = ${ctx}.inStream(
    ${codec},
    input,
    headers = headers,
    timeout = timeout,
    transport = transport,
)`;
        case 'duplex_stream':
            return `${codeComment}fun ${name}(
    input: Flow<${inputType}>,
    ${headersParam}
    ${transportParam}
    ${onOpenParam}
): OutputStream<${outputType}> = ${ctx}.duplexStream(
    ${codec},
    input,
    headers = headers,
    transport = transport,
    onOpen = onOpen,
)`;
        default:
            schema.kind satisfies never;
            console.warn(
                `[codegen-kotlin] Unknown procedure kind "${(schema as RpcDefinition).kind}". Skipping "${context.instancePath}".`,
            );
            return '';
    }
}

export interface KotlinService {
    name: string;
    content: string;
}

export function kotlinServiceFromSchema(
    schema: ServiceDefinition,
    context: CodegenContext,
): KotlinService {
    const name = getServiceName(context);
    const procedureParts: string[] = [];
    const subServiceParts: string[] = [];
    for (const key of Object.keys(schema)) {
        const kotlinKey = kotlinIdentifier(key);
        const subSchema = schema[key];
        if (isServiceDefinition(subSchema)) {
            const subService = kotlinServiceFromSchema(subSchema, {
                ...context,
                instancePath: `${context.instancePath}.${key}`,
            });
            procedureParts.push(
                kotlinSubServiceField(kotlinKey, subService.name),
            );
            if (subService.content) {
                subServiceParts.push(subService.content);
            }
            continue;
        }
        if (isRpcDefinition(subSchema)) {
            const procedure = kotlinProcedureFromSchema(subSchema, {
                ...context,
                instancePath: `${context.instancePath}.${key}`,
            });
            if (procedure.length > 0) {
                procedureParts.push(procedure);
            }
            continue;
        }
    }
    return {
        name,
        content: `class ${name} internal constructor(private val ${CONTEXT_PROPERTY}: ArriClientContext) {
    ${indentTail(procedureParts.join('\n\n'), 4)}
}${subServiceParts.length ? `\n\n${subServiceParts.join('\n\n')}` : ''}`,
    };
}

export function kotlinSubServiceField(
    key: string,
    serviceName: string,
): string {
    return `val ${key}: ${serviceName} = ${serviceName}(${CONTEXT_PROPERTY})`;
}

export function getProcedureName(context: CodegenContext): string {
    const name = context.instancePath.split('.').pop() ?? '';
    return kotlinIdentifier(name);
}

/**
 * The procedure's full name, as the server knows it
 */
export function getRpcName(context: CodegenContext): string {
    return context.rpcNamePrefix
        ? `${context.rpcNamePrefix}.${context.instancePath}`
        : context.instancePath;
}

export function getServiceName(context: CodegenContext): string {
    const name = pascalCase(context.instancePath.split('.').join('_'));
    return `${context.clientName}${name}Service`;
}

/**
 * A Kotlin string literal. JSON string escapes are valid Kotlin escapes, except that `$` starts a
 * template in Kotlin.
 */
export function kotlinString(value: string): string {
    return JSON.stringify(value).replace(/\$/g, '\\$');
}
