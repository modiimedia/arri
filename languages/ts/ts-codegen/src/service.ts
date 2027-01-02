import {
    isRpcDefinition,
    isServiceDefinition,
    pascalCase,
    ServiceDefinition,
} from '@arrirpc/codegen-utils';

import { CodegenContext, validVarName } from './common';
import { tsRpcFromDefinition } from './rpc';

export function tsServiceFromDefinition(
    def: ServiceDefinition,
    context: CodegenContext,
): { key: string; name: string; content: string } {
    const key = getServiceKey(context);
    const serviceName = getServiceName(context);
    const isRoot = context.instancePath.length === 0;
    const rpcParts: string[] = [];
    const subServices: { key: string; name: string; content: string }[] = [];
    for (const key of Object.keys(def)) {
        const subDef = def[key];
        if (isServiceDefinition(subDef)) {
            const subService = tsServiceFromDefinition(subDef, {
                clientName: context.clientName,
                typePrefix: context.typePrefix,
                generatedTypes: context.generatedTypes,
                instancePath: `${context.instancePath}.${key}`,
                schemaPath: `${context.instancePath}.${key}`,
                discriminatorParent: '',
                discriminatorKey: '',
                discriminatorValue: '',
                versionNumber: context.versionNumber,
                useRpcTypes: context.useRpcTypes,
                rpcGenerators: context.rpcGenerators,
                features: context.features,
                rpcNamePrefix: context.rpcNamePrefix,
            });
            if (subService.content) {
                subServices.push(subService);
            }
            continue;
        }
        if (isRpcDefinition(subDef)) {
            const rpc = tsRpcFromDefinition(subDef, {
                clientName: context.clientName,
                typePrefix: context.typePrefix,
                generatedTypes: context.generatedTypes,
                instancePath: `${context.instancePath}.${key}`,
                schemaPath: `${context.schemaPath}.${key}`,
                discriminatorParent: '',
                discriminatorKey: '',
                discriminatorValue: '',
                versionNumber: context.versionNumber,
                useRpcTypes: context.useRpcTypes,
                rpcGenerators: context.rpcGenerators,
                features: context.features,
                rpcNamePrefix: context.rpcNamePrefix,
            });
            if (rpc) {
                rpcParts.push(rpc);
            }
            continue;
        }
        console.warn(
            `Invalid definition found at procedures.${context.schemaPath}`,
        );
    }
    if (subServices.length === 0 && rpcParts.length === 0) {
        return {
            key,
            name: serviceName,
            content: '',
        };
    }
    return {
        key,
        name: serviceName,
        content: `export class ${serviceName} {
${
    isRoot
        ? `    /**
     * The app definition's settings for each transport. Pass an entry to a custom dispatcher.
     */
    static get transports(): ArriTransportDefinitions {
        // a getter rather than a static field, which would stop bundlers from removing the class
        return $$transports;
    }
`
        : ''
}    private readonly _ctx: ArriClientContext;
${subServices.map((service) => `    readonly ${service.key}: ${service.name};`).join('\n')}
    constructor(config: ArriClientConfig | ArriClientContext = {}) {
        this._ctx =
            config instanceof ArriClientContext
                ? config
                : new ArriClientContext(config, {
                      clientVersion: "${context.versionNumber}",
                      transports: $$transports,
                  });
${subServices.map((service) => `        this.${service.key} = new ${service.name}(this._ctx);`).join('\n')}
    }
${isRoot && !Object.keys(def).includes('close') ? closeMethod : ''}
${rpcParts.map((rpc) => `    ${rpc}`).join('\n')}
}

${subServices.map((service) => service.content).join('\n')}`,
    };
}

export function getServiceKey(context: CodegenContext): string {
    const name = context.instancePath.split('.').pop() ?? '';
    return validVarName(name);
}

export function getServiceName(context: CodegenContext): string {
    if (context.instancePath.length === 0) {
        return context.clientName;
    }
    const serviceName = pascalCase(context.instancePath.split('.').join('_'), {
        normalize: true,
    });
    return `${context.clientName}${serviceName}Service`;
}

const closeMethod = `    /**
     * Cancel every call in progress and close connections. The client can still be used afterwards.
     */
    close(): Promise<void> {
        return this._ctx.close();
    }`;
