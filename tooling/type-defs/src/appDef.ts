import { pascalCase } from 'scule';

import {
    Schema,
    SchemaFormDiscriminator,
    SchemaFormProperties,
} from './typeDef';

export const SCHEMA_VERSION = '0.1.0';

export const RpcKindValues = [
    'unary',
    'out_stream',
    'in_stream',
    'duplex_stream',
] as const;

/**
 * - `unary`: one input, one output
 * - `out_stream`: one input, a stream of outputs
 * - `in_stream`: a stream of inputs, one output
 * - `duplex_stream`: a stream of inputs and a stream of outputs
 */
export type RpcKind = (typeof RpcKindValues)[number];

export function isRpcKind(input: unknown): input is RpcKind {
    return (
        typeof input === 'string' && RpcKindValues.includes(input as RpcKind)
    );
}

/**
 * Describes an Arri app. Procedures and types don't depend on the transport. What each transport's
 * client needs to know (paths, limits) is in {@link AppDefinition.transports}.
 */
export interface AppDefinition {
    schemaVersion: typeof SCHEMA_VERSION;
    info?: {
        title?: string;
        description?: string;
        version?: string;
        [key: string]: string | undefined;
    };
    externalDocs?: {
        description?: string;
        url: string;
    };
    /**
     * The transports the server offers, keyed by name (e.g. `http`, `ws`), in its order of
     * preference: clients use the first one they can that carries a call's kind. Each server
     * adapter writes its own entry. Code generators copy this into clients as is, and dispatchers
     * read the entry for their transport, so a custom transport's settings reach its dispatcher
     * without generator support.
     */
    transports?: TransportDefinitions;
    /**
     * Keyed by procedure name. Dots group procedures into services.
     */
    procedures: Record<string, RpcDefinition<string>>;
    definitions: Record<string, Schema>;
}

export interface TransportDefinitions {
    http?: HttpTransportDefinition;
    ws?: WsTransportDefinition;
    [transport: string]: TransportDefinition | undefined;
}

/**
 * The fields any transport's entry can have. Each binding's spec defines the rest of its entry.
 */
export interface TransportDefinition {
    [key: string]: unknown;
    /**
     * The procedure kinds the server serves over this transport. Calls of other kinds fail with
     * `UNIMPLEMENTED`. Never empty.
     */
    supportedKinds: RpcKind[];
}

/**
 * See the HTTP binding spec
 */
export interface HttpTransportDefinition extends TransportDefinition {
    /**
     * Prepended to the binding's own endpoints (`{prefix}/arri/connect`, ...). Procedure paths
     * already include it (see {@link RpcDefinition.httpPath}). Omitted when the server has no prefix.
     */
    prefix?: string;
}

/**
 * See the WebSocket binding spec
 */
export interface WsTransportDefinition extends TransportDefinition {
    /**
     * The path that accepts WebSocket upgrades. Defaults to `/arri/ws`.
     */
    path?: string;
}

export function isAppDefinition(input: unknown): input is AppDefinition {
    if (typeof input !== 'object' || input === null) {
        return false;
    }
    const inputObj = input as Record<any, any>;
    if (typeof inputObj.schemaVersion !== 'string') {
        return false;
    }
    if (typeof inputObj.procedures !== 'object') {
        return false;
    }
    if (typeof inputObj.definitions !== 'object') {
        return false;
    }
    return true;
}

export interface RpcDefinition<T = string> {
    kind: RpcKind;
    /**
     * The input type, or each item of the input stream. Omitted if the procedure takes no input.
     */
    input?: T;
    /**
     * The output type, or each item of the output stream. Omitted if the procedure returns nothing.
     */
    output?: T;
    description?: string;
    isDeprecated?: boolean;
    deprecatedNote?: string;
    deprecatedSince?: string;
    /**
     * The procedure's HTTP path from the server's origin, including the HTTP adapter's prefix (e.g.
     * `/rpcs/users/get-user`). Present whenever the server has an HTTP transport. Clients use it
     * instead of deriving a path from the name.
     */
    httpPath?: string;
}

export function isRpcDefinition(input: unknown): input is RpcDefinition {
    if (typeof input !== 'object' || input === null) {
        return false;
    }
    if (!('kind' in input) || !isRpcKind(input.kind)) {
        return false;
    }
    if (
        'input' in input &&
        typeof input.input !== 'undefined' &&
        typeof input.input !== 'string'
    ) {
        return false;
    }
    if (
        'output' in input &&
        typeof input.output !== 'undefined' &&
        typeof input.output !== 'string'
    ) {
        return false;
    }
    return true;
}

export interface ServiceDefinition {
    [key: string]: RpcDefinition | ServiceDefinition;
}

export function isServiceDefinition(input: any): input is ServiceDefinition {
    if (typeof input !== 'object') {
        return false;
    }

    for (const key of Object.keys(input)) {
        if (typeof input[key] !== 'object') {
            return false;
        }
    }
    return true;
}

export interface Generator<TOptions extends Record<string, any> | undefined> {
    run: (def: AppDefinition, isDevServer?: boolean) => any;
    options: TOptions;
}

export type GeneratorPlugin<TOptions extends Record<string, any> | undefined> =
    (options: TOptions) => Generator<TOptions>;

export function defineGeneratorPlugin<
    TOptions extends Record<string, any> | undefined,
>(plugin: GeneratorPlugin<TOptions>) {
    return plugin;
}

type RpcDefinitionHelper = RpcDefinition<
    SchemaFormProperties | SchemaFormDiscriminator
>;

type AppDefinitionHelper = Omit<
    AppDefinition,
    'procedures' | 'definitions' | 'schemaVersion'
> & {
    procedures: Record<string, RpcDefinitionHelper>;
    definitions?: AppDefinition['definitions'];
};

export function createAppDefinition(input: AppDefinitionHelper): AppDefinition {
    const definitions = { ...input.definitions };
    const procedures: AppDefinition['procedures'] = {};
    for (const key of Object.keys(input.procedures)) {
        const { input: inputSchema, output: outputSchema, ...def } =
            input.procedures[key]!;
        let inputName: string | undefined;
        if (inputSchema) {
            inputName =
                inputSchema.metadata?.id ??
                pascalCase(`${key.split('.').join('_')}Input`);
            definitions[inputName] = inputSchema;
        }
        let outputName: string | undefined;
        if (outputSchema) {
            outputName =
                outputSchema.metadata?.id ??
                pascalCase(`${key.split('.').join('_')}Output`);
            definitions[outputName] = outputSchema;
        }
        procedures[key] = {
            ...def,
            input: inputName,
            output: outputName,
        };
    }
    const result: AppDefinition = {
        schemaVersion: SCHEMA_VERSION,
        ...input,
        procedures,
        definitions,
    };
    return result;
}
