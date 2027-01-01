import {
    camelCase,
    pascalCase,
    removeDisallowedChars,
    type Schema,
} from '@arrirpc/codegen-utils';
import { stringStartsWithNumber } from '@arrirpc/codegen-utils';

export interface CodegenContext {
    typePrefix: string;
    clientName: string;
    clientVersion: string;
    instancePath: string;
    schemaPath: string;
    existingTypeIds: string[];
    /**
     * Prepended to a procedure's path in the generated client to get its full name. Set when the
     * client is generated for a `rootService`.
     */
    rpcNamePrefix?: string;
    isOptional?: boolean;
    discriminatorParentId?: string;
    discriminatorKey?: string;
    discriminatorValue?: string;
}

export interface KotlinProperty {
    typeName: string;
    prefixedTypeName: string;
    isNullable: boolean;
    content: string;
    defaultValue: string;
    fromJson: (input: string, key?: string) => string;
    toJson: (input: string, target: string) => string;
    toQueryString: (input: string, target: string, key: string) => string;
}

const reservedIdentifierKeywords = [
    'as',
    'as?',
    'break',
    'class',
    'continue',
    'do',
    'else',
    'false',
    'for',
    'fun',
    'if',
    'in',
    '!in',
    'interface',
    'is',
    '!is',
    'null',
    'object',
    'package',
    'return',
    'super',
    'this',
    'throw',
    'true',
    'try',
    'typealias',
    'typeof',
    'val',
    'var',
    'when',
    'while',
];

const illegalCharacters = '+-*/%=&|!<>[]?:.@$;';

export function kotlinIdentifier(input: string): string {
    const name = removeDisallowedChars(camelCase(input), illegalCharacters);
    if (
        stringStartsWithNumber(name) ||
        reservedIdentifierKeywords.includes(name)
    ) {
        return `\`${name}\``;
    }
    return name;
}

export function kotlinClassName(input: string): string {
    const name = removeDisallowedChars(
        pascalCase(input, { normalize: true }),
        illegalCharacters,
    );
    if (
        stringStartsWithNumber(name) ||
        reservedIdentifierKeywords.includes(name)
    ) {
        return `_${name}`;
    }
    return name;
}

export function getClassName(schema: Schema, context: CodegenContext) {
    if (schema.metadata?.id) {
        const className = kotlinClassName(
            pascalCase(schema.metadata.id, {
                normalize: true,
            }),
        );
        return className;
    }
    const depth = instanceDepth(context);
    if (depth === 1 && !context.discriminatorKey) {
        const className = kotlinClassName(
            pascalCase(context.instancePath.replace('/', ''), {
                normalize: true,
            }),
        );
        return className;
    }

    if (
        context.discriminatorParentId &&
        context.discriminatorKey &&
        context.discriminatorValue
    ) {
        const className = kotlinClassName(
            pascalCase(
                `${context.discriminatorParentId}_${context.discriminatorValue}`,
                { normalize: true },
            ),
        );
        return className;
    }

    const className = kotlinClassName(
        pascalCase(
            context.instancePath
                .split('/')
                .join('_')
                .split('[')
                .join('_')
                .split(']')
                .join('_'),
            {
                normalize: true,
            },
        ),
    );
    return className;
}

export function getPrefixedClassName(
    schema: Schema,
    context: CodegenContext,
): string {
    return `${context.typePrefix}${getClassName(schema, context)}`;
}

export function instanceDepth(context: CodegenContext) {
    const parts = context.instancePath.split('/');
    return parts.length - 1;
}

export function isNullable(schema: Schema, context: CodegenContext) {
    return schema.isNullable === true || context.isOptional === true;
}

export function getCodeComment(
    metadata?: Schema['metadata'],
    prefix?: string,
    valueField?: 'field' | 'method' | 'class',
) {
    if (!metadata?.description && !metadata?.isDeprecated) return '';
    const indent = prefix ?? '';
    const descriptionPart = metadata.description
        ?.split('\n')
        .map((line) => `${indent} * ${line}`.trimEnd())
        .join('\n');
    const finalDescription = metadata.description
        ? `${indent}/**\n${descriptionPart}\n${indent} */`
        : '';
    const deprecationMessage = `${indent}@Deprecated(message = "This ${valueField ?? 'item'} was marked as deprecated by the server")`;
    if (metadata.description && metadata.isDeprecated) {
        return `${finalDescription}\n${deprecationMessage}\n`;
    }
    if (metadata.isDeprecated) {
        return `${deprecationMessage}\n`;
    }
    if (metadata.description) {
        return `${finalDescription}\n`;
    }
    return '';
}

/**
 * Indents every line of a multiline snippet except the first.
 * Use it when interpolating a snippet into a template line that is already indented by `spaces`.
 */
export function indentTail(input: string, spaces: number): string {
    const padding = ' '.repeat(spaces);
    return input
        .split('\n')
        .map((line, i) =>
            i === 0 || line.length === 0 ? line : `${padding}${line}`,
        )
        .join('\n');
}

/**
 * Query string part for values that may contain characters which need to be URL encoded
 *
 * @param toValue Returns a Kotlin String expression for a non-null input
 */
export function kotlinEncodedQueryString(
    schema: Schema,
    context: CodegenContext,
    input: string,
    target: string,
    key: string,
    toValue: (input: string) => string,
): string {
    const queryKey = encodeURIComponent(key);
    if (context.isOptional) {
        return `if (${input} != null) {
    ${target}.add("${queryKey}=\${__encodeQueryValue(${toValue(input)})}")
}`;
    }
    if (schema.isNullable) {
        const value = toValue('it');
        let nullableValue = `${input}?.let { ${value} }`;
        if (value === 'it') {
            nullableValue = input;
        } else if (value.startsWith('it.')) {
            nullableValue = `${input}?.${value.slice(3)}`;
        }
        return `${target}.add("${queryKey}=\${__encodeQueryValue(${nullableValue})}")`;
    }
    return `${target}.add("${queryKey}=\${__encodeQueryValue(${toValue(input)})}")`;
}
