import { a } from '@arrirpc/schema';

export const FailingStreamItem = a.object('FailingStreamItem', {
    index: a.uint32(),
    fail: a.boolean(),
});
