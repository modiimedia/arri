import { isErrorCode } from '@arrirpc/core';
import { a } from '@arrirpc/schema';
import { defineError, defineRpc } from '@arrirpc/server';

type ErrorCode = Parameters<typeof defineError>[0];

export default defineRpc({
    description:
        'Responds with an error made from the input. Use it to test how clients surface errors.',
    input: a.object('SendErrorParams', {
        code: a.string(),
        message: a.string(),
        data: a.optional(a.any()),
    }),
    output: undefined,
    handler(input) {
        if (!isErrorCode(input.code)) {
            throw defineError('INVALID_INPUT', {
                message: `${input.code} is not a valid error code`,
            });
        }
        throw defineError(input.code as ErrorCode, {
            message: input.message,
            data: input.data,
        });
    },
});
