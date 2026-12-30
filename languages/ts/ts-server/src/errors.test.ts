import { describe, expect, test } from 'vitest';

import { ArriError } from './errors';

// the same module loaded again, as when two copies of @arrirpc/server are installed
// (a variable, so TypeScript doesn't try to resolve the query string)
const copyPath = './errors?copy';
const copy = (await import(
    /* @vite-ignore */ copyPath
)) as typeof import('./errors');

describe('ArriError from another copy of the package', () => {
    test('is still an ArriError, so it is sent as is rather than as INTERNAL', () => {
        expect(copy.ArriError).not.toBe(ArriError);
        const err = new copy.ArriError('UNAUTHENTICATED');
        expect(err instanceof ArriError).toBe(true);
        expect(ArriError.fromUnknown(err)).toBe(err);
    });

    test('subclasses check their own prototype', () => {
        class CustomError extends ArriError {}
        expect(new CustomError('NOT_FOUND') instanceof ArriError).toBe(true);
        expect(new CustomError('NOT_FOUND') instanceof CustomError).toBe(true);
        expect(new ArriError('NOT_FOUND') instanceof CustomError).toBe(false);
    });

    test('other values are not', () => {
        for (const value of [
            new Error('x'),
            { code: 'NOT_FOUND', message: 'x' },
            null,
            'NOT_FOUND',
        ]) {
            expect(value instanceof ArriError).toBe(false);
        }
    });
});
