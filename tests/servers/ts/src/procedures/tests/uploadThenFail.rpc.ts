import { a } from '@arrirpc/schema';
import { defineError, defineInStreamRpc } from '@arrirpc/server';

import { FailingStreamItem } from '../../lib/failingStreamItem';

export default defineInStreamRpc({
    description:
        'Counts the items it receives, failing with FAILED_PRECONDITION on the first item marked fail, while the client may still be sending.',
    input: FailingStreamItem,
    output: a.object('UploadThenFailResponse', {
        count: a.uint32(),
    }),
    async handler(input) {
        let count = 0;
        for await (const item of input) {
            if (item.fail) {
                throw defineError('FAILED_PRECONDITION', {
                    message: `item ${item.index} was marked to fail`,
                    data: { index: item.index },
                });
            }
            count++;
        }
        return { count };
    },
});
