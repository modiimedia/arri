import { defineDuplexStreamRpc, defineError } from '@arrirpc/server';

import { FailingStreamItem } from '../../lib/failingStreamItem';

export default defineDuplexStreamRpc({
    description:
        'Sends back every item it receives, failing with FAILED_PRECONDITION on the first item marked fail, while the client may still be sending.',
    input: FailingStreamItem,
    output: FailingStreamItem,
    async *handler(input) {
        for await (const item of input) {
            if (item.fail) {
                throw defineError('FAILED_PRECONDITION', {
                    message: `item ${item.index} was marked to fail`,
                    data: { index: item.index },
                });
            }
            yield item;
        }
    },
});
