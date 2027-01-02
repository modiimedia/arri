import { defineOutStreamRpc } from '@arrirpc/server';
import { randomUUID } from 'crypto';

import { ChatMessage } from './streamMessages.rpc';

export default defineOutStreamRpc({
    description: 'Sends ten messages, then ends the stream',
    input: undefined,
    output: ChatMessage,
    async *handler() {
        for (let i = 0; i < 10; i++) {
            yield {
                id: randomUUID(),
                channelId: '1',
                date: new Date(),
                messageType: 'TEXT' as const,
                text: 'hello world',
                userId: randomUUID(),
            };
        }
    },
});
