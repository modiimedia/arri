import { a } from '@arrirpc/schema';
import { defineError, defineOutStreamRpc } from '@arrirpc/server';

const usedTokens = new Set<string>();

export default defineOutStreamRpc({
    description:
        'Each x-test-header value works once. Sends 10 messages, then fails with UNAVAILABLE. A client that reconnects has to send a new value, so it must resolve its headers again.',
    input: undefined,
    output: a.object('StreamRetryWithNewCredentialsResponse', {
        message: a.string(),
    }),
    async *handler(_, call) {
        const token = call.headers.get('x-test-header');
        if (!token) throw defineError('UNAUTHENTICATED');
        if (usedTokens.has(token)) {
            throw defineError('PERMISSION_DENIED', {
                message: 'Token has expired',
            });
        }
        usedTokens.add(token);
        for (let i = 0; i < 10; i++) yield { message: 'ok' };
        throw defineError('UNAVAILABLE', {
            message: 'the server is restarting',
        });
    },
});
