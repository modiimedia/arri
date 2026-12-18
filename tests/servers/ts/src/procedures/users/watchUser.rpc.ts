import { a } from "@arrirpc/schema";
import { defineOutStreamRpc } from "@arrirpc/server";

export const TestUserSettingsSchema = a.object(
    {
        notificationsEnabled: a.boolean(),
        preferredTheme: a.stringEnum(["dark-mode", "light-mode", "system"]),
    },
    {
        id: "UserSettings",
    },
);

export const TestUserPhotoSchema = a.object(
    {
        url: a.string(),
        width: a.number(),
        height: a.number(),
        bytes: a.int64(),
        nanoseconds: a.uint64({
            description: "When the photo was last updated in nanoseconds",
        }),
    },
    { id: "UserPhoto", description: "A profile picture" },
);

const TestUser = a.object({
    id: a.string(),
    role: a.stringEnum(["standard", "admin"]),
    photo: a.nullable(TestUserPhotoSchema),
    createdAt: a.timestamp(),
    numFollowers: a.int32(),
    settings: TestUserSettingsSchema,
    recentNotifications: a.array(
        a.discriminator("notificationType", {
            POST_LIKE: a.object({
                postId: a.string(),
                userId: a.string(),
            }),
            POST_COMMENT: a.object({
                postId: a.string(),
                userId: a.string(),
                commentText: a.string(),
            }),
        }),
    ),
    bookmarks: a.record(a.object({ postId: a.string(), userId: a.string() })),
    bio: a.optional(a.string()),
    metadata: a.record(a.any()),
    randomList: a.array(a.any()),
});

export type TestUser = a.infer<typeof TestUser>;

export default defineOutStreamRpc({
    description: 'Sends the user ten times, then ends the stream',
    input: a.object({
        userId: a.string(),
    }),
    output: TestUser,
    async *handler(input) {
        const user: TestUser = {
            id: input.userId,
            role: "standard",
            photo: null,
            createdAt: new Date(),
            numFollowers: 0,
            settings: {
                notificationsEnabled: false,
                preferredTheme: "dark-mode",
            },
            recentNotifications: [],
            bookmarks: {},
            bio: "Hello world",
            metadata: {},
            randomList: [],
        };
        for (let i = 0; i < 10; i++) {
            if (i > 0) await new Promise((resolve) => setTimeout(resolve, 10));
            yield user;
        }
    },
});
