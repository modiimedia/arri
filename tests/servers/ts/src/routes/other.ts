import { a } from '@arrirpc/schema';
import { defineRpc, defineService } from '@arrirpc/server';

const DefaultPayload = a.object('DefaultPayload', {
    message: a.string(),
});

/**
 * Registered by hand rather than discovered from a .rpc.ts file
 */
export const manualTestService = defineService('tests.nested', {
    emptyParamsRequest: defineRpc({
        input: undefined,
        output: DefaultPayload,
        handler() {
            return {
                message: 'ok',
            };
        },
    }),
    emptyResponseRequest: defineRpc({
        input: DefaultPayload,
        output: undefined,
        handler() {},
    }),
});
