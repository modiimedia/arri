import { a } from '@arrirpc/schema';
import { defineOutStreamRpc } from '@arrirpc/server';

import { trackCall } from '../../lib/callTracker';

export default defineOutStreamRpc({
    description:
        'Sends an item every 10ms until the call is cancelled. Tracked by its x-tracking-id header.',
    input: undefined,
    output: a.object('StreamUntilCancelledResponse', {
        index: a.uint32(),
    }),
    async *handler(_, call) {
        const finish = trackCall(call);
        try {
            for (let index = 0; !call.signal.aborted; index++) {
                yield { index };
                await new Promise((resolve) => setTimeout(resolve, 10));
            }
        } finally {
            finish();
        }
    },
});
