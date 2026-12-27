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
                if (!result.success) console.log(result.errors);
                expect(result.success).toBe(true);
                if (!result.success) return;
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
                expect(Compiled.parse(input).success).toBe(false);
                expect(a.parse(suite.schema, input).success).toBe(false);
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
                    if (!actualResult.success) {
                        console.log(Compiled.compiledCode.parse);
                        console.log(input, 'Should parse');
                        console.log(actualResult.errors);
                    }
                    expect(actualResult.success).toBe(true);
                    if (!actualResult.success) return;
                    const serializedResult = Compiled.serialize(
                        actualResult.value,
                    );
                    if (!serializedResult.success) {
                        console.error('code', Compiled.compiledCode.serialize);
                        console.error(`input`, actualResult.value);
                        console.error('error', serializedResult.errors);
                    }
                    expect(serializedResult.success).toBe(true);
                    if (!serializedResult.success) return;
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
                    if (result.success) {
                        console.log(Compiled.compiledCode.parse);
                        console.log(input, 'Should NOT parse');
                    }
                    expect(result.success).toBe(false);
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
                    if (!actualResult.success) {
                        console.log({
                            schema: suite.schema,
                            input: input,
                            inputIndex: i,
                            errors: actualResult.errors,
                        });
                        console.log(input, 'Should coerce');
                    }
                    expect(actualResult.success).toBe(true);
                    if (!actualResult.success) return;
                    const serializedResult = Compiled.serialize(
                        actualResult.value,
                    );
                    expect(serializedResult.success).toBe(true);
                    if (!serializedResult.success) return;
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
                    if (result.success) {
                        console.log({
                            schema: suite.schema,
                            input: input,
                            inputIndex: i,
                            result: result.value,
                        });
                        console.log(input, 'Should NOT coerce');
                    }
                    expect(result.success).toBe(false);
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
    expect(Compiled.parse('hello world').success).toBe(false);
    expect(Compiled.parse(true).success).toBe(false);
});

it('parses ints', () => {
    const Compiled = a.compile(a.uint32());
    expect(Compiled.parseUnsafe('1')).toBe(1);
    expect(Compiled.parseUnsafe(1)).toBe(1);
    expect(Compiled.parse('1500.5').success).toBe(false);
    expect(Compiled.parse(-100).success).toBe(false);
    expect(Compiled.parse(true).success).toBe(false);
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
    expect(LooseSchema.parse(input).success).toBe(true);
    expect(LooseSchema.parse(inputWithAdditionalFields).success).toBe(true);
    expect(StrictSchema.parse(input).success).toBe(true);
    expect(StrictSchema.parse(inputWithAdditionalFields).success).toBe(false);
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
    expect(result.success).toBe(true);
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
    expect(result.success).toBe(false);
    if (!result.success) {
        expect(result.errors.length).toBe(6);
        expect(result.errors[0]?.instancePath).toBe('/string');
        expect(result.errors[1]?.instancePath).toBe('/bool');
        expect(result.errors[2]?.instancePath).toBe('/int64');
        expect(result.errors[3]?.instancePath).toBe('/object/timestamp');
        expect(result.errors[4]?.instancePath).toBe('/object/bool');
        expect(result.errors[5]?.instancePath).toBe('/object/array/[i]');
    }
});
