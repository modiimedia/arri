import { a } from '@arrirpc/schema';
import { defineRpc } from '@arrirpc/server';

export default defineRpc({
    description:
        'Responds with what the server knows about the call: its custom headers, client version, transport and connection.',
    input: undefined,
    output: a.object('CallInfo', {
        transport: a.string(),
        connectionId: a.string(),
        clientVersion: a.nullable(a.string()),
        headers: a.record(a.string()),
    }),
    handler(_, call) {
        return {
            transport: call.transport,
            connectionId: call.connectionId,
            clientVersion: call.clientVersion ?? null,
            headers: Object.fromEntries(call.headers),
        };
    },
});
