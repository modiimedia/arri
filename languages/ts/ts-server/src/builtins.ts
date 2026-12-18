import { a } from '@arrirpc/schema';
import type { AppDefinition } from '@arrirpc/type-defs';

import { defineRpc, Rpc } from './rpc';

export interface BuiltInContext {
    getAppDefinition(): AppDefinition;
}

/**
 * Procedures defined by the spec, served by every app on every transport. Their names use the
 * reserved `arri.` prefix, so they can't collide with application procedures, and they are not
 * listed by `ArriApp.getRpcs()`.
 */
export function createBuiltInRpcs(
    context: BuiltInContext,
): Map<string, Rpc<any, any>> {
    return new Map<string, Rpc<any, any>>([
        [
            'arri.describe',
            defineRpc({
                description: 'Returns the app definition',
                input: undefined,
                output: a.any(),
                handler: () => context.getAppDefinition(),
            }),
        ],
    ]);
}
