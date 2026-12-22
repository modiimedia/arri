import { a } from '@arrirpc/schema';
import {
    defineError,
    defineOutStreamRpc,
    defineStreamItem,
} from '@arrirpc/server';

export default defineOutStreamRpc({
    description:
        'Sends items 0 to total - 1, each with its index as its msgId, failing with UNAVAILABLE after every perConnection items. A client that reconnects with the last msgId it received gets every item exactly once.',
    input: a.object('StreamResumableParams', {
        total: a.uint16(),
        perConnection: a.uint16(),
    }),
    output: a.object('StreamResumableResponse', {
        index: a.uint16(),
    }),
    async *handler(input, call) {
        let index =
            call.lastMsgId === undefined ? 0 : Number(call.lastMsgId) + 1;
        for (let sent = 0; index < input.total; index++, sent++) {
            if (sent === input.perConnection) {
                throw defineError('UNAVAILABLE', {
                    message: 'the server is restarting',
                });
            }
            yield defineStreamItem({ index }, { msgId: String(index) });
        }
    },
});
