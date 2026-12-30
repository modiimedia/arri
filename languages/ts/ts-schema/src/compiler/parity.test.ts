import { a, type ASchema } from '../_index';
import { compile } from '../compile';

/**
 * `compile(Schema).validate()` has to agree with `a.validate()` for every input.
 * Every leaf is placed in every wrapper and checked against every value,
 * since most mismatches only show up in how templates are composed.
 */
const leaves: Record<string, () => ASchema<any>> = {
    any: () => a.any(),
    string: () => a.string(),
    boolean: () => a.boolean(),
    timestamp: () => a.timestamp(),
    float64: () => a.float64(),
    int32: () => a.int32(),
    int64: () => a.int64(),
    uint64: () => a.uint64(),
    enum: () => a.stringEnum(['a', 'b']),
    object: () => a.object({ p: a.string() }),
    'empty object': () => a.object({}),
    array: () => a.array(a.uint64()),
    record: () => a.record(a.nullable(a.uint64())),
    'external union': () =>
        a.union({ x: a.string(), y: a.nullable(a.int64()) }),
    'adjacent union': () =>
        a.union(
            { x: a.string(), y: a.nullable(a.uint64()) },
            { tagKey: 'kind', valueKey: 'value' },
        ),
    'internal union': () =>
        a.discriminator('t', {
            A: a.object({ v: a.nullable(a.uint64()) }),
            B: a.object({}),
        }),
    'recursive object': () =>
        a.recursive('RecursiveObject', (self) =>
            a.object({ id: a.uint64(), next: a.nullable(self) }),
        ),
    'recursive external union': () =>
        a.recursive('RecursiveExternal', (self) =>
            a.union({ leaf: a.string(), node: a.array(self) }),
        ),
    'recursive adjacent union': () =>
        a.recursive('RecursiveAdjacent', (self) =>
            a.union(
                { leaf: a.string(), node: a.array(self) },
                { tagKey: 'kind', valueKey: 'value' },
            ),
        ),
    'recursive internal union': () =>
        a.recursive('RecursiveInternal', (self) =>
            a.discriminator('t', {
                LEAF: a.object({ v: a.string() }),
                NODE: a.object({ children: a.record(self) }),
            }),
        ),
    'internal union with a recursive variant': () =>
        a.discriminator('t', {
            LIST: a.recursive('RecursiveVariant', (self) =>
                a.object({ id: a.string(), next: a.nullable(self) }),
            ) as any,
            B: a.object({ w: a.string() }),
        }),
};

const wrappers: Record<string, (schema: ASchema<any>) => ASchema<any>> = {
    root: (s) => s,
    nullable: (s) => a.nullable(s),
    property: (s) => a.object({ before: a.string(), v: s, after: a.boolean() }),
    'nullable property': (s) =>
        a.object({ before: a.string(), v: a.nullable(s), after: a.boolean() }),
    'optional property': (s) =>
        a.object({ before: a.string(), v: a.optional(s), after: a.boolean() }),
    'two properties': (s) => a.object({ v: s, w: a.nullable(s) }),
    array: (s) => a.array(s),
    'nested array': (s) => a.array(a.array(a.nullable(s))),
    record: (s) => a.record(s),
    'nested record': (s) => a.record(a.record(a.nullable(s))),
    'external union': (s) => a.union({ k: a.nullable(s), z: a.string() }),
    'adjacent union': (s) =>
        a.union(
            { k: a.nullable(s), z: a.string() },
            { tagKey: 'kind', valueKey: 'value' },
        ),
    'internal union': (s) =>
        a.discriminator('t', {
            K: a.object({ v: a.nullable(s), q: a.string() }),
            Z: a.object({ q: a.string() }),
        }),
};

const values: unknown[] = [
    null,
    undefined,
    'x',
    'a',
    true,
    0,
    1.5,
    NaN,
    Infinity,
    -Infinity,
    0n,
    -1n,
    2n ** 64n - 1n,
    2n ** 64n,
    new Date(),
    new Date(NaN),
    [],
    [1n],
    [null],
    {},
    { p: 's' },
    { p: 1 },
    { a: 1n, b: null },
    { x: 'ok' },
    { x: 1, y: null },
    { x: 'ok', y: 'bad' },
    { y: 3n },
    { kind: 'x', value: 'ok' },
    { kind: 'y', value: 2n ** 64n },
    { kind: 'x' },
    { t: 'A', v: 2n },
    { t: 'A' },
    { t: 'B', w: 's' },
    { t: 'C' },
    { id: 1n, next: { id: 2n, next: null } },
    { id: 1n, next: { id: 'bad', next: null } },
    { node: [{ leaf: 'a' }, { node: [] }] },
    { node: [{ leaf: 1 }] },
    { node: [null] },
    { kind: 'node', value: [{ kind: 'leaf', value: 'a' }] },
    { kind: 'node', value: [null] },
    { t: 'NODE', children: { a: { t: 'LEAF', v: 's' } } },
    { t: 'NODE', children: { a: { t: 'LEAF', v: 1 }, b: null } },
    { t: 'LIST', id: 'a', next: { id: 'b', next: null } },
    { t: 'LIST', id: 'a', next: { id: 1, next: null } },
    { t: 'LIST', id: 'a' },
];

function wrapValue(v: unknown): unknown[] {
    return [
        v,
        { before: 's', v, after: true },
        { before: 1, v, after: true },
        { before: 's', v, after: 'bad' },
        { v, w: v },
        { v, w: null },
        [v],
        [v, null],
        [[v], [null]],
        { first: v },
        { first: v, second: null },
        { first: { a: v }, second: { b: null } },
        { k: v },
        { k: v, z: 1 },
        { k: v, z: 'ok' },
        { kind: 'k', value: v },
        { t: 'K', v, q: 's' },
        { t: 'K', v, q: 1 },
    ];
}

const inputs = values.flatMap(wrapValue);

function run(validate: () => boolean) {
    try {
        return validate();
    } catch (err) {
        return `threw ${err}`;
    }
}

describe.each(Object.keys(wrappers))('%s', (wrapper) => {
    test.each(Object.keys(leaves))('%s', (leaf) => {
        const Schema = wrappers[wrapper]!(leaves[leaf]!());
        const Compiled = compile(Schema);
        const mismatches: unknown[] = [];
        let validCount = 0;
        for (const input of inputs) {
            const expected = run(() => a.validate(Schema, input));
            const actual = run(() => Compiled.validate(input));
            if (expected === true) validCount++;
            if (actual !== expected) {
                mismatches.push({ input, expected, actual });
            }
        }
        expect(mismatches).toEqual([]);
        // guards against the inputs no longer covering a schema
        expect(validCount).toBeGreaterThan(0);
    });
});

it('uses the first matching variant of an external union', () => {
    const Schema = a.union({ x: a.string(), y: a.int32() });
    const Compiled = compile(Schema);
    for (const validate of [
        (input: unknown) => a.validate(Schema, input),
        Compiled.validate,
    ]) {
        expect(validate({ x: 1, y: 5 })).toBe(false);
        expect(validate({ y: 5, x: 1 })).toBe(false);
        expect(validate({ x: 'ok', y: 'bad' })).toBe(true);
        expect(validate({ y: 5 })).toBe(true);
    }
});

describe.each([NaN, Infinity, -Infinity])('%s is not a number', (value) => {
    const Root = a.float64();
    const Property = a.object({ n: a.float64() });
    test.each([
        ['root', Root, value],
        ['nullable root', a.nullable(Root), value],
        ['float32', a.float32(), value],
        ['property', Property, { n: value }],
        [
            'nullable property',
            a.object({ n: a.nullable(a.float64()) }),
            { n: value },
        ],
        ['array', a.array(a.float64()), [value]],
        ['record', a.record(a.float64()), { n: value }],
    ] as [string, ASchema<any>, any][])('%s', (_name, Schema, input) => {
        const Compiled = compile(Schema);
        expect(a.validate(Schema, input)).toBe(false);
        expect(Compiled.validate(input)).toBe(false);
        expect(a.parse(Schema, input).success).toBe(false);
        expect(Compiled.parse(input).success).toBe(false);
        expect(a.coerce(Schema, input).success).toBe(false);
        expect(Compiled.coerce(input).success).toBe(false);
        expect(a.serialize(Schema, input).success).toBe(false);
        expect(Compiled.serialize(input).success).toBe(false);
    });
    it('is rejected as a string', () => {
        const input = `${value}`;
        expect(a.parse(Root, input).success).toBe(false);
        expect(compile(Root).parse(input).success).toBe(false);
        expect(a.coerce(Property, { n: input }).success).toBe(false);
        expect(compile(Property).coerce({ n: input }).success).toBe(false);
    });
});

it('only rejects numbers that JSON cannot represent when serializing', () => {
    const Schema = a.object({ n: a.float64() });
    const serializers = [
        (input: any) => a.serialize(Schema, input),
        compile(Schema).serialize,
    ];
    for (const serialize of serializers) {
        // some database drivers return numeric columns as strings
        expect(serialize({ n: '1.5' } as any)).toEqual({
            success: true,
            value: '{"n":1.5}',
        });
    }
    expect(a.serialize(a.float64(), undefined as any).success).toBe(false);
});
