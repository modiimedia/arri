import {
    isRpcDefinition,
    isServiceDefinition,
    RpcDefinition,
    Schema,
    ServiceDefinition,
} from '@arrirpc/codegen-utils';

import {
    CodegenContext,
    getCodeComments,
    validDartClassName,
    validDartIdentifier,
} from './_common';

export function dartRpcFromSchema(
    schema: RpcDefinition,
    context: CodegenContext,
): string {
    const functionName = validDartIdentifier(
        getFunctionName(context.instancePath),
    );
    const metadata: Schema['metadata'] = {
        description: schema.description,
        isDeprecated: schema.isDeprecated,
    };
    const inputType = schema.input
        ? `${context.modelPrefix}${validDartClassName(schema.input, context.modelPrefix)}`
        : undefined;
    const outputType = schema.output
        ? `${context.modelPrefix}${validDartClassName(schema.output, context.modelPrefix)}`
        : undefined;
    const codecFields = [
        `rpcName: ${dartString(getRpcName(context))},`,
        schema.httpPath ? `httpPath: ${dartString(schema.httpPath)},` : '',
        inputType ? `inputToJsonString: (input) => input.toJsonString(),` : '',
        outputType ? `outputFromJsonString: ${outputType}.fromJsonString,` : '',
    ].filter(Boolean);
    const codec = `ProcedureCodec<${inputType ?? 'void'}, ${outputType ?? 'void'}>.json(
        ${codecFields.join('\n        ')}
    )`;
    const docs = getCodeComments(metadata);
    const inputParam = inputType ? `${inputType} input, ` : '';
    const inputArg = inputType ? 'input' : 'null';
    switch (schema.kind) {
        case 'unary':
            return `${docs}Future<${outputType ?? 'void'}> ${functionName}(${inputParam}{
        Map<String, String>? headers,
        Duration? timeout = ArriClientContext.useClientTimeout,
        Future<void>? abortTrigger,
        String? transport,
    }) {
        return _ctx.unary(
            ${codec},
            ${inputArg},
            headers: headers,
            timeout: timeout,
            abortTrigger: abortTrigger,
            transport: transport,
        );
    }`;
        case 'out_stream':
            return `${docs}ArriOutputStream<${outputType ?? 'void'}> ${functionName}(${inputParam}{
        Map<String, String>? headers,
        Future<void>? abortTrigger,
        String? transport,
        String? lastMsgId,
        bool? autoReconnect,
        void Function()? onOpen,
    }) {
        return _ctx.outStream(
            ${codec},
            ${inputArg},
            headers: headers,
            abortTrigger: abortTrigger,
            transport: transport,
            lastMsgId: lastMsgId,
            autoReconnect: autoReconnect,
            onOpen: onOpen,
        );
    }`;
        case 'in_stream':
            return `${docs}ArriInputStreamCall<${inputType ?? 'void'}, ${outputType ?? 'void'}> ${functionName}({
        Map<String, String>? headers,
        Duration? timeout = ArriClientContext.useClientTimeout,
        Future<void>? abortTrigger,
        String? transport,
    }) {
        return _ctx.inStream(
            ${codec},
            headers: headers,
            timeout: timeout,
            abortTrigger: abortTrigger,
            transport: transport,
        );
    }`;
        case 'duplex_stream':
            return `${docs}ArriDuplexStreamCall<${inputType ?? 'void'}, ${outputType ?? 'void'}> ${functionName}({
        Map<String, String>? headers,
        Future<void>? abortTrigger,
        String? transport,
        void Function()? onOpen,
    }) {
        return _ctx.duplexStream(
            ${codec},
            headers: headers,
            abortTrigger: abortTrigger,
            transport: transport,
            onOpen: onOpen,
        );
    }`;
        default:
            schema.kind satisfies never;
            console.warn(
                `[WARNING] unsupported procedure kind "${(schema as RpcDefinition).kind}". Skipping ${context.instancePath}.`,
            );
            return '';
    }
}

function getFunctionName(instancePath: string) {
    const parts = instancePath.split('.');
    return parts.pop() ?? '';
}

/**
 * The procedure's full name, as the server knows it
 */
export function getRpcName(context: CodegenContext): string {
    return context.rpcNamePrefix
        ? `${context.rpcNamePrefix}.${context.instancePath}`
        : context.instancePath;
}

/**
 * A Dart string literal
 */
export function dartString(input: string): string {
    return JSON.stringify(input).replace(/\$/g, '\\$');
}

/**
 * A Dart literal for a JSON value. Maps and lists are untyped so that the expected type decides.
 */
export function dartLiteralFromJson(input: unknown, indent = ''): string {
    if (input === null || input === undefined) return 'null';
    if (typeof input === 'string') return dartString(input);
    if (typeof input === 'number' || typeof input === 'boolean') {
        return JSON.stringify(input);
    }
    const inner = `${indent}  `;
    if (Array.isArray(input)) {
        if (input.length === 0) return '[]';
        return `[\n${input.map((item) => `${inner}${dartLiteralFromJson(item, inner)},`).join('\n')}\n${indent}]`;
    }
    const entries = Object.entries(input as Record<string, unknown>);
    if (entries.length === 0) return '{}';
    return `{\n${entries.map(([key, value]) => `${inner}${dartString(key)}: ${dartLiteralFromJson(value, inner)},`).join('\n')}\n${indent}}`;
}

export function dartServiceFromSchema(
    schema: ServiceDefinition,
    context: CodegenContext,
): string {
    const rpcParts: string[] = [];
    const subServices: { key: string; name: string }[] = [];
    const subServiceParts: string[] = [];
    const serviceName = getServiceName(
        context.instancePath,
        context.clientName,
    );
    for (const key of Object.keys(schema)) {
        const subSchema = schema[key];
        if (isServiceDefinition(subSchema)) {
            const subSchemaResult = dartServiceFromSchema(subSchema, {
                ...context,
                instancePath: `${context.instancePath}.${key}`,
                schemaPath: `${context.schemaPath}.${key}`,
            });
            if (subSchemaResult) {
                subServiceParts.push(subSchemaResult);
                subServices.push({
                    key: validDartIdentifier(key),
                    name: getServiceName(
                        `${context.instancePath}.${key}`,
                        context.clientName,
                    ),
                });
            }
            continue;
        }
        if (isRpcDefinition(subSchema)) {
            const subSchemaResult = dartRpcFromSchema(subSchema, {
                ...context,
                instancePath: `${context.instancePath}.${key}`,
                schemaPath: `${context.schemaPath}.${key}`,
            });
            if (subSchemaResult) {
                rpcParts.push(subSchemaResult);
            }
            continue;
        }
        console.warn(
            `Unknown schema in procedures at "${context.instancePath}".`,
        );
    }
    return `class ${serviceName} {
  final ArriClientContext _ctx;
  ${serviceName}(this._ctx);

  ${rpcParts.join('\n\n')}

  ${subServiceGetters(subServices)}
}
${subServiceParts.join('\n\n')}`;
}

export function subServiceGetters(
    subServices: { key: string; name: string }[],
): string {
    return subServices
        .map(
            (service) =>
                `late final ${service.name} ${service.key} = ${service.name}(_ctx);`,
        )
        .join('\n\n');
}

export function getServiceName(instancePath: string, clientName: string) {
    return validDartClassName(
        `${clientName}_${instancePath.split('.').join('_')}_Service`,
        '',
    );
}
