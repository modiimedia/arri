import { Schema } from '@arrirpc/codegen-utils';

import { GeneratorContext, isNullableType, SwiftProperty } from './_common';

export function swiftAnyFromSchema(
    schema: Schema,
    context: GeneratorContext,
): SwiftProperty {
    const isNullable = isNullableType(schema, context);
    const defaultValue = context.isOptional ? '' : 'JSON.null';
    return {
        typeName: context.isOptional ? 'JSON?' : 'JSON',
        defaultValue: defaultValue,
        isNullable,
        canBeQueryString: false,
        hasRequiredRef: false,
        fromJsonTemplate(input, target) {
            if (context.isOptional) {
                return `        ${target} = ${input}`;
            }
            return `        ${target} = ${input} ?? .null`;
        },
        toJsonTemplate(input, target) {
            if (context.isOptional) {
                return `        ${target} += ${input}!.toJSONString()`;
            }
            return `        ${target} += ${input}.toJSONString()`;
        },
        toQueryPartTemplate(_, __, ___) {
            return `        print("[WARNING] any's cannot be serialized to query params. Skipping field at ${context.instancePath}.")`;
        },
        content: '',
    };
}
