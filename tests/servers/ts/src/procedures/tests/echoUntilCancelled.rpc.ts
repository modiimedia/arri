import { a } from '@arrirpc/schema';
import { defineDuplexStreamRpc } from '@arrirpc/server';

import { trackCall } from '../../lib/callTracker';

const Item = a.object('EchoUntilCancelledItem', {
    index: a.uint32(),
});

export default defineDuplexStreamRpc({
    description:
        'Sends back every item it receives until the input ends. Tracked by its x-tracking-id header.',
    input: Item,
    output: Item,
    async *handler(input, call) {
        const finish = trackCall(call);
        try {
            for await (const item of input) yield item;
        } finally {
            finish();
        }
    },
});
