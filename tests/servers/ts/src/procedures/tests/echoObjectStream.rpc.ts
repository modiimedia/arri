import { defineDuplexStreamRpc } from '@arrirpc/server';

import { ObjectWithEveryType } from './sendObject.rpc';

export default defineDuplexStreamRpc({
    description: 'Sends back every object it receives, as it receives it',
    input: ObjectWithEveryType,
    output: ObjectWithEveryType,
    async *handler(input) {
        for await (const item of input) {
            yield item;
        }
    },
});
