import { defineError, RpcCall } from '@arrirpc/server';

export type TrackedCallStatus = 'running' | 'aborted' | 'completed';

const statuses = new Map<string, TrackedCallStatus>();

/**
 * Records a call under its `x-tracking-id` header so tests can ask the server, through
 * `tests.getCallStatus`, whether the handler finished or was aborted. Call the returned function from
 * the handler's `finally` block.
 */
export function trackCall(call: RpcCall): () => void {
    const trackingId = call.headers.get('x-tracking-id');
    if (!trackingId) {
        throw defineError('BAD_REQUEST', {
            message: "Missing 'x-tracking-id' header",
        });
    }
    statuses.set(trackingId, 'running');
    return () =>
        statuses.set(trackingId, call.signal.aborted ? 'aborted' : 'completed');
}

export function getTrackedCallStatus(
    trackingId: string,
): TrackedCallStatus | undefined {
    return statuses.get(trackingId);
}
