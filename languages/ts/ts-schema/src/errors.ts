export interface ValueError {
    /**
     * Error message
     */
    message: string;
    /**
     * A JSON Pointer ([RFC 6901](https://datatracker.ietf.org/doc/html/rfc6901)) pointing to where in the input is invalid
     */
    instancePath: string;
    /**
     * A JSON Pointer ([RFC 6901](https://datatracker.ietf.org/doc/html/rfc6901)) pointing to the part of the schema that rejected the input
     */
    schemaPath?: string;
    /**
     * Arbitrary data that can be included with the error
     */
    data?: any;
}

export function isValueError(input: unknown): input is ValueError {
    if (typeof input !== 'object' || !input) {
        return false;
    }
    return (
        'message' in input &&
        typeof input.message === 'string' &&
        (typeof (input as any).instancePath === 'undefined' ||
            typeof (input as any).instancePath === 'string') &&
        (typeof (input as any).schemaPath === 'undefined' ||
            typeof (input as any).schemaPath === 'string')
    );
}

export function errorMessageFromErrors(errors: ValueError[]) {
    if (errors.length === 0) {
        return `Input failed validation`;
    }
    if (errors.length === 1) {
        return errors[0]!.message;
    }
    let propStr = '[';
    for (let i = 0; i < errors.length; i++) {
        const err = errors[i]!;
        if (i > 0) {
            propStr += ', ';
        }
        propStr += err.instancePath;
    }
    propStr += ']';
    return `Invalid input. Affected properties ${propStr}.`;
}

/**
 * Marks every ValidationException, from any copy of `@arrirpc/schema` (e.g. when two versions are
 * installed), so `instanceof ValidationException` holds across copies where a prototype check alone
 * wouldn't.
 */
const VALIDATION_EXCEPTION_BRAND = Symbol.for(
    '@arrirpc/schema.ValidationException',
);

export class ValidationException extends Error {
    /**
     * True for a ValidationException from any copy of `@arrirpc/schema`. Subclasses check their own
     * prototype as usual.
     */
    static override [Symbol.hasInstance](value: unknown): boolean {
        if (this !== ValidationException) {
            return Function.prototype[Symbol.hasInstance].call(this, value);
        }
        return (
            typeof value === 'object' &&
            value !== null &&
            (value as Record<symbol, unknown>)[VALIDATION_EXCEPTION_BRAND] ===
                true
        );
    }

    errors: ValueError[];

    constructor(options: { message?: string; errors: ValueError[] }) {
        super(options.message ?? errorMessageFromErrors(options.errors));
        this.errors = options.errors;
    }
}

Object.defineProperty(
    ValidationException.prototype,
    VALIDATION_EXCEPTION_BRAND,
    { value: true },
);

export function isValidationException(
    input: unknown,
): input is ValidationException {
    return input instanceof ValidationException;
}
