import { describe, expect, test } from 'vitest';

import { isValidationException, ValidationException } from './errors';

// the same module loaded again, as when two copies of @arrirpc/schema are installed
// (a variable, so TypeScript doesn't try to resolve the query string)
const copyPath = './errors?copy';
const copy = (await import(
    /* @vite-ignore */ copyPath
)) as typeof import('./errors');

describe('ValidationException from another copy of the package', () => {
    test('is still a ValidationException', () => {
        expect(copy.ValidationException).not.toBe(ValidationException);
        const err = new copy.ValidationException({ errors: [] });
        expect(err instanceof ValidationException).toBe(true);
        expect(isValidationException(err)).toBe(true);
    });

    test('subclasses check their own prototype', () => {
        class CustomException extends ValidationException {}
        const custom = new CustomException({ errors: [] });
        expect(custom instanceof ValidationException).toBe(true);
        expect(custom instanceof CustomException).toBe(true);
        expect(
            new ValidationException({ errors: [] }) instanceof CustomException,
        ).toBe(false);
    });

    test('other values are not', () => {
        for (const value of [new Error('x'), { errors: [] }, null]) {
            expect(isValidationException(value)).toBe(false);
        }
    });
});
