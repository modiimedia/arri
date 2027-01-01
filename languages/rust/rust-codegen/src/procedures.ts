import {
    isRpcDefinition,
    isServiceDefinition,
    RpcDefinition,
    ServiceDefinition,
} from '@arrirpc/codegen-utils';
import assert from 'assert';

import {
    formatDescriptionComment,
    GeneratorContext,
    validRustIdentifier,
    validRustName,
} from './_common';

export function rustRpcFromSchema(
    schema: RpcDefinition,
    context: GeneratorContext,
): string {
    const functionName = getFunctionName(context.instancePath);
    let leading = '';
    if (schema.description) {
        leading += formatDescriptionComment(schema.description);
        leading += '\n';
    }
    if (schema.isDeprecated) {
        leading += schema.deprecatedNote
            ? `#[deprecated(note = ${JSON.stringify(schema.deprecatedNote)})]\n`
            : '#[deprecated]\n';
    }
    const input = schema.input
        ? context.typeNamePrefix + validRustName(schema.input)
        : undefined;
    const output = schema.output
        ? context.typeNamePrefix + validRustName(schema.output)
        : undefined;
    const inputType = input ?? '()';
    const outputType = output ?? '()';
    const procedure = `Procedure {
            rpc_name: ${JSON.stringify(getRpcName(context))},
            http_path: ${schema.httpPath ? `Some(${JSON.stringify(schema.httpPath)})` : 'None'},
        }`;
    switch (schema.kind) {
        case 'unary':
            return `${leading}pub async fn ${functionName}(
        &self,
        ${input ? `input: ${input},` : ''}
        options: CallOptions,
    ) -> Result<${outputType}, ArriClientError> {
        self._ctx
            .unary::<${inputType}, ${outputType}>(
                ${procedure},
                ${input ? 'input' : '()'},
                options,
            )
            .await
    }`;
        case 'out_stream':
            return `${leading}pub fn ${functionName}(
        &self,
        ${input ? `input: ${input},` : ''}
        options: OutStreamOptions,
    ) -> OutputStream<${outputType}> {
        self._ctx.out_stream::<${inputType}, ${outputType}>(
            ${procedure},
            ${input ? 'input' : '()'},
            options,
        )
    }`;
        case 'in_stream':
            return `${leading}pub fn ${functionName}(
        &self,
        options: CallOptions,
    ) -> InputStreamCall<${inputType}, ${outputType}> {
        self._ctx.in_stream(${procedure}, options)
    }`;
        case 'duplex_stream':
            return `${leading}pub fn ${functionName}(
        &self,
        options: DuplexStreamOptions,
    ) -> DuplexStreamCall<${inputType}, ${outputType}> {
        self._ctx.duplex_stream(${procedure}, options)
    }`;
        default:
            schema.kind satisfies never;
            console.warn(
                `[rust-codegen] Unsupported procedure kind "${(schema as RpcDefinition).kind}". Skipping ${context.instancePath}.`,
            );
            return '';
    }
}

/**
 * The procedure's full name, as the server knows it
 */
export function getRpcName(context: GeneratorContext): string {
    return context.rootService
        ? `${context.rootService}.${context.instancePath}`
        : context.instancePath;
}

export function getFunctionName(instancePath: string): string {
    assert(instancePath.length > 0);
    const name = instancePath.split('.').pop() ?? '';
    return validRustIdentifier(name);
}

export function getServiceName(
    instancePath: string,
    context: GeneratorContext,
): string {
    assert(instancePath.length > 0);
    const name = instancePath.split('.').join('_');
    return validRustName(`${context.clientName}_${name}_Service`);
}

export function rustServiceFromSchema(
    schema: ServiceDefinition,
    context: GeneratorContext,
): { name: string; content: string } {
    const serviceName = getServiceName(context.instancePath, context);
    const subServices: { key: string; name: string }[] = [];
    const subServiceContent: string[] = [];
    const rpcParts: string[] = [];
    for (const key of Object.keys(schema)) {
        const subSchema = schema[key]!;
        if (isServiceDefinition(subSchema)) {
            const subService = rustServiceFromSchema(subSchema, {
                clientVersion: context.clientVersion,
                clientName: context.clientName,
                typeNamePrefix: context.typeNamePrefix,
                instancePath: `${context.instancePath}.${key}`,
                schemaPath: `${context.schemaPath}.${key}`,
                generatedTypes: context.generatedTypes,
                rootService: context.rootService,
            });
            if (subService.content) {
                subServices.push({
                    key: validRustIdentifier(key),
                    name: subService.name,
                });
                subServiceContent.push(subService.content);
            }
            continue;
        }
        if (isRpcDefinition(subSchema)) {
            const rpc = rustRpcFromSchema(subSchema, {
                clientVersion: context.clientVersion,
                clientName: context.clientName,
                typeNamePrefix: context.typeNamePrefix,
                instancePath: `${context.instancePath}.${key}`,
                schemaPath: `${context.schemaPath}.${key}`,
                generatedTypes: context.generatedTypes,
                rootService: context.rootService,
            });
            if (rpc) {
                rpcParts.push(rpc);
            }
            continue;
        }
        throw new Error(
            `[rust-codegen] Invalid schema at /procedures/${context.instancePath}.`,
        );
    }
    return {
        name: serviceName,
        content: rustServiceStruct({
            name: serviceName,
            subServices,
            rpcParts,
            isRoot: false,
        }) + `\n\n${subServiceContent.join('\n\n')}\n`,
    };
}

/**
 * A client or one of its services. Every service shares the client's context.
 */
export function rustServiceStruct(options: {
    name: string;
    subServices: { key: string; name: string }[];
    rpcParts: string[];
    isRoot: boolean;
    description?: string;
    hasCloseRpc?: boolean;
}): string {
    const { name, subServices, rpcParts, isRoot } = options;
    const rootParts = isRoot
        ? `
    /// The app definition's settings for each transport, in the server's order of preference.
    /// Dispatchers read their entry from it.
    pub fn transports() -> TransportDefinitions {
        TransportDefinitions::from_json(ARRI_TRANSPORTS)
            .expect("the app definition's transports are valid JSON")
    }
${
    options.hasCloseRpc
        ? ''
        : `
    /// Cancel every call in progress and close connections. The client can still be used
    /// afterwards.
    pub async fn close(&self) {
        self._ctx.close().await
    }
`
}`
        : '';
    return `#[derive(Clone)]
pub struct ${name} {
    _ctx: ArriClientContext,
${subServices.map((service) => `    pub ${service.key}: ${service.name},`).join('\n')}
}

impl ${name} {
    /// # Panics
    ///
    /// If the client can't work as configured (e.g. it has no url for its transport). Use
    /// [\`ArriClientContext::new\`] and [\`${name}::from_context\`] to handle that error instead.
    pub fn new(config: ArriClientConfig) -> Self {
        Self::from_context(arri_context(config))
    }

    pub fn from_context(context: ArriClientContext) -> Self {
        Self {
${subServices.map((service) => `            ${service.key}: ${service.name}::from_context(context.clone()),`).join('\n')}
            _ctx: context,
        }
    }
${rootParts}
${rpcParts.join('\n\n')}
}`;
}
