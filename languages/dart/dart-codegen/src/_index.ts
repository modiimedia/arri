import { execSync } from 'node:child_process';
import fs from 'node:fs/promises';

import {
    AppDefinition,
    defineGeneratorPlugin,
    isRpcDefinition,
    isSchemaFormDiscriminator,
    isSchemaFormElements,
    isSchemaFormEnum,
    isSchemaFormProperties,
    isSchemaFormRef,
    isSchemaFormType,
    isSchemaFormUnion,
    isSchemaFormValues,
    isServiceDefinition,
    Schema,
    unflattenProcedures,
} from '@arrirpc/codegen-utils';
import path from 'pathe';

import {
    CodegenContext,
    DartProperty,
    validDartClassName,
    validDartIdentifier,
} from './_common';
import { dartAnyFromSchema } from './any';
import { dartListFromSchema } from './array';
import { dartSealedClassFromSchema } from './discriminator';
import { dartEnumFromSchema } from './enum';
import { dartClassFromSchema } from './object';
import {
    dartBigIntFromSchema,
    dartBoolFromSchema,
    dartDateTimeFromSchema,
    dartDoubleFromSchema,
    dartIntFromSchema,
    dartStringFromSchema,
} from './primitives';
import {
    dartLiteralFromJson,
    dartRpcFromSchema,
    dartServiceFromSchema,
    dartString,
    getServiceName,
    subServiceGetters,
} from './procedures';
import { dartMapFromSchema } from './record';
import { dartRefFromSchema } from './ref';
import { dartUnionFromSchema } from './union';

export interface DartClientGeneratorOptions {
    outputFile: string;
    clientName?: string;
    /**
     * Add a prefix to the generated class names
     */
    typePrefix?: string;
    format?: boolean;
    /**
     * The language version passed to `dart format`. When unset, `dart format` infers it from the nearest package config.
     */
    formatLanguageVersion?: string;
    rootService?: string;
}

export function dartFormatCommand(
    destination: string,
    options: Pick<DartClientGeneratorOptions, 'formatLanguageVersion'>,
) {
    if (options.formatLanguageVersion) {
        return `dart format --language-version=${options.formatLanguageVersion} ${destination}`;
    }
    return `dart format ${destination}`;
}

export const dartClientGenerator = defineGeneratorPlugin(
    (options: DartClientGeneratorOptions) => {
        return {
            options,
            async run(def) {
                if (!options.outputFile) {
                    throw new Error(
                        'Missing "outputFile" cannot generate dart code',
                    );
                }
                try {
                    const result = createDartClient(def, options);
                    const destination = path.resolve(options.outputFile);
                    await fs.writeFile(destination, result);
                    if (options.format !== false) {
                        execSync(dartFormatCommand(destination, options));
                    }
                } catch (err) {
                    console.error(err);
                }
            },
        };
    },
);

export function createDartClient(
    def: AppDefinition,
    options: DartClientGeneratorOptions,
) {
    const typeParts: string[] = [];
    const context: CodegenContext = {
        clientName: options.clientName ?? 'Client',
        modelPrefix: options.typePrefix ?? '',
        generatedTypes: [],
        instancePath: '',
        schemaPath: '',
        clientVersion: def.info?.version ?? '',
    };
    const services = unflattenProcedures(def.procedures, options.rootService);
    const subServices: { key: string; name: string }[] = [];
    const subServiceParts: string[] = [];
    const rpcParts: string[] = [];
    for (const key of Object.keys(services)) {
        const subSchema = services[key]!;
        if (isServiceDefinition(subSchema)) {
            const service = dartServiceFromSchema(subSchema, {
                rpcNamePrefix: options.rootService,
                clientName: context.clientName,
                modelPrefix: context.modelPrefix,
                generatedTypes: context.generatedTypes,
                instancePath: key,
                schemaPath: `procedures.${key}`,
                clientVersion: context.clientVersion,
            });
            if (service) {
                subServiceParts.push(service);
                subServices.push({
                    key: validDartIdentifier(key),
                    name: getServiceName(key, context.clientName),
                });
            }
            continue;
        }
        if (isRpcDefinition(subSchema)) {
            const rpc = dartRpcFromSchema(subSchema, {
                rpcNamePrefix: options.rootService,
                clientName: context.clientName,
                modelPrefix: context.modelPrefix,
                generatedTypes: context.generatedTypes,
                instancePath: key,
                schemaPath: `procedures.${key}`,
                clientVersion: context.clientVersion,
            });
            if (rpc) {
                rpcParts.push(rpc);
            }
            continue;
        }
        console.warn(`Unknown schema in procedures at "${key}"`);
    }

    for (const key of Object.keys(def.definitions)) {
        const subDef = def.definitions[key]!;
        const result = dartTypeFromSchema(subDef, {
            clientName: context.clientName,
            modelPrefix: context.modelPrefix,
            generatedTypes: context.generatedTypes,
            clientVersion: context.clientVersion,
            instancePath: `/${key}`,
            schemaPath: `/${key}`,
        });
        if (result.content) {
            typeParts.push(result.content);
        }
    }
    if (rpcParts.length === 0 && subServiceParts.length === 0) {
        const heading = `// this file was autogenerated by arri
// ignore_for_file: type=lint, unused_field, unnecessary_cast
import 'dart:convert';
import 'package:arri_client/arri_client.dart';`;

        return `${heading}

${typeParts.join('\n\n')}`;
    }
    const clientName = validDartClassName(context.clientName, '');
    const hasCloseProcedure = Object.keys(services).includes('close');
    return `// this file was autogenerated by arri
// ignore_for_file: type=lint, unused_field, unnecessary_cast
import 'dart:async';
import 'dart:convert';
import 'package:arri_client/arri_client.dart';

class ${clientName} {
  /// The app definition's settings for each transport. Pass an entry to a custom dispatcher.
  static const TransportDefinitions transports = ${dartLiteralFromJson(def.transports ?? {}, '  ')};

  final ArriClientContext _ctx;

  /// See [ArriClientContext] for what each option does
  ${clientName}({
    String? baseUrl,
    String? transport,
    ArriHeadersFn? headers,
    List<RpcDispatcher> dispatchers = const [],
    void Function(ArriError error)? onError,
    bool autoReconnect = true,
    Duration? timeout,
  }) : _ctx = ArriClientContext(
         baseUrl: baseUrl,
         transport: transport,
         headers: headers,
         dispatchers: dispatchers,
         onError: onError,
         autoReconnect: autoReconnect,
         timeout: timeout,
         clientVersion: ${dartString(context.clientVersion)},
         transports: transports,
       );

  /// A client that shares [context] (and its connections) with other clients
  ${clientName}.fromContext(ArriClientContext context) : _ctx = context;
${
    hasCloseProcedure
        ? ''
        : `
  /// Cancel every call in progress and close connections. The client can still be used afterwards.
  Future<void> close() => _ctx.close();
`
}
  ${rpcParts.join('\n\n')}

  ${subServiceGetters(subServices)}
}

${subServiceParts.join('\n\n')}

${typeParts.join('\n\n')}`;
}

export function dartTypeFromSchema(
    schema: Schema,
    context: CodegenContext,
): DartProperty {
    if (isSchemaFormType(schema)) {
        switch (schema.type) {
            case 'string':
                return dartStringFromSchema(schema, context);
            case 'boolean':
                return dartBoolFromSchema(schema, context);
            case 'timestamp':
                return dartDateTimeFromSchema(schema, context);
            case 'float32':
            case 'float64':
                return dartDoubleFromSchema(schema, context);
            case 'int8':
            case 'uint8':
            case 'int16':
            case 'uint16':
            case 'int32':
            case 'uint32':
                return dartIntFromSchema(schema, context);
            case 'int64':
            case 'uint64':
                return dartBigIntFromSchema(schema, context);
            default:
                schema.type satisfies never;
                throw new Error(`Unhandled schema.type ${schema.type}`);
        }
    }
    if (isSchemaFormEnum(schema)) {
        return dartEnumFromSchema(schema, context);
    }

    if (isSchemaFormProperties(schema)) {
        return dartClassFromSchema(schema, context);
    }

    if (isSchemaFormElements(schema)) {
        return dartListFromSchema(schema, context);
    }

    if (isSchemaFormValues(schema)) {
        return dartMapFromSchema(schema, context);
    }

    if (isSchemaFormDiscriminator(schema)) {
        return dartSealedClassFromSchema(schema, context);
    }

    if (isSchemaFormUnion(schema)) {
        return dartUnionFromSchema(schema, context);
    }

    if (isSchemaFormRef(schema)) {
        return dartRefFromSchema(schema, context);
    }

    return dartAnyFromSchema(schema, context);
}
