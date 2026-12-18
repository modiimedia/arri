import { ArriError } from './errors';
import { defineRpc, Rpc } from './rpc';

/**
 * Procedures defined by the spec, served by every app on every transport. Their names use the
 * reserved `arri.` prefix, so they can't collide with application procedures, and they are not
 * listed by `ArriApp.getRpcs()`.
 */
export function createBuiltInRpcs(): Map<string, Rpc<any, any>> {
    return new Map<string, Rpc<any, any>>([
        [
            'arri.describe',
            defineRpc<undefined, undefined>({
                description:
                    'Returns the app definition. Not implemented until the transport-agnostic definition format is settled.',
                input: undefined,
                output: undefined,
                handler() {
                    throw new ArriError('UNIMPLEMENTED', {
                        message: 'arri.describe is not implemented yet',
                    });
                },
            }),
        ],
    ]);
}
