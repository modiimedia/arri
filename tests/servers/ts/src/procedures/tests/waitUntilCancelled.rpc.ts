import { defineRpc } from '@arrirpc/server';

import { trackCall } from '../../lib/callTracker';

export default defineRpc({
    description:
        'Never responds: waits until the call is cancelled. Tracked by its x-tracking-id header. Use it to test timeouts.',
    input: undefined,
    output: undefined,
    async handler(_, call) {
        const finish = trackCall(call);
        try {
            await new Promise<void>((resolve) => {
                if (call.signal.aborted) return resolve();
                call.signal.addEventListener('abort', () => resolve(), {
                    once: true,
                });
            });
        } finally {
            finish();
        }
    },
});
