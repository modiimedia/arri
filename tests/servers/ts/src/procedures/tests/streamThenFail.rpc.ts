import { a } from '@arrirpc/schema';
import { defineError, defineOutStreamRpc } from '@arrirpc/server';

export default defineOutStreamRpc({
    description:
        'Sends itemCount items, then fails with FAILED_PRECONDITION. Clients should not reconnect.',
    input: a.object('StreamThenFailParams', {
        itemCount: a.uint8(),
    }),
    output: a.object('StreamThenFailResponse', {
        index: a.uint8(),
    }),
    async *handler(input) {
        for (let index = 0; index < input.itemCount; index++) yield { index };
        throw defineError('FAILED_PRECONDITION', {
            message: 'failed partway through the stream',
            data: { sent: input.itemCount },
        });
    },
});
