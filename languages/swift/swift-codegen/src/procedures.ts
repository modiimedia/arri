import {
    isRpcDefinition,
    isServiceDefinition,
    RpcDefinition,
    ServiceDefinition,
} from '@arrirpc/codegen-utils';

import {
    codeComments,
    GeneratorContext,
    validSwiftKey,
    validTypeName,
} from './_common';

export interface ServiceOptions {
    /**
     * Prepended to a procedure's path in the generated client to get its full name. Set when the
     * client is generated for a `rootService`.
     */
    rpcNamePrefix?: string;
    /**
     * The app definition's `transports` as a Swift expression. Only used by the root service.
     */
    transportsExpression: string;
}

export function swiftProcedureFromSchema(
    schema: RpcDefinition,
    context: GeneratorContext,
    options: ServiceOptions,
): string {
    const key = getRpcName(context.instancePath);
    const rpcName = getFullRpcName(context.instancePath, options.rpcNamePrefix);
    const comments = codeComments(
        {
            metadata: {
                description: schema.description,
                isDeprecated: schema.isDeprecated,
            },
        },
        '    ',
    );
    const input = schema.input
        ? `${context.typePrefix}${validTypeName(schema.input)}`
        : undefined;
    const output = schema.output
        ? `${context.typePrefix}${validTypeName(schema.output)}`
        : undefined;
    const inputType = input ?? 'EmptyArriModel';
    const outputType = output ?? 'EmptyArriModel';
    const procedure = `ArriProcedure(rpcName: ${JSON.stringify(rpcName)}${schema.httpPath ? `, httpPath: ${JSON.stringify(schema.httpPath)}` : ''})`;
    switch (schema.kind) {
        case 'unary':
            if (!output) {
                return `${comments}    public func ${key}(${input ? `_ input: ${input}, ` : ''}options: ArriCallOptions = ArriCallOptions()) async throws {
        let _: EmptyArriModel = try await self._ctx.unary(
            ${procedure},
            input: ${input ? 'input' : 'EmptyArriModel()'},
            options: options
        )
    }`;
            }
            return `${comments}    public func ${key}(${input ? `_ input: ${input}, ` : ''}options: ArriCallOptions = ArriCallOptions()) async throws -> ${output} {
        return try await self._ctx.unary(
            ${procedure},
            input: ${input ? 'input' : 'EmptyArriModel()'},
            options: options
        )
    }`;
        case 'out_stream':
            return `${comments}    public func ${key}(${input ? `_ input: ${input}, ` : ''}options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<${outputType}> {
        return self._ctx.outStream(
            ${procedure},
            input: ${input ? 'input' : 'EmptyArriModel()'},
            options: options
        )
    }`;
        case 'in_stream':
            return `${comments}    public func ${key}(options: ArriCallOptions = ArriCallOptions()) -> ArriInputStreamCall<${inputType}, ${outputType}> {
        return self._ctx.inStream(
            ${procedure},
            options: options
        )
    }`;
        case 'duplex_stream':
            return `${comments}    public func ${key}(options: ArriDuplexStreamOptions = ArriDuplexStreamOptions()) -> ArriDuplexStreamCall<${inputType}, ${outputType}> {
        return self._ctx.duplexStream(
            ${procedure},
            options: options
        )
    }`;
        default:
            schema.kind satisfies never;
            console.warn(
                `[swift-codegen] Unsupported procedure kind "${(schema as RpcDefinition).kind}". Ignoring ${context.instancePath}.`,
            );
            return '';
    }
}

export function getRpcName(instancePath: string) {
    const part = instancePath.split('.').pop();
    if (!part) {
        throw new Error(`Error determining procedure name at ${instancePath}`);
    }
    return validSwiftKey(part);
}

/**
 * The procedure's full name, as the server knows it
 */
export function getFullRpcName(instancePath: string, prefix?: string) {
    const path = instancePath.replace(/^\./, '');
    return prefix ? `${prefix}.${path}` : path;
}

export function swiftServiceFromSchema(
    schema: ServiceDefinition,
    context: GeneratorContext,
    options: ServiceOptions,
): string {
    const isRoot = context.instancePath.length === 0;
    const serviceName = getServiceName(
        context.instancePath,
        context.clientName,
    );
    const services: { key: string; typeName: string }[] = [];
    const procedureParts: string[] = [];
    const subContent: string[] = [];
    for (const key of Object.keys(schema)) {
        const subSchema = schema[key];
        const subContext: GeneratorContext = {
            clientVersion: context.clientVersion,
            clientName: context.clientName,
            typePrefix: context.typePrefix,
            instancePath: `${context.instancePath}.${key}`,
            schemaPath: `${context.schemaPath}.${key}`,
            generatedTypes: context.generatedTypes,
            containsRequiredRef: context.containsRequiredRef,
        };
        if (isRpcDefinition(subSchema)) {
            const rpc = swiftProcedureFromSchema(
                subSchema,
                subContext,
                options,
            );
            if (rpc) {
                procedureParts.push(rpc);
            }
            continue;
        }
        if (isServiceDefinition(subSchema)) {
            const subService = swiftServiceFromSchema(
                subSchema,
                subContext,
                options,
            );
            if (subService) {
                services.push({
                    key: validSwiftKey(key),
                    typeName: getServiceName(
                        subContext.instancePath,
                        context.clientName,
                    ),
                });
                subContent.push(subService);
            }
            continue;
        }
    }
    const rootName = context.clientName;
    const hasCloseProcedure = Object.keys(schema).includes('close');
    return `public final class ${serviceName}: Sendable {
${
    isRoot
        ? `    /// The app definition's settings for each transport, in the server's order of preference
    public static let transports: [ArriTransportDefinition] = ${options.transportsExpression}

`
        : ''
}    let _ctx: ArriClientContext
${services.map((service) => `    public let ${service.key}: ${service.typeName}`).join('\n')}

    /// Throws if a dispatcher in \`config.dispatchers\` can't be set up
    public convenience init(_ config: ArriClientConfig) throws {
        self.init(context: try ArriClientContext(
            config: config,
            clientVersion: ${JSON.stringify(context.clientVersion)},
            transports: ${rootName}.transports
        ))
    }

    /// Shares the configuration and connections of another client
    public init(context: ArriClientContext) {
        self._ctx = context
${services.map((service) => `        self.${service.key} = ${service.typeName}(context: context)`).join('\n')}
    }
${
    isRoot && !hasCloseProcedure
        ? `
    /// Cancels every call in progress and closes connections. The client can still be used afterwards.
    public func close() async {
        await self._ctx.close()
    }
`
        : ''
}
${procedureParts.join('\n')}
}

${subContent.join('\n')}`;
}

export function getServiceName(instancePath: string, clientName: string) {
    if (instancePath.length === 0) {
        return clientName;
    }
    const name = `${clientName}${validTypeName(instancePath.split('.').join('_'))}Service`;
    return name;
}
