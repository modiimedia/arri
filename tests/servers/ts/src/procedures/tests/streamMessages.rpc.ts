import { a } from "@arrirpc/schema";
import { defineOutStreamRpc } from "@arrirpc/server";
import { faker } from "@faker-js/faker";
import { randomUUID } from "crypto";

export const ChatMessageParams = a.object("ChatMessageParams", {
    channelId: a.string(),
});

const ChatMessageBase = a.object({
    id: a.string(),
    channelId: a.string(),
    userId: a.string(),
    date: a.timestamp(),
});

export const ChatMessage = a.discriminator("ChatMessage", "messageType", {
    TEXT: a.extend(
        ChatMessageBase,
        a.object({
            text: a.string(),
        }),
    ),
    IMAGE: a.extend(
        ChatMessageBase,
        a.object({
            image: a.string(),
        }),
    ),
    URL: a.extend(
        ChatMessageBase,
        a.object({
            url: a.string(),
        }),
    ),
});

export type ChatMessage = a.infer<typeof ChatMessage>;

function sleep(ms: number) {
    return new Promise((resolve) => setTimeout(resolve, ms));
}

export function randomChatMessage(channelId: string): ChatMessage {
    const userId = randomUUID();
    const now = new Date();
    const type = faker.helpers.arrayElement(['TEXT', 'IMAGE', 'URL'] as const);
    switch (type) {
        case 'TEXT':
            return {
                id: randomUUID(),
                messageType: 'TEXT',
                userId,
                channelId,
                date: now,
                text: faker.lorem.words(),
            };
        case 'IMAGE':
            return {
                id: randomUUID(),
                messageType: 'IMAGE',
                channelId,
                userId,
                date: now,
                image: faker.image.url(),
            };
        case 'URL':
            return {
                id: randomUUID(),
                messageType: 'URL',
                channelId,
                userId,
                date: now,
                url: faker.internet.url(),
            };
    }
}

export default defineOutStreamRpc({
    description: 'Streams random chat messages until the client cancels',
    input: ChatMessageParams,
    output: ChatMessage,
    async *handler(input, call) {
        while (!call.signal.aborted) {
            yield randomChatMessage(input.channelId);
            await sleep(1);
        }
    },
});
