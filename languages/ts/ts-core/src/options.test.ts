import { nullableOption } from './options';

describe('nullableOption', () => {
    const rules = {
        default: 10,
        allowed: 'positive_integer',
        nullMeans: 'for no limit',
    } as const;

    test('left out is the default, and null stays null', () => {
        expect(nullableOption('limit', undefined, rules)).toBe(10);
        expect(nullableOption('limit', null, rules)).toBe(null);
        expect(nullableOption('limit', 3, rules)).toBe(3);
    });

    test('Infinity, NaN and values outside the rules are rejected', () => {
        for (const value of [Infinity, NaN, 0, -1, 1.5]) {
            expect(() => nullableOption('limit', value, rules)).toThrow(
                `limit must be a positive integer, or null for no limit. Got ${value}.`,
            );
        }
        expect(() =>
            nullableOption('limit', '5' as unknown as number, rules),
        ).toThrow('Got 5.');
    });

    test('each kind of value', () => {
        const zeroOrMore = { ...rules, allowed: 'zero_or_more' } as const;
        expect(nullableOption('timeout', 0, zeroOrMore)).toBe(0);
        expect(nullableOption('timeout', 2.5, zeroOrMore)).toBe(2.5);
        const positive = { ...rules, allowed: 'positive' } as const;
        expect(nullableOption('size', 0.5, positive)).toBe(0.5);
        expect(() => nullableOption('size', 0, positive)).toThrow(
            'size must be a positive number, or null for no limit. Got 0.',
        );
    });
});
