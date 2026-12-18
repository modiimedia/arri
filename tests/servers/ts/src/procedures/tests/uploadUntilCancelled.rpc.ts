import { a } from '@arrirpc/schema';
import { defineInStreamRpc } from '@arrirpc/server';

import { trackCall } from '../../lib/callTracker';

export default defineInStreamRpc({
    description:
        'Counts the items it receives until the input ends. Tracked by its x-tracking-id header.',
    input: a.object('UploadUntilCancelledItem', {
        index: a.uint32(),
    }),
    output: a.object('UploadUntilCancelledResponse', {
        count: a.uint32(),
    }),
    async handler(input, call) {
        const finish = trackCall(call);
        try {
            let count = 0;
            for await (const _ of input) count++;
            return { count };
        } finally {
            finish();
        }
    },
});
