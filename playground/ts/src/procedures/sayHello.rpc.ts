import { a } from '@arrirpc/schema';
import { defineRpc } from '@arrirpc/server';

export default defineRpc({
    input: a.object('SayHelloParams', {
        name: a.string(),
    }),
    output: a.object('SayHelloResponse', {
        message: a.string(),
    }),
    handler(input) {
        return {
            message: `Hello ${input.name}`,
        };
    },
});
