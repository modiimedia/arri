import { Result } from '@arrirpc/core';
import { a, ASchema, ValueError } from '@arrirpc/schema';

import { MiddlewareChain } from './middleware';
import { Rpc } from './rpc';

/**
 * A schema with its validation functions resolved. Codecs work against this rather than calling
 * `a.*` directly so core can swap in compiled validators where the runtime allows it.
 *
 * `a.compile()` returns an object with this exact shape, and so does {@link interpreted}.
 */
export interface PreparedSchema<T = any> {
    readonly schema: ASchema<T>;
    validate(input: unknown): input is T;
    /**
     * Parse a JSON string or the result of `JSON.parse()`
     */
    parse(input: unknown): Result<T, ValueError[]>;
    /**
     * Serialize to JSON. Does not validate.
     */
    serialize(input: T): Result<string, ValueError[]>;
    /**
     * Describe why `input` fails validation. Only called on the failure path.
     */
    errors(input: unknown): ValueError[];
}

/**
 * - `auto`: compile when the runtime supports `new Function()`, otherwise interpret
 * - `compiled`: always compile. Throws on runtimes that forbid eval.
 * - `interpreted`: never compile
 */
export type ValidatorMode = 'auto' | 'compiled' | 'interpreted';

export function prepareSchema<T>(
    schema: ASchema<T>,
    mode: ValidatorMode,
): PreparedSchema<T> {
    switch (mode) {
        case 'interpreted':
            return interpreted(schema);
        case 'compiled':
            return compiled(schema);
        case 'auto':
            if (!canEval()) return interpreted(schema);
            try {
                return compiled(schema);
            } catch {
                return interpreted(schema);
            }
        default:
            mode satisfies never;
            return interpreted(schema);
    }
}

function compiled<T>(schema: ASchema<T>): PreparedSchema<T> {
    const validator = a.compile(schema);
    return {
        schema,
        validate: validator.validate,
        parse: validator.parse,
        serialize: validator.serialize,
        errors: (input) => a.errors(schema, input),
    };
}

function interpreted<T>(schema: ASchema<T>): PreparedSchema<T> {
    return {
        schema,
        validate: (input): input is T => a.validate(schema, input),
        parse: (input) => a.parse(schema, input),
        serialize: (input) => a.serialize(schema, input),
        errors: (input) => a.errors(schema, input),
    };
}

let evalSupported: boolean | undefined;

/**
 * Some runtimes (e.g. Cloudflare Workers) forbid `eval` and `new Function()`.
 */
export function canEval(): boolean {
    if (typeof evalSupported === 'undefined') {
        try {
            evalSupported = new Function('return true')() === true;
        } catch {
            evalSupported = false;
        }
    }
    return evalSupported;
}

/**
 * A registered procedure plus its prepared schemas. Schemas are prepared the first time a call
 * needs them so importing an app just to read its definition never pays for compilation.
 */
export class PreparedRpc {
    private _input: PreparedSchema | null | undefined;
    private _output: PreparedSchema | null | undefined;

    constructor(
        readonly rpc: Rpc<any, any>,
        private readonly mode: ValidatorMode,
        /** The middleware that wraps every call to this procedure, outermost first */
        readonly middleware: MiddlewareChain,
    ) {}

    get input(): PreparedSchema | undefined {
        if (typeof this._input === 'undefined') {
            this._input = this.rpc.input
                ? prepareSchema(this.rpc.input, this.mode)
                : null;
        }
        return this._input ?? undefined;
    }

    get output(): PreparedSchema | undefined {
        if (typeof this._output === 'undefined') {
            this._output = this.rpc.output
                ? prepareSchema(this.rpc.output, this.mode)
                : null;
        }
        return this._output ?? undefined;
    }
}
