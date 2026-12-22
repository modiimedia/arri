import {
    type AppDefinition,
    defineGeneratorPlugin,
    isSchemaFormDiscriminator,
    isSchemaFormElements,
    isSchemaFormEnum,
    isSchemaFormProperties,
    isSchemaFormRef,
    isSchemaFormType,
    isSchemaFormUnion,
    isSchemaFormValues,
    RpcKind,
    type Schema,
    unflattenProcedures,
} from '@arrirpc/codegen-utils';
import { writeFileSync } from 'fs';
import prettier from 'prettier';

import { tsAnyFromSchema } from './any';
import { tsArrayFromSchema } from './array';
import { CodegenContext, TsProperty } from './common';
import { tsDiscriminatorFromSchema } from './discriminator';
import { tsEnumFromSchema } from './enum';
import { tsObjectFromSchema } from './object';
import {
    tsBigIntFromSchema,
    tsBooleanFromSchema,
    tsDateFromSchema,
    tsFloatFromSchema,
    tsIntFromSchema,
    tsStringFromSchema,
} from './primitives';
import { tsRecordFromSchema } from './record';
import { tsRefFromSchema } from './ref';
import { RpcGenerator } from './rpc';
import { tsServiceFromDefinition } from './service';
import { tsTaggedUnionFromSchema } from './union';

export * from './common';
export * from './rpc';

export interface TypescriptGeneratorOptions {
    /**
     * Defaults to 'Client'
     */
    clientName?: string;
    outputFile: string;
    /**
     * Add a prefix to the generated types
     */
    typePrefix?: string;
    /**
     * Set the root service of the generated client
     *
     * __Example:__
     *
     * Given the following procedures:
     * - users.getUser
     * - users.updateUser
     * - posts.getPost
     * - posts.updatePosts
     *
     * Setting the rootService to `posts` means the generated client will only have the following procedures:
     * - getPost
     * - updatePosts
     */
    rootService?: string;
    /**
     * Options for how to format the outputted typescript code
     */
    prettierOptions?: Omit<prettier.Config, 'parser'>;
    /**
     * Override the default functions used for creating procedures of each kind
     */
    rpcGenerators?: Partial<Record<RpcKind, RpcGenerator>>;
    /**
     * Enable or disable additional features
     */
    features?: {
        /**
         * When enabled the generator will output a "validate()" function that acts as a type guard for the type
         * (Default false)
         */
        validateFn?: boolean;
        /**
         * When enabled the generate will output a "clone()" function that performs a deep copy of the type
         * (Default false)
         */
        cloneFn?: boolean;
        /**
         * When enabled the generator will output a validator object that contains
         * all of the generated parsing, serializing, and helper functions
         * (Default true)
         */
        validatorObj?: boolean;
    };
}

export const typescriptClientGenerator = defineGeneratorPlugin(
    (options: TypescriptGeneratorOptions) => ({
        run: async (def) => {
            if (!options.clientName) {
                throw new Error('Name is requires');
            }
            if (!options.outputFile) {
                throw new Error('No output file specified');
            }
            if (Object.keys(def.procedures).length <= 0) {
                console.warn(
                    `No procedures defined in AppDefinition. Only data models will be outputted.`,
                );
            }
            const result = await createTypescriptClient(def, options);
            writeFileSync(options.outputFile, result);
        },
        options,
    }),
);

export async function createTypescriptClient(
    def: AppDefinition,
    options: TypescriptGeneratorOptions,
): Promise<string> {
    const types: string[] = [];
    const context: CodegenContext = {
        clientName: options.clientName ?? 'Client',
        typePrefix: options.typePrefix ?? '',
        generatedTypes: [],
        instancePath: '',
        schemaPath: '',
        discriminatorParent: '',
        discriminatorKey: '',
        discriminatorValue: '',
        versionNumber: def.info?.version ?? '',
        useRpcTypes: {
            unary: false,
            out_stream: false,
            in_stream: false,
            duplex_stream: false,
        },
        rpcGenerators: options.rpcGenerators ?? {},
        features: {
            validateFn: options.features?.validateFn ?? false,
            cloneFn: options.features?.cloneFn ?? false,
            validatorObj: options.features?.validatorObj ?? true,
        },
    };
    const serviceDefinitions = unflattenProcedures(
        def.procedures,
        options.rootService,
    );
    const mainService = tsServiceFromDefinition(serviceDefinitions, {
        ...context,
        rpcNamePrefix: options.rootService,
    });
    for (const key of Object.keys(def.definitions)) {
        const typeDef = def.definitions[key]!;
        const result = tsTypeFromSchema(typeDef, {
            clientName: context.clientName,
            typePrefix: context.typePrefix,
            generatedTypes: context.generatedTypes,
            instancePath: `/${key}`,
            schemaPath: `/${key}`,
            discriminatorParent: '',
            discriminatorKey: '',
            discriminatorValue: '',
            versionNumber: context.versionNumber,
            useRpcTypes: context.useRpcTypes,
            rpcGenerators: context.rpcGenerators,
            features: context.features,
        });
        if (result.content) {
            types.push(result.content);
        }
    }
    let validatorStr = '';
    if (context.features.validatorObj) {
        const modelFeatures = [];
        const enumFeatures = [];
        modelFeatures.push('new');
        enumFeatures.push('new');
        if (context.features.validateFn) {
            modelFeatures.push('validate');
            enumFeatures.push('validate');
        }
        if (context.features.cloneFn) {
            modelFeatures.push('clone');
        }
        modelFeatures.push('fromJson');
        modelFeatures.push('fromJsonString');
        modelFeatures.push('toJsonString');
        modelFeatures.push('toUrlSearchParams');
        modelFeatures.push('toUrlSearchParamsString');
        enumFeatures.push('values');
        enumFeatures.push('fromSerialValue');
        validatorStr = `export type ${context.clientName}Validator<T> = ArriModelValidator<T, ${modelFeatures.map((feat) => `'${feat}'`).join(' | ')}>;
export type ${context.clientName}EnumValidator<T> = ArriEnumValidator<T, ${enumFeatures.map((feat) => `'${feat}'`).join(' | ')}>;`;
    }
    const hasProcedures = Object.values(context.useRpcTypes).some(Boolean);
    const imports = `// This file was autogenerated by @arrirpc/codegen-ts. Do not modify directly.
// For more information visit https://github.com/modiimedia/arri

/* eslint-disable */
// @ts-nocheck
import {
    ArriClientContext,
    type ArriClientConfig,
    ${hasProcedures ? 'type CallOptions as ArriCallOptions,' : ''}
    ${context.useRpcTypes.duplex_stream ? 'type DuplexStreamCall as ArriDuplexStreamCall,' : ''}
    ${context.useRpcTypes.duplex_stream ? 'type DuplexStreamOptions as ArriDuplexStreamOptions,' : ''}
    ArriEnumValidator,
    ArriModelValidator,
    ${context.useRpcTypes.in_stream ? 'type InputStreamCall as ArriInputStreamCall,' : ''}
    INT8_MAX,
    INT8_MIN,
    INT16_MAX,
    INT16_MIN,
    INT32_MAX,
    INT32_MIN,
    INT64_MAX,
    INT64_MIN,
    isObject,
    jsonProcedureCodec,
    ${context.useRpcTypes.out_stream || context.useRpcTypes.duplex_stream ? 'type OutputStream as ArriOutputStream,' : ''}
    ${context.useRpcTypes.out_stream ? 'type OutStreamOptions as ArriOutStreamOptions,' : ''}
    ${hasProcedures ? 'type TransportDefinitions as ArriTransportDefinitions,' : ''}
    parseString,
    parseBoolean,
    parseTimestamp,
    parseNumberInt,
    parseNumberBigInt,
    parseNumberUnsignedBigInt,
    parseNumberFloat,
    parseNullableString,
    parseNullableBoolean,
    parseNullableTimestamp,
    parseNullableNumberFloat,
    parseNullableNumberInt,
    parseNullableNumberBigInt,
    parseNullableNumberUnsignedBigInt,
    serializeString,
    UINT8_MAX,
    UINT16_MAX,
    UINT32_MAX,
    UINT64_MAX,
} from "@arrirpc/client";

${validatorStr}`;

    if (!mainService.content) {
        const result = `${imports}
        
${types.join('\n')}`;
        return await prettier.format(result, {
            ...options.prettierOptions,
            parser: 'typescript',
        });
    }
    const result = `${imports}
const $$transports: ArriTransportDefinitions = ${JSON.stringify(def.transports ?? {})};

${mainService.content}

${types.join('\n')}`;
    return await prettier.format(result, {
        ...options.prettierOptions,
        parser: 'typescript',
    });
}

export function tsTypeFromSchema(
    schema: Schema,
    context: CodegenContext,
): TsProperty {
    if (isSchemaFormType(schema)) {
        switch (schema.type) {
            case 'string':
                return tsStringFromSchema(schema, context);
            case 'boolean':
                return tsBooleanFromSchema(schema, context);
            case 'timestamp':
                return tsDateFromSchema(schema, context);
            case 'float32':
            case 'float64':
                return tsFloatFromSchema(schema, context);
            case 'int8':
                return tsIntFromSchema(schema, 'int8', context);
            case 'uint8':
                return tsIntFromSchema(schema, 'uint8', context);
            case 'int16':
                return tsIntFromSchema(schema, 'int16', context);
            case 'uint16':
                return tsIntFromSchema(schema, 'uint16', context);
            case 'int32':
                return tsIntFromSchema(schema, 'int32', context);
            case 'uint32':
                return tsIntFromSchema(schema, 'uint32', context);
            case 'int64':
                return tsBigIntFromSchema(schema, false, context);
            case 'uint64':
                return tsBigIntFromSchema(schema, true, context);
        }
    }
    if (isSchemaFormEnum(schema)) {
        return tsEnumFromSchema(schema, context);
    }
    if (isSchemaFormProperties(schema)) {
        return tsObjectFromSchema(schema, context);
    }
    if (isSchemaFormElements(schema)) {
        return tsArrayFromSchema(schema, context);
    }
    if (isSchemaFormValues(schema)) {
        return tsRecordFromSchema(schema, context);
    }
    if (isSchemaFormDiscriminator(schema)) {
        return tsDiscriminatorFromSchema(schema, context);
    }
    if (isSchemaFormUnion(schema)) {
        return tsTaggedUnionFromSchema(schema, context);
    }
    if (isSchemaFormRef(schema)) {
        return tsRefFromSchema(schema, context);
    }
    return tsAnyFromSchema(schema, context);
}
