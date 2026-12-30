import { describe, test } from 'vitest';

import { a } from '../_index';
import { compile, debugCodeOutput } from '../compile';
import { integerStringPattern } from '../lib/numberConstants';
import {
    coercionTestSuites,
    parsingTestSuites,
    validationTestSuites,
} from '../testSuites';
import { createParsingTemplate } from './parse';

test('shares one integer pattern across 64-bit fields and array elements', () => {
    const schema = a.object({
        signed: a.int64(),
        unsigned: a.array(a.uint64()),
    });
    for (const coerce of [false, true]) {
        const code = createParsingTemplate('input', schema, coerce);
        expect(code.split(integerStringPattern.toString())).toHaveLength(2);
        expect(code.indexOf(integerStringPattern.toString())).toBeLessThan(
            code.indexOf('JSON.parse'),
        );
    }
});

test('omits the integer pattern when no 64-bit integer is parsed', () => {
    const code = createParsingTemplate('input', a.object({ id: a.int32() }));
    expect(code).not.toContain(integerStringPattern.toString());
});

for (const key of Object.keys(validationTestSuites)) {
    const suite = validationTestSuites[key]!;
    describe(key, () => {
        const Compiled = compile(suite.schema);
        for (let i = 0; i < suite.goodInputs.length; i++) {
            test(`${key} -> good input -> ${i + 1}`, () => {
                const input = suite.goodInputs[i];
                const result = Compiled.parse(input);
                if (!result.ok) console.log(result.error);
                expect(result.ok).toBe(true);
                if (!result.ok) return;
                // undefined fields and unknown keys get stripped so compare against the non-compiled parser
                expect(result.value).toStrictEqual(
                    a.parseUnsafe(suite.schema, input),
                );
                if (typeof input === 'object' && input !== null) {
                    const json = Compiled.serializeUnsafe(input);
                    expect(Compiled.parseUnsafe(json)).toStrictEqual(
                        result.value,
                    );
                }
            });
        }
        for (let i = 0; i < suite.badInputs.length; i++) {
            test(`${key} -> bad input -> ${i + 1}`, () => {
                const input = suite.badInputs[i];
                expect(Compiled.parse(input).ok).toBe(false);
                expect(a.parse(suite.schema, input).ok).toBe(false);
            });
        }
    });
}

describe('parsing test suites', () => {
    for (const key of Object.keys(parsingTestSuites)) {
        const suite = parsingTestSuites[key]!;
        describe(key, () => {
            let Compiled: ReturnType<typeof compile<any, true>>;
            try {
                Compiled = compile(suite.schema, true);
            } catch (err) {
                debugCodeOutput({
                    parse: ({ code, schema }) => {
                        console.log('code = ', code);
                        console.log('schema = ', schema);
                    },
                });
                try {
                    compile(suite.schema);
                } catch (_) {
                    // already logged above
                }
                debugCodeOutput({});
                throw err;
            }
            for (let i = 0; i < suite.goodInputs.length; i++) {
                test(`${key} -> good input -> ${i + 1}`, () => {
                    const input = suite.goodInputs[i];
                    const expectedResult = suite.expectedResults[i];
                    const actualResult = Compiled.parse(input);
                    if (!actualResult.ok) {
                        console.log(Compiled.compiledCode.parse);
                        console.log(input, 'Should parse');
                        console.log(actualResult.error);
                    }
                    expect(actualResult.ok).toBe(true);
                    if (!actualResult.ok) return;
                    const serializedResult = Compiled.serialize(
                        actualResult.value,
                    );
                    if (!serializedResult.ok) {
                        console.error('code', Compiled.compiledCode.serialize);
                        console.error(`input`, actualResult.value);
                        console.error('error', serializedResult.error);
                    }
                    expect(serializedResult.ok).toBe(true);
                    if (!serializedResult.ok) return;
                    expect(actualResult.value).toStrictEqual(expectedResult);
                    expect(
                        Compiled.parseUnsafe(serializedResult.value),
                    ).toStrictEqual(expectedResult);
                    expect(actualResult.value).toStrictEqual(
                        a.parseUnsafe(suite.schema, input),
                    );
                });
            }
            for (let i = 0; i < suite.badInputs.length; i++) {
                test(`${key} -> bad input -> ${i + 1}`, () => {
                    const input = suite.badInputs[i];
                    const result = Compiled.parse(input);
                    if (result.ok) {
                        console.log(Compiled.compiledCode.parse);
                        console.log(input, 'Should NOT parse');
                    }
                    expect(result.ok).toBe(false);
                });
            }
        });
    }
});

describe('coercion test suites', () => {
    for (const key of Object.keys(coercionTestSuites)) {
        const suite = coercionTestSuites[key]!;
        describe(key, () => {
            const Compiled = compile(suite.schema);
            for (let i = 0; i < suite.goodInputs.length; i++) {
                test(`${key} -> good input -> ${i + 1}`, () => {
                    const input = suite.goodInputs[i];
                    const expectedResult = suite.expectedResults[i];
                    const actualResult = Compiled.coerce(input);
                    if (!actualResult.ok) {
                        console.log({
                            schema: suite.schema,
                            input: input,
                            inputIndex: i,
                            errors: actualResult.error,
                        });
                        console.log(input, 'Should coerce');
                    }
                    expect(actualResult.ok).toBe(true);
                    if (!actualResult.ok) return;
                    const serializedResult = Compiled.serialize(
                        actualResult.value,
                    );
                    expect(serializedResult.ok).toBe(true);
                    if (!serializedResult.ok) return;
                    expect(actualResult.value).toStrictEqual(expectedResult);
                    expect(
                        Compiled.coerceUnsafe(serializedResult.value),
                    ).toStrictEqual(expectedResult);
                    expect(actualResult.value).toStrictEqual(
                        a.coerceUnsafe(suite.schema, input),
                    );
                });
            }
            for (let i = 0; i < suite.badInputs.length; i++) {
                test(`${key} -> bad input -> ${i}`, () => {
                    const input = suite.badInputs[i];
                    const result = Compiled.coerce(input);
                    if (result.ok) {
                        console.log({
                            schema: suite.schema,
                            input: input,
                            inputIndex: i,
                            result: result.value,
                        });
                        console.log(input, 'Should NOT coerce');
                    }
                    expect(result.ok).toBe(false);
                });
            }
        });
    }
});

it('parses floats', () => {
    const Compiled = a.compile(a.number());
    expect(Compiled.parseUnsafe('1')).toBe(1);
    expect(Compiled.parseUnsafe(1)).toBe(1);
    expect(Compiled.parseUnsafe('1500.5')).toBe(1500.5);
    expect(Compiled.parse('hello world').ok).toBe(false);
    expect(Compiled.parse(true).ok).toBe(false);
});

it('parses ints', () => {
    const Compiled = a.compile(a.uint32());
    expect(Compiled.parseUnsafe('1')).toBe(1);
    expect(Compiled.parseUnsafe(1)).toBe(1);
    expect(Compiled.parse('1500.5').ok).toBe(false);
    expect(Compiled.parse(-100).ok).toBe(false);
    expect(Compiled.parse(true).ok).toBe(false);
});

it('parses timestamps', () => {
    const val = new Date();
    const Compiled = a.compile(a.timestamp());
    expect(Compiled.parseUnsafe(val).getTime()).toBe(val.getTime());
    expect(Compiled.parseUnsafe(val.toISOString()).getTime()).toBe(
        val.getTime(),
    );
});

it('parses arrays', () => {
    const CompiledSimple = a.compile(a.array(a.int8()));
    expect(CompiledSimple.parseUnsafe([1, 2, 3, 4, 5])).toStrictEqual([
        1, 2, 3, 4, 5,
    ]);
});

it('respects the strict option', () => {
    const LooseSchema = a.compile(
        a.object({
            id: a.string(),
            name: a.string(),
        }),
    );
    const StrictSchema = a.compile(
        a.object(
            {
                id: a.string(),
                name: a.string(),
            },
            { isStrict: true },
        ),
    );
    const input = {
        id: '',
        name: '',
    };
    const inputWithAdditionalFields = {
        id: '',
        name: '',
        description: '',
    };
    expect(LooseSchema.parse(input).ok).toBe(true);
    expect(LooseSchema.parse(inputWithAdditionalFields).ok).toBe(true);
    expect(StrictSchema.parse(input).ok).toBe(true);
    expect(StrictSchema.parse(inputWithAdditionalFields).ok).toBe(false);
});

it('parses discriminated unions', () => {
    const Schema = a.discriminator('eventType', {
        POST_CREATED: a.object({
            id: a.string(),
            date: a.timestamp(),
        }),
        POST_UPDATED: a.object({
            id: a.string(),
            date: a.timestamp(),
            data: a.object({
                title: a.string(),
                description: a.string(),
            }),
        }),
        POST_DELETED: a.object({
            id: a.string(),
            date: a.timestamp(),
            deletionReason: a.string(),
        }),
    });
    type Schema = a.infer<typeof Schema>;
    const inputs: Schema[] = [
        {
            eventType: 'POST_CREATED',
            id: '1',
            date: new Date(),
        },
        {
            eventType: 'POST_UPDATED',
            id: '2',
            date: new Date(),
            data: {
                title: 'Hello World',
                description: 'Hello World!',
            },
        },
        {
            eventType: 'POST_DELETED',
            id: '3',
            date: new Date(),
            deletionReason: '',
        },
    ];
    const CompiledValidator = a.compile(Schema);
    for (const input of inputs) {
        expect(CompiledValidator.parseUnsafe(input)).toStrictEqual(input);
        expect(
            CompiledValidator.parseUnsafe(
                CompiledValidator.serializeUnsafe(input),
            ),
        ).toStrictEqual(input);
    }
});

it('returns expected amount of errors', () => {
    const Schema = a.object({
        string: a.string(),
        bool: a.boolean(),
        int64: a.int64(),
        object: a.object({
            timestamp: a.timestamp(),
            bool: a.boolean(),
            array: a.array(a.boolean()),
        }),
    });
    type Schema = a.infer<typeof Schema>;
    const $$Schema = a.compile(Schema);
    const goodInput: Schema = {
        string: '',
        bool: false,
        int64: 1000n,
        object: {
            timestamp: new Date(),
            bool: true,
            array: [true, false, false],
        },
    };
    let result = $$Schema.parse(goodInput);
    expect(result.ok).toBe(true);
    const badInput = {
        string: true,
        bool: 'false',
        int64: 'hello world',
        object: {
            timestamp: false,
            bool: 'true',
            array: [true, false, 1],
        },
    };
    result = $$Schema.parse(badInput);
    expect(result.ok).toBe(false);
    if (!result.ok) {
        expect(result.error.length).toBe(6);
        expect(result.error[0]?.instancePath).toBe('/string');
        expect(result.error[1]?.instancePath).toBe('/bool');
        expect(result.error[2]?.instancePath).toBe('/int64');
        expect(result.error[3]?.instancePath).toBe('/object/timestamp');
        expect(result.error[4]?.instancePath).toBe('/object/bool');
        expect(result.error[5]?.instancePath).toBe('/object/array/[i]');
    }
});
