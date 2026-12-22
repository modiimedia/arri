import {
    pascalCase,
    removeDisallowedChars,
    RpcKind,
    Schema,
    stringStartsWithNumber,
} from '@arrirpc/codegen-utils';

import { RpcGenerator } from './rpc';

export interface TsProperty {
    typeName: string;
    defaultValue: string;
    validationTemplate: (input: string) => string;
    fromJsonTemplate: (input: string, target: string) => string;
    toJsonTemplate: (input: string, target: string, key: string) => string;
    cloneTemplate: (input: string, target: string) => string;
    setSearchParamTemplate: (
        input: string,
        target: string,
        key: string,
    ) => string;
    content: string;
}

export function defaultCloneTemplate(input: string, target: string) {
    return `${target} = ${input};`;
}

export interface CodegenContext {
    clientName: string;
    typePrefix: string;
    generatedTypes: string[];
    instancePath: string;
    schemaPath: string;
    discriminatorParent: string;
    discriminatorKey: string;
    discriminatorValue: string;
    versionNumber: string;
    /**
     * Which kinds of procedures the generated client contains, so only the runtime types they need are
     * imported
     */
    useRpcTypes: Record<RpcKind, boolean>;
    rpcGenerators: Partial<Record<RpcKind, RpcGenerator>>;
    /**
     * Prepended to a procedure's path in the generated client to get its full name. Set when the
     * client is generated for a `rootService`.
     */
    rpcNamePrefix?: string;
    features: {
        validateFn: boolean;
        cloneFn: boolean;
        validatorObj: boolean;
    };
}

export function getJsDocComment(metadata: Schema['metadata']) {
    const descriptionParts: string[] = [];

    if (metadata?.description?.length) {
        const parts = metadata.description.split('\n');
        for (const part of parts) {
            descriptionParts.push(`* ${part}`);
        }
    }
    if (metadata?.isDeprecated) {
        descriptionParts.push('* @deprecated');
    }
    if (descriptionParts.length === 0) {
        return '';
    }
    return `/**
${descriptionParts.join('\n')}
*/\n`;
}

/**
 * Property access for a raw JSON key. Uses dot notation when the key is a valid identifier and bracket notation otherwise.
 */
export function jsonKeyAccessor(target: string, key: string): string {
    if (isValidIdentifier(key)) {
        return `${target}.${key}`;
    }
    return `${target}[${JSON.stringify(key)}]`;
}

function isValidIdentifier(input: string): boolean {
    if (input.length === 0) return false;
    for (let i = 0; i < input.length; i++) {
        const char = input[i]!;
        const isLetter =
            (char >= 'a' && char <= 'z') || (char >= 'A' && char <= 'Z');
        const isAllowedSymbol = char === '_' || char === '$';
        const isDigit = char >= '0' && char <= '9';
        if (isLetter || isAllowedSymbol) continue;
        if (isDigit && i > 0) continue;
        return false;
    }
    return true;
}

const illegalChars = '!#^&*()-+=?/][{}|\\~`\'"';

export function validVarName(name: string): string {
    if (stringStartsWithNumber(name)) {
        return `_${removeDisallowedChars(name, illegalChars)}`;
    }
    return removeDisallowedChars(name, illegalChars);
}

export function getTsTypeName(schema: Schema, context: CodegenContext): string {
    if (schema.metadata?.id) {
        const name = pascalCase(schema.metadata.id, { normalize: true });
        return validVarName(name);
    }
    if (context.discriminatorParent && context.discriminatorValue) {
        const name = pascalCase(
            `${context.discriminatorParent}_${context.discriminatorValue}`,
            { normalize: true },
        );
        return validVarName(name);
    }
    const name = pascalCase(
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
    );
    return validVarName(name);
}
