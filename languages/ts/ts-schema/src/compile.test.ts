import { StandardSchemaV1 } from '@standard-schema/spec';

import { a } from './_index';
import { CompiledValidatorCompiledCode, getCompiledParser } from './compile';
import { newValidationContext } from './schemas';

const User = a.object({
    id: a.string(),
    name: a.string(),
    email: a.nullable(a.string()),
    createdAt: a.timestamp(),
    updatedAt: a.timestamp(),
});
type User = a.infer<typeof User>;
const $$User = a.compile(User);
const $$UserWCompiledCode = a.compile(User, true);

it('Omits compiled code by default', () => {
    expect(typeof $$User.compiledCode === 'undefined').toBe(true);
    expect(typeof $$UserWCompiledCode.compiledCode === 'object').toBe(true);
    assertType<undefined>($$User.compiledCode);
    assertType<CompiledValidatorCompiledCode>($$UserWCompiledCode.compiledCode);
});

describe('standard-schema support', () => {
    it('properly infers types', async () => {
        assertType<StandardSchemaV1<User>>($$User);
        const result = await $$User['~standard'].validate('hello world');
        if (!result.issues) {
            assertType<User>(result.value);
        }
    });
    it('produces the same result', async () => {
        const input: User = {
            id: '',
            name: '',
            email: null,
            createdAt: new Date(),
            updatedAt: new Date(),
        };
        expect($$User.validate(input)).toBe(true);
        let standardResult = await $$User['~standard'].validate(input);
        expect(typeof standardResult.issues).toBe('undefined');
        if (!standardResult.issues) {
            expect(standardResult.value).toStrictEqual(input);
        }
        delete (input as any).createdAt;
        expect($$User.validate(input)).toBe(false);
        standardResult = await $$User['~standard'].validate(input);
        expect(standardResult.issues?.length).toBe(1);
        expect(standardResult.issues?.[0]?.path).toStrictEqual(['createdAt']);
    });
});

describe('64-bit compiled decoder bounds (#222)', () => {
    it('rejects out-of-range uint64 bigint inputs with undefined and a single error', () => {
        const compiledUint64 = a.compile(a.uint64());
        const compiledNullableUint64 = a.compile(a.nullable(a.uint64()));
        const compiledParser = getCompiledParser('input', a.uint64(), false);

        for (const badInput of [
            -1n,
            18446744073709551616n,
            '18446744073709551616',
            -1,
        ]) {
            const parseRes = compiledUint64.parse(badInput);
            expect(parseRes.success).toBe(false);
            if (!parseRes.success) {
                expect(parseRes.errors).toHaveLength(1);
                expect(parseRes.errors[0]?.message).toBe(
                    'uint64 must be an integer between 0 and 18,446,744,073,709,551,615',
                );
            }

            const nullableRes = compiledNullableUint64.parse(badInput);
            expect(nullableRes.success).toBe(false);
            if (!nullableRes.success) {
                expect(nullableRes.errors).toHaveLength(1);
            }

            const ctx = newValidationContext();
            expect(compiledParser.fn(badInput, ctx)).toBeUndefined();
            expect(ctx.errors).toHaveLength(1);
        }

        expect(compiledNullableUint64.parse(null)).toStrictEqual({
            success: true,
            value: null,
        });
        expect(compiledNullableUint64.parse('null')).toStrictEqual({
            success: true,
            value: null,
        });
    });

    it('rejects out-of-range int64 inputs with a single error', () => {
        const compiledInt64 = a.compile(a.int64());
        for (const badInput of [-9223372036854775809n, 9223372036854775808n]) {
            const res = compiledInt64.parse(badInput);
            expect(res.success).toBe(false);
            if (!res.success) {
                expect(res.errors).toHaveLength(1);
                expect(res.errors[0]?.message).toBe(
                    'int64 must be an integer between -9,223,372,036,854,775,808 and 9,223,372,036,854,775,807',
                );
            }
        }
    });
});
