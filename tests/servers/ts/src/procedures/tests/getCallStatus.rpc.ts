import { a } from '@arrirpc/schema';
import { defineRpc } from '@arrirpc/server';

import { getTrackedCallStatus } from '../../lib/callTracker';

const GetCallStatusResponse = a.object('GetCallStatusResponse', {
    status: a.enumerator(['unknown', 'running', 'aborted', 'completed']),
});

export default defineRpc({
    description:
        "Reports what happened to a tracked call's handler on the server. Tests use it to check that cancelling a call stops its handler.",
    input: a.object('GetCallStatusParams', {
        trackingId: a.string(),
    }),
    output: GetCallStatusResponse,
    handler(input): a.infer<typeof GetCallStatusResponse> {
        return {
            status: getTrackedCallStatus(input.trackingId) ?? 'unknown',
        };
    },
});
