import { a } from '@arrirpc/schema';
import { defineOutStreamRpc } from '@arrirpc/server';

export default defineOutStreamRpc({
    description:
        'Sends one message, waits pauseMs, then sends another and ends. With a pause several heartbeat intervals long, it checks that heartbeats keep an idle stream open.',
    input: a.object('StreamWithPauseParams', {
        pauseMs: a.uint32(),
    }),
    output: a.object('StreamWithPauseResponse', {
        index: a.uint8(),
    }),
    async *handler(input, call) {
        yield { index: 0 };
        await new Promise<void>((resolve) => {
            const timer = setTimeout(resolve, input.pauseMs);
            call.signal.addEventListener('abort', () => {
                clearTimeout(timer);
                resolve();
            });
        });
        if (call.signal.aborted) return;
        yield { index: 1 };
    },
});
