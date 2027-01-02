import fs from 'node:fs';

import {
    type AppDefinition,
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
    type Schema,
    unflattenProcedures,
} from '@arrirpc/codegen-utils';

import {
    type CodegenContext,
    indentTail,
    kotlinClassName,
    kotlinIdentifier,
} from './_common';
import { kotlinAnyFromSchema } from './any';
import { kotlinArrayFromSchema } from './array';
import { kotlinDiscriminatorFromSchema } from './discriminator';
import { kotlinEnumFromSchema } from './enum';
import { kotlinMapFromSchema } from './map';
import { kotlinObjectFromSchema } from './object';
import {
    kotlinBooleanFromSchema,
    kotlinFloat32FromSchema,
    kotlinFloat64FromSchema,
    kotlinInt8FromSchema,
    kotlinInt16FromSchema,
    kotlinInt32FromSchema,
    kotlinInt64FromSchema,
    kotlinStringFromSchema,
    kotlinTimestampFromSchema,
    kotlinUint8FromSchema as kotlinUInt8FromSchema,
    kotlinUint16FromSchema as kotlinUInt16FromSchema,
    kotlinUint32FromSchema as kotlinUInt32FromSchema,
    kotlinUint64FromSchema as kotlinUInt64FromSchema,
} from './primitives';
import {
    CONTEXT_PROPERTY,
    kotlinProcedureFromSchema,
    kotlinServiceFromSchema,
    kotlinString,
    kotlinSubServiceField,
} from './procedures';
import { kotlinRefFromSchema } from './ref';
import { kotlinUnionFromSchema } from './union';

export interface ServiceContext {
    clientName: string;
    typePrefix?: string;
    modelJsonInstances: Record<string, string>;
}

export interface KotlinClientOptions {
    clientName?: string;
    typePrefix?: string;
    outputFile: string;
    rootService?: string;
}

export const kotlinClientGenerator = defineGeneratorPlugin(
    (options: KotlinClientOptions) => {
        return {
            options,
            run(def) {
                const client = kotlinClientFromAppDefinition(def, options);
                fs.writeFileSync(options.outputFile, client);
            },
        };
    },
);

export function kotlinClientFromAppDefinition(
    def: AppDefinition,
    options: KotlinClientOptions,
): string {
    const clientName = kotlinClassName(options.clientName ?? 'Client');
    const context: CodegenContext = {
        typePrefix: options.typePrefix ?? '',
        clientName,
        clientVersion: def.info?.version ?? '',
        instancePath: '',
        schemaPath: '',
        existingTypeIds: [],
    };
    const modelParts: string[] = [];
    for (const key of Object.keys(def.definitions)) {
        const subSchema = def.definitions[key]!;
        const model = kotlinTypeFromSchema(subSchema, {
            typePrefix: context.typePrefix,
            clientName: context.clientName,
            clientVersion: context.clientVersion,
            instancePath: `/${key}`,
            schemaPath: `/definitions`,
            existingTypeIds: context.existingTypeIds,
        });
        if (model.content) {
            modelParts.push(model.content);
        }
    }
    const procedureParts: string[] = [];
    const subServiceParts: string[] = [];
    const services = unflattenProcedures(def.procedures, options.rootService);
    const serviceContext: CodegenContext = {
        ...context,
        rpcNamePrefix: options.rootService,
    };
    for (const key of Object.keys(services)) {
        const subSchema = services[key];
        if (isServiceDefinition(subSchema)) {
            const kotlinKey = kotlinIdentifier(key);
            const subService = kotlinServiceFromSchema(subSchema, {
                ...serviceContext,
                instancePath: `${key}`,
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
                ...serviceContext,
                instancePath: key,
            });
            if (procedure.length) {
                procedureParts.push(procedure);
            }
            continue;
        }
    }
    const header = getHeader({ hasProcedures: procedureParts.length > 0 });
    if (procedureParts.length === 0) {
        return `${header}

${getUtilityClasses(clientName)}

${modelParts.join('\n\n')}

${getUtilityFunctions()}`;
    }
    const closeMethod = Object.keys(services).includes('close')
        ? ''
        : `/**
     * Cancels every call in progress and closes connections. The client can still be used afterwards.
     */
    suspend fun close() = ${CONTEXT_PROPERTY}.close()

    `;
    return `${header}

class ${clientName}(config: ArriClientConfig) {
    private val ${CONTEXT_PROPERTY} = ArriClientContext(
        config = config,
        clientVersion = ${kotlinString(context.clientVersion)},
        transports = transports,
    )

    ${closeMethod}${indentTail(procedureParts.join('\n\n'), 4)}

    companion object {
        /**
         * The app definition's settings for each transport. Pass an entry to a custom dispatcher.
         */
        val transports: TransportDefinitions = TransportDefinitions.fromJson(
            ${kotlinString(JSON.stringify(def.transports ?? {}))},
        )
    }
}

${subServiceParts.join('\n\n')}

${getUtilityClasses(clientName)}

${modelParts.join('\n\n')}

${getUtilityFunctions()}`;
}

export function kotlinTypeFromSchema(schema: Schema, context: CodegenContext) {
    if (isSchemaFormType(schema)) {
        switch (schema.type) {
            case 'string':
                return kotlinStringFromSchema(schema, context);
            case 'boolean':
                return kotlinBooleanFromSchema(schema, context);
            case 'timestamp':
                return kotlinTimestampFromSchema(schema, context);
            case 'float32':
                return kotlinFloat32FromSchema(schema, context);
            case 'float64':
                return kotlinFloat64FromSchema(schema, context);
            case 'int8':
                return kotlinInt8FromSchema(schema, context);
            case 'int16':
                return kotlinInt16FromSchema(schema, context);
            case 'int32':
                return kotlinInt32FromSchema(schema, context);
            case 'int64':
                return kotlinInt64FromSchema(schema, context);
            case 'uint8':
                return kotlinUInt8FromSchema(schema, context);
            case 'uint16':
                return kotlinUInt16FromSchema(schema, context);
            case 'uint32':
                return kotlinUInt32FromSchema(schema, context);
            case 'uint64':
                return kotlinUInt64FromSchema(schema, context);
            default:
                schema.type satisfies never;
                throw new Error(`Unhandled schema.type case`);
        }
    }
    if (isSchemaFormEnum(schema)) {
        return kotlinEnumFromSchema(schema, context);
    }
    if (isSchemaFormProperties(schema)) {
        return kotlinObjectFromSchema(schema, context);
    }
    if (isSchemaFormElements(schema)) {
        return kotlinArrayFromSchema(schema, context);
    }
    if (isSchemaFormValues(schema)) {
        return kotlinMapFromSchema(schema, context);
    }
    if (isSchemaFormDiscriminator(schema)) {
        return kotlinDiscriminatorFromSchema(schema, context);
    }
    if (isSchemaFormUnion(schema)) {
        return kotlinUnionFromSchema(schema, context);
    }
    if (isSchemaFormRef(schema)) {
        return kotlinRefFromSchema(schema, context);
    }
    return kotlinAnyFromSchema(schema, context);
}

function getUtilityClasses(clientName: string): string {
    return `interface ${clientName}Model {
    fun toJson(): String
    fun toUrlQueryParams(): String
}

interface ${clientName}ModelFactory<T> {
    fun new(): T
    fun fromJson(input: String): T
    fun fromJsonElement(
        __input: JsonElement,
        instancePath: String = "",
    ): T
}`;
}

function getUtilityFunctions(): string {
    return `// Implementation copied from https://github.com/Kotlin/kotlinx.serialization/blob/d0ae697b9394103879e6c7f836d0f7cf128f4b1e/formats/json/commonMain/src/kotlinx/serialization/json/internal/StringOps.kt#L45
private const val STRING = '"'

private fun toHexChar(i: Int): Char {
    val d = i and 0xf
    return if (d < 10) (d + '0'.code).toChar()
    else (d - 10 + 'a'.code).toChar()
}

private val ESCAPE_STRINGS: Array<String?> = arrayOfNulls<String>(93).apply {
    for (c in 0..0x1f) {
        val c1 = toHexChar(c shr 12)
        val c2 = toHexChar(c shr 8)
        val c3 = toHexChar(c shr 4)
        val c4 = toHexChar(c)
        this[c] = "\\\\u$c1$c2$c3$c4"
    }
    this['"'.code] = "\\\\\\""
    this['\\\\'.code] = "\\\\\\\\"
    this['\\t'.code] = "\\\\t"
    this['\\b'.code] = "\\\\b"
    this['\\n'.code] = "\\\\n"
    this['\\r'.code] = "\\\\r"
    this[0x0c] = "\\\\f"
}

private val ESCAPE_MARKERS: ByteArray = ByteArray(93).apply {
    for (c in 0..0x1f) {
        this[c] = 1.toByte()
    }
    this['"'.code] = '"'.code.toByte()
    this['\\\\'.code] = '\\\\'.code.toByte()
    this['\\t'.code] = 't'.code.toByte()
    this['\\b'.code] = 'b'.code.toByte()
    this['\\n'.code] = 'n'.code.toByte()
    this['\\r'.code] = 'r'.code.toByte()
    this[0x0c] = 'f'.code.toByte()
}

private fun StringBuilder.printQuoted(value: String) {
    append(STRING)
    var lastPos = 0
    for (i in value.indices) {
        val c = value[i].code
        if (c < ESCAPE_STRINGS.size && ESCAPE_STRINGS[c] != null) {
            append(value, lastPos, i) // flush prev
            append(ESCAPE_STRINGS[c])
            lastPos = i + 1
        }
    }

    if (lastPos != 0) append(value, lastPos, value.length)
    else append(value)
    append(STRING)
}

private fun __logError(string: String) {
    System.err.println(string)
}

/**
 * URL encodes a query param value. Null values are serialized as "null".
 */
private fun __encodeQueryValue(value: String?): String {
    return value?.encodeURLParameter(spaceToPlus = true) ?: "null"
}`;
}

function getHeader(options: { hasProcedures: boolean }): string {
    return `// This file was autogenerated by @arrirpc/codegen-kotlin. Do not modify directly.
// For more information visit https://github.com/modiimedia/arri

@file:Suppress(
    "FunctionName", "LocalVariableName", "UNNECESSARY_NOT_NULL_ASSERTION", "ClassName", "NAME_SHADOWING",
    "USELESS_IS_CHECK", "unused", "RemoveRedundantQualifierName", "CanBeParameter", "RedundantUnitReturnType",
    "RedundantExplicitType"
)

${
    options.hasProcedures
        ? `import com.arrirpc.client.ArriClientConfig
import com.arrirpc.client.ArriClientContext
import com.arrirpc.client.OutputStream
import com.arrirpc.client.ProcedureCodec
import com.arrirpc.client.TransportDefinitions
`
        : ''
}import io.ktor.http.*
${options.hasProcedures ? 'import kotlinx.coroutines.flow.Flow\n' : ''}import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
${options.hasProcedures ? 'import kotlin.time.Duration\n' : ''}
private val timestampFormatter =
    DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'")
        .withZone(ZoneId.ofOffset("GMT", ZoneOffset.UTC))
private val JsonInstance = Json {
    encodeDefaults = true
    ignoreUnknownKeys = true
}`;
}
