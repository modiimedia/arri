import { a } from '@arrirpc/schema';
import { defineError, defineOutStreamRpc } from '@arrirpc/server';

export default defineOutStreamRpc({
    description:
        'Sends messageCount messages, then fails with UNAVAILABLE, as a server that is restarting would. Clients should reconnect, which starts the count over.',
    input: a.object('AutoReconnectParams', {
        messageCount: a.uint8(),
    }),
    output: a.object('AutoReconnectResponse', {
        count: a.uint8(),
        message: a.string(),
    }),
    async *handler(input) {
        for (let count = 1; count <= input.messageCount; count++) {
            yield { count, message: `Hello World ${count}` };
        }
        throw defineError('UNAVAILABLE', {
            message: 'the server is restarting',
        });
    },
});
