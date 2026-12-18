import { a } from '@arrirpc/schema';
import { defineInStreamRpc } from '@arrirpc/server';

import { ChatMessage } from './streamMessages.rpc';

export default defineInStreamRpc({
    description:
        'Collects a stream of chat messages and responds with all of them once the input ends',
    input: ChatMessage,
    output: a.object('UploadChatMessagesResult', {
        count: a.uint32(),
        messages: a.array(ChatMessage),
    }),
    async handler(input) {
        const messages: ChatMessage[] = [];
        for await (const message of input) {
            messages.push(message);
        }
        return { count: messages.length, messages };
    },
});
