import { ArriClientError, toClientError } from './errors';

// the same module loaded again, as when two copies of @arrirpc/client are installed
// (a variable, so TypeScript doesn't try to resolve the query string)
const copyPath = './errors?copy';
const copy = (await import(
    /* @vite-ignore */ copyPath
)) as typeof import('./errors');

describe('ArriClientError from another copy of the package', () => {
    test('is still an ArriClientError', () => {
        expect(copy.ArriClientError).not.toBe(ArriClientError);
        const err = new copy.ArriClientError('UNAUTHENTICATED');
        expect(err instanceof ArriClientError).toBe(true);
        // and isn't wrapped as a CONNECTION_ERROR
        expect(toClientError(err)).toBe(err);
    });

    test('subclasses check their own prototype', () => {
        class CustomError extends ArriClientError {}
        expect(new CustomError('NOT_FOUND') instanceof ArriClientError).toBe(
            true,
        );
        expect(new CustomError('NOT_FOUND') instanceof CustomError).toBe(true);
        expect(new ArriClientError('NOT_FOUND') instanceof CustomError).toBe(
            false,
        );
    });

    test('other values are not', () => {
        for (const value of [
            new Error('x'),
            { code: 'NOT_FOUND', message: 'x' },
            null,
            undefined,
            'NOT_FOUND',
        ]) {
            expect(value instanceof ArriClientError).toBe(false);
        }
    });
});
