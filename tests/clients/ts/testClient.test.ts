import { ArriClientError, WsDispatcher } from '@arrirpc/client';
import { randomUUID } from 'crypto';
import { request as httpRequest } from 'http';
import { afterAll, assertType, describe, expect, test } from 'vitest';

import {
    $$ObjectWithEveryTypeEnumerator,
    $$UnionVariantShapes,
    $$UnionVariantTypes,
    type ChatMessage,
    type DiscriminatorWithEmptyObject,
    type ObjectWithEveryNullableType,
    type ObjectWithEveryOptionalType,
    type ObjectWithEveryType,
    ObjectWithEveryTypeEnumerator,
    ObjectWithKebabCaseKeys,
    ObjectWithPascalCaseKeys,
    ObjectWithSnakeCaseKeys,
    type RecursiveObject,
    RecursiveUnionAdjacent,
    RecursiveUnionExternal,
    RecursiveUnionInternal,
    TestClient,
    type UnionInternalGetRequest,
    type UnionVariantShapes,
    type UnionVariantTypes,
} from './testClient.g';
import {
    type FooRecursiveUnionAdjacent,
    type FooRecursiveUnionExternal,
    type FooRecursiveUnionInternal,
    type FooUnionInternalGetRequest,
    TestClientPrefixed,
} from './tsClientPrefixed.g';

// ARRI_TEST_PORT lets the tests run against a server on another port, e.g. while developing a server
const port = Number(process.env.ARRI_TEST_PORT ?? 2020);
const baseUrl = `http://127.0.0.1:${port}`;
const headers = {
    'x-test-header': 'test',
};

const input: ObjectWithEveryType = {
    any: {
        blah: 'blah',
        blah2: 'blah2',
        blah3: true,
    },
    boolean: true,
    string: 'hello world',
    timestamp: new Date(),
    float32: 0,
    float64: 0,
    int8: 0,
    uint8: 0,
    int16: 0,
    uint16: 0,
    int32: 0,
    uint32: 0,
    int64: 0n,
    uint64: 0n,
    enumerator: 'B',
    array: [true, false, false],
    object: {
        string: '',
        boolean: false,
        timestamp: new Date(),
    },
    record: {
        A: BigInt('1'),
        B: BigInt('0'),
        '"C"\t': BigInt('4'),
    },
    unionExternal: {
        type: 'array',
        value: ['foo', 'bar', 'baz'],
    },
    unionInternal: {
        shape: 'circle',
        radius: 15.5,
    },
    unionAdjacent: {
        kind: 'boolean',
        data: true,
    },
    nestedObject: {
        id: '',
        timestamp: new Date(),
        data: {
            id: '',
            timestamp: new Date(),
            data: {
                id: '',
                timestamp: new Date(),
            },
        },
    },
    nestedArray: [
        [
            { id: '', timestamp: new Date() },
            { id: '', timestamp: new Date() },
        ],
    ],
};

function chatMessage(text: string): ChatMessage {
    return {
        messageType: 'TEXT',
        id: randomUUID(),
        channelId: '1',
        userId: randomUUID(),
        date: new Date(),
        text,
    };
}

function sleep(ms: number) {
    return new Promise((resolve) => setTimeout(resolve, ms));
}

async function expectClientError(
    promise: Promise<unknown>,
    code: string,
): Promise<ArriClientError> {
    try {
        await promise;
    } catch (err) {
        expect(err).toBeInstanceOf(ArriClientError);
        expect((err as ArriClientError).code).toBe(code);
        return err as ArriClientError;
    }
    throw new Error(`expected a ${code} error`);
}

describe.each(['http', 'ws'] as const)('[%s]', (transport) => {
    const client = new TestClient({ baseUrl, headers, transport });
    afterAll(() => client.close());

    test('can handle RPCs with no input', async () => {
        const result = await client.tests.nested.emptyParamsRequest();
        expect(result.message).toBe('ok');
    });
    test('can handle RPCs with no output', async () => {
        const result = await client.tests.nested.emptyResponseRequest({
            message: 'ok',
        });
        expect(result).toBe(undefined);
    });

    test('can send/receive object every field type', async () => {
        const result = await client.tests.sendObject(input);
        expect(result).toStrictEqual(input);
    });
    test('can send/receive object with transformed keys', async () => {
        const snakeCasePayload: ObjectWithSnakeCaseKeys = {
            createdAt: new Date(),
            displayName: 'john doe',
            emailAddress: 'johndoe@gmail.com',
            phoneNumber: null,
            isAdmin: false,
            externalEvent: {
                type: 'user_created',
                value: { userId: '1' },
            },
            internalEvent: {
                eventType: 'user_updated',
                userId: '1',
                updatedAt: undefined,
            },
            adjacentEvent: {
                eventType: 'user_created',
                eventData: { userId: '1' },
            },
        };
        const snakeCaseResult =
            await client.tests.sendObjectWithSnakeCaseKeys(snakeCasePayload);
        expect(snakeCaseResult).toStrictEqual(snakeCasePayload);
        const pascalCasePayload: ObjectWithPascalCaseKeys = {
            createdAt: new Date(),
            emailAddress: undefined,
            isAdmin: undefined,
            displayName: 'john doe',
            phoneNumber: '2112112111',
            externalEvent: {
                type: 'UserCreated',
                value: { userId: '1' },
            },
            internalEvent: {
                eventType: 'UserUpdated',
                userId: '1',
                updatedAt: new Date(),
            },
            adjacentEvent: {
                eventType: 'UserUpdated',
                eventData: 'hello world',
            },
        };
        const pascalCaseResult =
            await client.tests.sendObjectWithPascalCaseKeys(pascalCasePayload);
        expect(pascalCaseResult).toStrictEqual(pascalCasePayload);
        const kebabCasePayload: ObjectWithKebabCaseKeys = {
            createdAt: new Date(),
            emailAddress: undefined,
            isAdmin: undefined,
            displayName: 'john doe',
            phoneNumber: '2112112111',
            externalEvent: {
                type: 'user-created',
                value: { userId: '1' },
            },
            internalEvent: {
                eventType: 'user-updated',
                userId: '1',
                updatedAt: new Date(),
            },
            adjacentEvent: {
                eventType: 'user-created',
                eventData: { userId: '1' },
            },
        };
        const kebabCaseResult =
            await client.tests.sendObjectWithKebabCaseKeys(kebabCasePayload);
        expect(kebabCaseResult).toStrictEqual(kebabCasePayload);
    });
    test('can send/receive partial objects', async () => {
        const fullObjectResult = await client.tests.sendPartialObject(input);
        expect(fullObjectResult).toStrictEqual(input);
        const partialInput: ObjectWithEveryOptionalType = {
            string: '',
            boolean: undefined,
            timestamp: undefined,
            float32: undefined,
            float64: undefined,
            int8: undefined,
            uint8: undefined,
            int16: 0,
            uint16: undefined,
            int32: undefined,
            uint32: undefined,
            int64: 0n,
            uint64: undefined,
            enumerator: undefined,
            array: undefined,
            object: undefined,
            record: undefined,
            unionExternal: undefined,
            unionInternal: undefined,
            unionAdjacent: undefined,
            nestedObject: undefined,
            nestedArray: undefined,
            any: undefined,
        };
        const partialObjectResult =
            await client.tests.sendPartialObject(partialInput);
        expect(partialObjectResult).toStrictEqual(partialInput);
    });
    test('can send/receive object with nullable fields', async () => {
        const fullObjectResult =
            await client.tests.sendObjectWithNullableFields(input);
        expect(fullObjectResult).toStrictEqual(input);
        const nullableInput: ObjectWithEveryNullableType = {
            any: null,
            boolean: null,
            string: null,
            timestamp: null,
            float32: null,
            float64: null,
            int8: null,
            uint8: null,
            int16: null,
            uint16: null,
            int32: null,
            uint32: null,
            int64: null,
            uint64: null,
            enumerator: null,
            array: null,
            object: null,
            record: null,
            unionExternal: null,
            unionInternal: null,
            unionAdjacent: null,
            nestedObject: {
                id: null,
                timestamp: null,
                data: {
                    id: null,
                    timestamp: null,
                    data: null,
                },
            },
            nestedArray: [null],
        };
        const nullableResult =
            await client.tests.sendObjectWithNullableFields(nullableInput);
        expect(nullableResult).toStrictEqual(nullableInput);
    });

    test('can send/receive recursive objects', async () => {
        const payload: RecursiveObject = {
            left: {
                left: {
                    left: null,
                    right: null,
                    value: 'depth3',
                },
                right: {
                    left: null,
                    right: {
                        left: null,
                        right: null,
                        value: 'depth4',
                    },
                    value: 'depth3',
                },
                value: 'depth2',
            },
            right: null,
            value: 'depth1',
        };
        const result = await client.tests.sendRecursiveObject(payload);
        expect(result).toStrictEqual(payload);
    });

    describe('can send/receive recursive unions', () => {
        test('externally tagged', async () => {
            const payload: RecursiveUnionExternal = {
                type: 'children',
                value: [
                    {
                        type: 'child',
                        value: {
                            type: 'text',
                            value: 'Hello world',
                        },
                    },
                    {
                        type: 'shape',
                        value: {
                            width: 1,
                            height: 2,
                            color: 'blue',
                        },
                    },
                    {
                        type: 'children',
                        value: [
                            {
                                type: 'text',
                                value: 'Hello world',
                            },
                        ],
                    },
                ],
            };
            const result =
                await client.tests.sendRecursiveUnionExternal(payload);
            expect(result).toStrictEqual(payload);
        });
        test('internally tagged', async () => {
            const payload: RecursiveUnionInternal = {
                kind: 'children',
                data: [
                    {
                        kind: 'child',
                        data: {
                            kind: 'text',
                            data: 'Hello world',
                        },
                    },
                    {
                        kind: 'shape',
                        data: {
                            width: 1,
                            height: 2,
                            color: 'blue',
                        },
                    },
                    {
                        kind: 'children',
                        data: [
                            {
                                kind: 'text',
                                data: 'Hello world',
                            },
                        ],
                    },
                ],
            };
            const result =
                await client.tests.sendRecursiveUnionInternal(payload);
            expect(result).toStrictEqual(payload);
        });
        test('adjacently tagged', async () => {
            const payload: RecursiveUnionAdjacent = {
                kind: 'children',
                data: [
                    {
                        kind: 'child',
                        data: {
                            kind: 'text',
                            data: 'Hello world',
                        },
                    },
                    {
                        kind: 'shape',
                        data: {
                            width: 1,
                            height: 2,
                            color: 'blue',
                        },
                    },
                    {
                        kind: 'children',
                        data: [
                            {
                                kind: 'text',
                                data: 'Hello world',
                            },
                        ],
                    },
                ],
            };
            const result =
                await client.tests.sendRecursiveUnionAdjacent(payload);
            expect(result).toStrictEqual(payload);
        });
    });

    describe('can send/receive internally tagged unions', () => {
        const timestamp = new Date('2001-01-01T16:00:00.000Z');
        const cases: Record<string, UnionInternalGetRequest> = {
            'empty variant': { kind: 'empty' },
            'null values': {
                kind: 'with-fields',
                string: 'hello world',
                nullableString: null,
                float64: 1.5,
                int64: BigInt('-5'),
                boolean: false,
                timestamp,
                nullableEnum: null,
            },
            'all values set': {
                kind: 'with-fields',
                string: 'hello world',
                nullableString: 'hello world',
                optionalString: 'hello world',
                float64: 1.5,
                int64: BigInt('5'),
                boolean: true,
                timestamp,
                nullableEnum: 'B',
            },
            'values that need to be url encoded': {
                kind: 'with-fields',
                string: 'a b&c=d/\u00e9?#+',
                nullableString: 'a b&c=d/\u00e9?#+',
                optionalString: 'a b&c=d/\u00e9?#+',
                float64: 1.5,
                int64: BigInt('5'),
                boolean: true,
                timestamp,
                nullableEnum: 'A',
            },
            'non-nullable string set to "null"': {
                kind: 'with-fields',
                string: 'null',
                nullableString: null,
                float64: 1.5,
                int64: BigInt('5'),
                boolean: true,
                timestamp,
                nullableEnum: null,
            },
        };
        for (const name of Object.keys(cases)) {
            test(name, async () => {
                const payload = cases[name]!;
                const result =
                    await client.tests.sendUnionInternalGetRequest(payload);
                expect(result).toEqual(payload);
            });
        }
    });

    function label(input: unknown) {
        return JSON.stringify(input, (_, val) =>
            typeof val === 'bigint' ? val.toString() : val,
        );
    }

    describe('can send/receive union variant shapes', () => {
        const internal: UnionVariantShapes['internal'][] = [
            { kind: 'empty' },
            { kind: 'all-optional' },
            { kind: 'all-optional', second: 1 },
            { kind: 'all-optional', first: 'a', second: 1 },
            { kind: 'mixed', required: 'a', nullable: null },
            { kind: 'mixed', required: 'a', optional: 'b', nullable: 'c' },
            {
                kind: 'nested',
                array: [{ id: 'a' }],
                record: { a: BigInt('-1') },
                object: { timestamp: new Date() },
            },
        ];
        const external: UnionVariantShapes['external'][] = [
            { type: 'empty', value: {} },
            { type: 'all-optional', value: {} },
            { type: 'all-optional', value: { second: 1 } },
            { type: 'mixed', value: { required: 'a', nullable: null } },
            {
                type: 'mixed',
                value: { required: 'a', optional: 'b', nullable: 'c' },
            },
        ];
        const adjacent: UnionVariantShapes['adjacent'][] = [
            { kind: 'empty', data: {} },
            { kind: 'all-optional', data: {} },
            { kind: 'all-optional', data: { second: 1 } },
            { kind: 'mixed', data: { required: 'a', nullable: null } },
            {
                kind: 'mixed',
                data: { required: 'a', optional: 'b', nullable: 'c' },
            },
        ];
        const defaults: UnionVariantShapes = {
            internal: internal[0]!,
            external: external[0]!,
            adjacent: adjacent[0]!,
        };
        async function roundTrip(payload: UnionVariantShapes) {
            const result = await client.tests.sendUnionVariantShapes(payload);
            // the client sets missing optional fields to undefined
            expect(result).toEqual(payload);
            expect($$UnionVariantShapes.validate(result)).toBe(true);
        }
        for (const value of internal) {
            test(`internally tagged ${label(value)}`, () =>
                roundTrip({ ...defaults, internal: value }));
        }
        for (const value of external) {
            test(`externally tagged ${label(value)}`, () =>
                roundTrip({ ...defaults, external: value }));
        }
        for (const value of adjacent) {
            test(`adjacently tagged ${label(value)}`, () =>
                roundTrip({ ...defaults, adjacent: value }));
        }
    });

    describe('can send/receive union variant types', () => {
        const values: { type: string; value: any }[] = [
            { type: 'string', value: 'hello world' },
            { type: 'int64', value: BigInt('-5') },
            { type: 'uint64', value: BigInt('5') },
            { type: 'float64', value: 1.5 },
            { type: 'enumerator', value: 'B' },
            { type: 'record', value: { a: 'b' } },
            { type: 'any', value: { a: 1 } },
            { type: 'any', value: null },
            { type: 'nullableString', value: null },
            { type: 'nullableString', value: 'hello world' },
            { type: 'nullableArray', value: null },
            { type: 'nullableArray', value: ['hello world'] },
            { type: 'externalUnion', value: { type: 'text', value: 'hello' } },
            { type: 'internalUnion', value: { shape: 'circle', radius: 1.5 } },
            { type: 'adjacentUnion', value: { kind: 'text', data: 'hello' } },
            { type: 'class', value: 'hello world' },
            { type: 'default', value: 'hello world' },
        ];
        const internal: UnionVariantTypes['internal'][] = [
            { kind: 'class', for: 'a', default: 'b' },
            {
                kind: 'default',
                class: 'a',
                internalUnion: { shape: 'circle', radius: 1.5 },
                adjacentUnion: { kind: 'text', data: 'hello' },
                externalUnion: { type: 'text', value: 'hello' },
            },
        ];
        const defaults: UnionVariantTypes = {
            external: { type: 'string', value: 'hello world' },
            adjacent: { kind: 'string', data: 'hello world' },
            internal: internal[0]!,
        };
        async function roundTrip(payload: UnionVariantTypes) {
            const result = await client.tests.sendUnionVariantTypes(payload);
            expect(result).toStrictEqual(payload);
            expect($$UnionVariantTypes.validate(result)).toBe(true);
        }
        for (const { type, value } of values) {
            test(`externally tagged ${label({ type, value })}`, () =>
                roundTrip({ ...defaults, external: { type, value } as any }));
        }
        for (const { type, value } of values) {
            test(`adjacently tagged ${label({ type, value })}`, () =>
                roundTrip({
                    ...defaults,
                    adjacent: { kind: type, data: value } as any,
                }));
        }
        for (const value of internal) {
            test(`internally tagged ${label(value)}`, () =>
                roundTrip({ ...defaults, internal: value }));
        }
    });

    describe('can send/receive discriminators with empty objects', () => {
        const cases: DiscriminatorWithEmptyObject[] = [
            { type: 'EMPTY' },
            { type: 'NOT_EMPTY', foo: 'hello world', bar: 1.5, baz: true },
        ];
        for (const payload of cases) {
            test(payload.type, async () => {
                const result =
                    await client.tests.sendDiscriminatorWithEmptyObject(
                        payload,
                    );
                expect(result).toStrictEqual(payload);
            });
        }
    });

    describe('prefixed client can send/receive unions', () => {
        const prefixedClient = new TestClientPrefixed({
            baseUrl,
            headers,
            transport,
        });
        afterAll(() => prefixedClient.close());

        test('externally tagged', async () => {
            const payload: FooRecursiveUnionExternal = {
                type: 'child',
                value: { type: 'text', value: 'hello world' },
            };
            const result =
                await prefixedClient.sendRecursiveUnionExternal(payload);
            expect(result).toStrictEqual(payload);
        });
        test('internally tagged', async () => {
            const payload: FooRecursiveUnionInternal = {
                kind: 'child',
                data: { kind: 'text', data: 'hello world' },
            };
            const result =
                await prefixedClient.sendRecursiveUnionInternal(payload);
            expect(result).toStrictEqual(payload);
        });
        test('adjacently tagged', async () => {
            const payload: FooRecursiveUnionAdjacent = {
                kind: 'child',
                data: { kind: 'text', data: 'hello world' },
            };
            const result =
                await prefixedClient.sendRecursiveUnionAdjacent(payload);
            expect(result).toStrictEqual(payload);
        });
        test('internally tagged with an empty variant', async () => {
            const payload: FooUnionInternalGetRequest = {
                kind: 'with-fields',
                string: 'a b&c',
                nullableString: null,
                float64: 1.5,
                int64: BigInt('5'),
                boolean: true,
                timestamp: new Date('2001-01-01T16:00:00.000Z'),
                nullableEnum: 'A',
            };
            const result =
                await prefixedClient.sendUnionInternalGetRequest(payload);
            expect(result).toEqual(payload);
        });
    });

    describe('errors', () => {
        test('server errors keep their code, message and data', async () => {
            const err = await expectClientError(
                client.tests.sendError({
                    code: 'NOT_FOUND',
                    message: 'Book not found',
                    data: { bookId: '1' },
                }),
                'NOT_FOUND',
            );
            expect(err.message).toBe('Book not found');
            expect(err.data).toStrictEqual({ bookId: '1' });
            if (transport === 'http') expect(err.httpStatus).toBe(404);
        });
        test('codes that are not error codes are rejected as INVALID_INPUT', async () => {
            const err = await expectClientError(
                client.tests.sendError({
                    code: 'MY_CUSTOM_ERROR',
                    message: 'custom',
                }),
                'INVALID_INPUT',
            );
            expect(err.message).toBe(
                'MY_CUSTOM_ERROR is not a valid error code',
            );
        });
        test('missing auth header fails in middleware and fires onError', async () => {
            const errors: ArriClientError[] = [];
            const unauthenticatedClient = new TestClient({
                baseUrl,
                transport,
                onError(err) {
                    errors.push(err);
                },
            });
            await expectClientError(
                unauthenticatedClient.tests.sendObject(input),
                'UNAUTHENTICATED',
            );
            await unauthenticatedClient.close();
            expect(errors.length).toBe(1);
            expect(errors[0]!.code).toBe('UNAUTHENTICATED');
        });
        test('aborting a call rejects with CANCELLED', async () => {
            const controller = new AbortController();
            const promise = client.tests.sendObject(input, {
                signal: controller.signal,
            });
            controller.abort();
            await expectClientError(promise, 'CANCELLED');
        });
    });

    /**
     * Polls the server until a tracked call's handler reaches `expected`
     */
    async function waitForCallStatus(
        trackingId: string,
        expected: 'running' | 'aborted' | 'completed',
    ) {
        const deadline = Date.now() + 2000;
        let status: string | undefined;
        while (Date.now() < deadline) {
            status = (await client.tests.getCallStatus({ trackingId })).status;
            if (status === expected) return;
            await sleep(20);
        }
        expect(status).toBe(expected);
    }

    function tracked() {
        const trackingId = randomUUID();
        return { trackingId, headers: { 'x-tracking-id': trackingId } };
    }

    describe('cancellation reaches the server', () => {
        test('a handler that finishes is reported as completed', async () => {
            const { trackingId, headers } = tracked();
            const call = client.tests.uploadUntilCancelled({ headers });
            await call.send({ index: 0 });
            await call.send({ index: 1 });
            expect(await call.end()).toStrictEqual({ count: 2 });
            await waitForCallStatus(trackingId, 'completed');
        });

        test('breaking out of an output stream stops its handler', async () => {
            const { trackingId, headers } = tracked();
            let count = 0;
            for await (const _ of client.tests.streamUntilCancelled({
                headers,
            })) {
                if (++count === 3) break;
            }
            await waitForCallStatus(trackingId, 'aborted');
        });

        test('cancel() stops an input stream handler', async () => {
            const { trackingId, headers } = tracked();
            const call = client.tests.uploadUntilCancelled({ headers });
            await call.send({ index: 0 });
            await waitForCallStatus(trackingId, 'running');
            call.cancel();
            await expectClientError(call.result, 'CANCELLED');
            await waitForCallStatus(trackingId, 'aborted');
        });

        test('aborting the signal stops a duplex stream handler', async () => {
            const { trackingId, headers } = tracked();
            const controller = new AbortController();
            const call = client.tests.echoUntilCancelled({
                headers,
                signal: controller.signal,
            });
            await call.send({ index: 7 });
            const items = call[Symbol.asyncIterator]();
            expect((await items.next()).value).toStrictEqual({ index: 7 });
            controller.abort();
            // a local abort ends the stream quietly
            expect((await items.next()).done).toBe(true);
            await waitForCallStatus(trackingId, 'aborted');
        });

        test('closing the client stops every handler', async () => {
            const closingClient = new TestClient({
                baseUrl,
                headers: { 'x-test-header': 'test' },
                transport,
            });
            const outStream = tracked();
            const inStream = tracked();
            const duplex = tracked();
            const reading = (async () => {
                for await (const _ of closingClient.tests.streamUntilCancelled({
                    headers: outStream.headers,
                })) {
                    // keep reading
                }
            })().catch(() => {});
            const upload = closingClient.tests.uploadUntilCancelled({
                headers: inStream.headers,
            });
            upload.result.catch(() => {});
            await upload.send({ index: 0 });
            const echo = closingClient.tests.echoUntilCancelled({
                headers: duplex.headers,
            });
            await echo.send({ index: 0 });
            for (const { trackingId } of [outStream, inStream, duplex]) {
                await waitForCallStatus(trackingId, 'running');
            }
            await closingClient.close();
            await reading;
            for (const { trackingId } of [outStream, inStream, duplex]) {
                await waitForCallStatus(trackingId, 'aborted');
            }
        });
    });

    describe('timeouts', () => {
        test('a unary call that takes too long fails with TIMEOUT, and stops on the server', async () => {
            const { trackingId, headers } = tracked();
            await expectClientError(
                client.tests.waitUntilCancelled({ headers, timeoutMs: 100 }),
                'TIMEOUT',
            );
            await waitForCallStatus(trackingId, 'aborted');
        });

        test("a call's timeout overrides the client's", async () => {
            const timedClient = new TestClient({
                baseUrl,
                headers,
                transport,
                timeoutMs: 100,
            });
            await expectClientError(
                timedClient.tests.waitUntilCancelled({
                    headers: tracked().headers,
                }),
                'TIMEOUT',
            );
            // calls that finish in time are unaffected
            expect(
                (await timedClient.tests.nested.emptyParamsRequest()).message,
            ).toBe('ok');
            // null turns the client's timeout off for one call
            const { trackingId, headers: trackingHeaders } = tracked();
            const controller = new AbortController();
            const untimed = timedClient.tests.waitUntilCancelled({
                headers: trackingHeaders,
                timeoutMs: null,
                signal: controller.signal,
            });
            await sleep(250);
            await waitForCallStatus(trackingId, 'running');
            controller.abort();
            await expectClientError(untimed, 'CANCELLED');
            await timedClient.close();
        });

        test('an input stream times out if its result has not arrived', async () => {
            const { trackingId, headers } = tracked();
            const call = client.tests.uploadUntilCancelled({
                headers,
                timeoutMs: 200,
            });
            await call.send({ index: 0 });
            // never ended
            await expectClientError(call.result, 'TIMEOUT');
            await waitForCallStatus(trackingId, 'aborted');
        });
    });

    describe('errors partway through a stream', () => {
        test('output stream', async () => {
            const indexes: number[] = [];
            const err = await expectClientError(
                (async () => {
                    for await (const { index } of client.tests.streamThenFail({
                        itemCount: 3,
                    })) {
                        indexes.push(index);
                    }
                })(),
                'FAILED_PRECONDITION',
            );
            // not a reconnectable error, so the items arrive once
            expect(indexes).toStrictEqual([0, 1, 2]);
            expect(err.message).toBe('failed partway through the stream');
            expect(err.data).toStrictEqual({ sent: 3 });
        });

        test('input stream, while the client is still sending', async () => {
            const call = client.tests.uploadThenFail();
            const sends = [
                call.send({ index: 0, fail: false }),
                call.send({ index: 1, fail: true }),
                call.send({ index: 2, fail: false }),
                call.send({ index: 3, fail: false }),
            ];
            const err = await expectClientError(
                call.result,
                'FAILED_PRECONDITION',
            );
            expect(err.data).toStrictEqual({ index: 1 });
            // sends after the failure may resolve or reject, but must settle
            await Promise.allSettled(sends);
            // once the call has failed, sending gets the same error
            await expect(call.send({ index: 4, fail: false })).rejects.toBe(
                err,
            );
        });

        test('input stream, sending after end() fails with STREAM_CLOSED', async () => {
            const call = client.tests.uploadThenFail();
            await call.send({ index: 0, fail: false });
            expect(await call.end()).toStrictEqual({ count: 1 });
            const err = await expectClientError(
                call.send({ index: 1, fail: false }),
                'STREAM_CLOSED',
            );
            expect(err.message).toBe('send() was called after end()');
        });

        test('duplex stream, while the client is still sending', async () => {
            const call = client.tests.echoThenFail();
            const sends = [
                call.send({ index: 0, fail: false }),
                call.send({ index: 1, fail: false }),
                call.send({ index: 2, fail: true }),
                call.send({ index: 3, fail: false }),
            ];
            const echoed: number[] = [];
            const err = await expectClientError(
                (async () => {
                    for await (const item of call) echoed.push(item.index);
                })(),
                'FAILED_PRECONDITION',
            );
            expect(echoed).toStrictEqual([0, 1]);
            expect(err.data).toStrictEqual({ index: 2 });
            await Promise.allSettled(sends);
        });
    });

    describe('concurrency', () => {
        test('many calls of every kind at once', async () => {
            await Promise.all([
                ...Array.from({ length: 20 }, async (_, i) => {
                    const result = await client.tests.sendObject({
                        ...input,
                        string: `call ${i}`,
                    });
                    expect(result.string).toBe(`call ${i}`);
                }),
                ...Array.from({ length: 5 }, async () => {
                    let count = 0;
                    for await (const _ of client.tests.streamTenEventsThenEnd()) {
                        count++;
                    }
                    expect(count).toBe(10);
                }),
                ...Array.from({ length: 5 }, async (_, i) => {
                    const call = client.tests.uploadChatMessages();
                    for (let j = 0; j <= i; j++) {
                        await call.send(chatMessage(`${i}-${j}`));
                    }
                    expect((await call.end()).count).toBe(i + 1);
                }),
                ...Array.from({ length: 5 }, async (_, i) => {
                    const call = client.tests.echoObjectStream();
                    const sent = [0, 1, 2].map((j) => ({
                        ...input,
                        string: `${i}-${j}`,
                    }));
                    const reading = (async () => {
                        const received: string[] = [];
                        for await (const item of call) {
                            received.push(item.string);
                        }
                        return received;
                    })();
                    for (const item of sent) await call.send(item);
                    await call.end();
                    expect(await reading).toStrictEqual(
                        sent.map((item) => item.string),
                    );
                }),
            ]);
        });

        test('calls share the connection the transport defines', async () => {
            const infos = await Promise.all(
                [0, 1, 2].map(() => client.tests.callInfo()),
            );
            const connectionIds = new Set(infos.map((i) => i.connectionId));
            // every call on a WebSocket shares it, and each plain HTTP call is its own connection
            expect(connectionIds.size).toBe(transport === 'ws' ? 1 : 3);
        });
    });

    describe('headers', () => {
        test('custom headers, client version and transport reach the server', async () => {
            const info = await client.tests.callInfo({
                headers: {
                    'x-custom-header': 'hello',
                    'X-Mixed-Case': 'World',
                },
            });
            expect(info.transport).toBe(transport);
            expect(info.clientVersion).toBe('10');
            expect(info.headers['x-test-header']).toBe('test');
            expect(info.headers['x-custom-header']).toBe('hello');
            // header names are case-insensitive and arrive lowercased
            expect(info.headers['x-mixed-case']).toBe('World');
        });

        test('call headers override client headers', async () => {
            const info = await client.tests.callInfo({
                headers: { 'x-test-header': 'override' },
            });
            expect(info.headers['x-test-header']).toBe('override');
        });

        test('can use async functions for headers', async () => {
            const asyncClient = new TestClient({
                baseUrl,
                transport,
                async headers() {
                    await new Promise((res) => setTimeout(res, 50));
                    return headers;
                },
            });
            const result = await asyncClient.tests.nested.emptyParamsRequest();
            await asyncClient.close();
            expect(result.message).toBe('ok');
        });
        test('call headers are merged over client headers', async () => {
            const headerlessClient = new TestClient({ baseUrl, transport });
            const result =
                await headerlessClient.tests.nested.emptyParamsRequest({
                    headers,
                });
            await headerlessClient.close();
            expect(result.message).toBe('ok');
        });
    });

    describe('output streams', () => {
        test('pull: iterate until the server ends the stream', async () => {
            const messages: ChatMessage[] = [];
            for await (const msg of client.tests.streamTenEventsThenEnd()) {
                expect(msg.date).toBeInstanceOf(Date);
                messages.push(msg);
            }
            expect(messages.length).toBe(10);
        });
        test('push: hooks fire in order', async () => {
            const events: string[] = [];
            await new Promise<void>((resolve, reject) => {
                client.tests.streamTenEventsThenEnd({
                    onOpen: () => events.push('open'),
                    onMessage: () => events.push('message'),
                    onError: reject,
                    onClose: () => {
                        events.push('close');
                        resolve();
                    },
                });
            });
            expect(events).toStrictEqual([
                'open',
                ...Array.from({ length: 10 }, () => 'message'),
                'close',
            ]);
        });
        test('breaking out of the loop cancels an endless stream', async () => {
            let count = 0;
            for await (const msg of client.tests.streamMessages({
                channelId: '1',
            })) {
                expect(msg.channelId).toBe('1');
                switch (msg.messageType) {
                    case 'IMAGE':
                        expect(typeof msg.image).toBe('string');
                        break;
                    case 'TEXT':
                        expect(typeof msg.text).toBe('string');
                        break;
                    case 'URL':
                        expect(typeof msg.url).toBe('string');
                        break;
                }
                count++;
                if (count >= 12) break;
            }
            expect(count).toBe(12);
        });
        test('cancel() ends a push stream quietly', async () => {
            let count = 0;
            let errored = false;
            await new Promise<void>((resolve) => {
                const stream = client.tests.streamMessages(
                    { channelId: '1' },
                    {
                        onMessage() {
                            count++;
                            if (count === 5) stream.cancel();
                        },
                        onError: () => {
                            errored = true;
                        },
                        onClose: resolve,
                    },
                );
            });
            expect(count).toBe(5);
            expect(errored).toBe(false);
        });
        test('large messages', async () => {
            let count = 0;
            for await (const msg of client.tests.streamLargeObjects()) {
                expect(msg.objects.length).toBe(10000);
                count++;
                if (count >= 3) break;
            }
            expect(count).toBe(3);
        });
        test('stream errors reject the iterator', async () => {
            const unauthenticatedClient = new TestClient({
                baseUrl,
                transport,
            });
            const stream = unauthenticatedClient.tests.streamTenEventsThenEnd();
            await expectClientError(
                (async () => {
                    for await (const _ of stream) {
                        // nothing
                    }
                })(),
                'UNAUTHENTICATED',
            );
            await unauthenticatedClient.close();
        });
        test('anonymous input and output types', async () => {
            let count = 0;
            for await (const user of client.users.watchUser({
                userId: '12345',
            })) {
                expect(user.id).toBe('12345');
                expect(user.createdAt).toBeInstanceOf(Date);
                count++;
            }
            expect(count).toBe(10);
        });
    });

    describe('output stream resilience', () => {
        test('reconnects when the server cannot continue the stream', async () => {
            let opens = 0;
            const counts: number[] = [];
            await new Promise<void>((resolve, reject) => {
                const stream = client.tests.streamAutoReconnect(
                    { messageCount: 10 },
                    {
                        onOpen: () => opens++,
                        onMessage(msg) {
                            counts.push(msg.count);
                            if (counts.length === 30) stream.cancel();
                        },
                        onError: reject,
                        onClose: resolve,
                    },
                );
            });
            expect(opens).toBe(3);
            // each connection starts the count over
            expect(counts.slice(0, 11)).toStrictEqual([
                1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 1,
            ]);
        });

        test('reconnects with new credentials', async () => {
            const dynamicClient = new TestClient({
                baseUrl,
                transport,
                headers: () => ({ 'x-test-header': randomUUID() }),
            });
            let opens = 0;
            let messageCount = 0;
            await new Promise<void>((resolve, reject) => {
                const stream =
                    dynamicClient.tests.streamRetryWithNewCredentials({
                        onOpen: () => opens++,
                        onMessage() {
                            messageCount++;
                            if (messageCount === 40) stream.cancel();
                        },
                        onError: reject,
                        onClose: resolve,
                    });
            });
            await dynamicClient.close();
            expect(messageCount).toBe(40);
            expect(opens).toBe(4);
        });

        test('reusing expired credentials fails the reconnect', async () => {
            const staticClient = new TestClient({
                baseUrl,
                transport,
                headers: { 'x-test-header': randomUUID() },
            });
            let messageCount = 0;
            await expectClientError(
                (async () => {
                    for await (const _ of staticClient.tests.streamRetryWithNewCredentials()) {
                        messageCount++;
                    }
                })(),
                'PERMISSION_DENIED',
            );
            await staticClient.close();
            expect(messageCount).toBe(10);
        });

        test('resumes after the last item it received', async () => {
            let opens = 0;
            const indexes: number[] = [];
            const stream = client.tests.streamResumable(
                { total: 20, perConnection: 5 },
                { onOpen: () => opens++ },
            );
            for await (const { index } of stream) indexes.push(index);
            expect(indexes).toStrictEqual(
                Array.from({ length: 20 }, (_, i) => i),
            );
            expect(opens).toBe(4);
            expect(stream.lastMsgId).toBe('19');
        });

        test('a stream can resume from a known id', async () => {
            const indexes: number[] = [];
            for await (const { index } of client.tests.streamResumable(
                { total: 5, perConnection: 5 },
                { lastMsgId: '2' },
            )) {
                indexes.push(index);
            }
            expect(indexes).toStrictEqual([3, 4]);
        });

        test('autoReconnect: false surfaces the error', async () => {
            const counts: number[] = [];
            await expectClientError(
                (async () => {
                    for await (const msg of client.tests.streamAutoReconnect(
                        { messageCount: 5 },
                        { autoReconnect: false },
                    )) {
                        counts.push(msg.count);
                    }
                })(),
                'UNAVAILABLE',
            );
            expect(counts).toStrictEqual([1, 2, 3, 4, 5]);
        });

        test('heartbeats keep an idle stream open', async () => {
            // the server sends heartbeats every 500ms, and clients give up after 1000ms of silence
            let opens = 0;
            const indexes: number[] = [];
            for await (const { index } of client.tests.streamWithPause(
                { pauseMs: 1600 },
                { onOpen: () => opens++ },
            )) {
                indexes.push(index);
            }
            expect(indexes).toStrictEqual([0, 1]);
            expect(opens).toBe(1);
        });
    });

    describe('input streams', () => {
        test('send items then end', async () => {
            const call = client.tests.uploadChatMessages();
            const sent = [chatMessage('a'), chatMessage('b'), chatMessage('c')];
            for (const msg of sent) {
                await call.send(msg);
            }
            const result = await call.end();
            expect(result.count).toBe(3);
            expect(result.messages).toStrictEqual(sent);
        });
        test('empty input stream', async () => {
            const result = await client.tests.uploadChatMessages().end();
            expect(result).toStrictEqual({ count: 0, messages: [] });
        });
        test('cancel rejects the result with CANCELLED', async () => {
            const call = client.tests.uploadChatMessages();
            await call.send(chatMessage('a'));
            call.cancel();
            await expectClientError(call.result, 'CANCELLED');
        });
    });

    describe('duplex streams', () => {
        test('echoes every item in order', async () => {
            const call = client.tests.echoObjectStream();
            const sent = [0, 1, 2, 3, 4].map((i) => ({
                ...input,
                string: `item ${i}`,
                int64: BigInt(i),
            }));
            const received: ObjectWithEveryType[] = [];
            const reading = (async () => {
                for await (const item of call) {
                    received.push(item);
                }
            })();
            for (const item of sent) {
                await call.send(item);
            }
            await call.end();
            await reading;
            expect(received).toStrictEqual(sent);
        });
        test('push mode', async () => {
            const received: string[] = [];
            await new Promise<void>((resolve, reject) => {
                const call = client.tests.echoObjectStream({
                    onMessage: (item) => received.push(item.string),
                    onError: reject,
                    onClose: resolve,
                });
                void (async () => {
                    await call.send({ ...input, string: 'a' });
                    await call.send({ ...input, string: 'b' });
                    await call.end();
                })();
            });
            expect(received).toStrictEqual(['a', 'b']);
        });
        test('cancelling ends the stream quietly', async () => {
            const call = client.tests.echoObjectStream();
            await call.send(input);
            for await (const item of call) {
                expect(item.string).toBe(input.string);
                break;
            }
        });
    });
});

test('[http] an expired logical connection is replaced', async () => {
    const httpClient = new TestClient({ baseUrl, headers, transport: 'http' });
    const upload = async () => {
        const call = httpClient.tests.uploadChatMessages();
        await call.send(chatMessage('a'));
        return (await call.end()).count;
    };
    expect(await upload()).toBe(1);
    // the test server closes idle logical connections after 1000ms
    await sleep(1500);
    expect(await upload()).toBe(1);
    await httpClient.close();
});

test("[http] a logical connection can't be used by someone else", async () => {
    const connect = await fetch(`${baseUrl}/rpcs/arri/connect`, {
        method: 'POST',
        headers,
    });
    expect(connect.status).toBe(200);
    const { connectionId } = (await connect.json()) as {
        connectionId: string;
    };
    const call = (testHeader: string) =>
        fetch(`${baseUrl}/rpcs/tests/send-object`, {
            method: 'POST',
            headers: {
                'x-test-header': testHeader,
                'arri-connection-id': connectionId,
                'req-id': crypto.randomUUID(),
                'content-type': 'application/json',
            },
            body: '{}',
        });
    // the test server identifies requesters by x-test-header
    const res = await call('someone-else');
    expect(res.status).toBe(404);
    expect(await res.json()).toMatchObject({
        code: 'NOT_FOUND',
        type: 'UNKNOWN_CONNECTION',
    });
    // the opener can still use it. The body is invalid, so it fails after the identity check
    expect((await call(headers['x-test-header'])).status).toBe(400);
});

test('enum types resolve properly', async () => {
    assertType<ObjectWithEveryTypeEnumerator>(
        $$ObjectWithEveryTypeEnumerator.values[0]!,
    );
});

test('a transport can be chosen per call', async () => {
    const client = new TestClient({ baseUrl, headers });
    const [overHttp, overWs] = await Promise.all([
        client.tests.sendObject(input),
        client.tests.sendObject(input, { transport: 'ws' }),
    ]);
    await client.close();
    expect(overHttp).toStrictEqual(input);
    expect(overWs).toStrictEqual(input);
});

test('[http] sending an invalid body returns INVALID_INPUT', async () => {
    const res = await fetch(`${baseUrl}/rpcs/tests/send-object`, {
        method: 'POST',
        headers: { ...headers, 'content-type': 'application/json' },
    });
    expect(res.status).toBe(400);
    const body = await res.json();
    expect(body.code).toBe('INVALID_INPUT');
    expect(typeof body.message).toBe('string');
});

describe('browser origins', () => {
    // the only origin the test server allows
    const allowedOrigin = 'https://allowed.arri.test';
    const otherOrigin = 'https://other.arri.test';

    function preflight(origin: string) {
        return fetch(`${baseUrl}/rpcs/tests/send-object`, {
            method: 'OPTIONS',
            headers: {
                origin,
                'access-control-request-method': 'POST',
                'access-control-request-headers': 'content-type, x-test-header',
            },
        });
    }

    test('[http] preflight requests from allowed origins are answered', async () => {
        const res = await preflight(allowedOrigin);
        expect(res.status).toBe(204);
        expect(res.headers.get('access-control-allow-origin')).toBe(
            allowedOrigin,
        );
        expect(res.headers.get('access-control-allow-methods')).toBe('POST');
        expect(res.headers.get('access-control-allow-headers')).toContain(
            'x-test-header',
        );
    });

    test('[http] calls from other origins are rejected', async () => {
        const res = await preflight(otherOrigin);
        expect(res.headers.get('access-control-allow-origin')).toBe(null);
        // text/plain, so a browser would send it without a preflight
        const call = await fetch(`${baseUrl}/rpcs/tests/send-object`, {
            method: 'POST',
            headers: {
                ...headers,
                origin: otherOrigin,
                'content-type': 'text/plain',
            },
            body: '{}',
        });
        expect(call.status).toBe(403);
        expect((await call.json()).code).toBe('PERMISSION_DENIED');
        expect(call.headers.get('access-control-allow-origin')).toBe(null);
    });

    test("[http] calls from the server's own origin are accepted", async () => {
        const res = await fetch(
            `${baseUrl}/rpcs/tests/nested/empty-params-request`,
            {
                method: 'POST',
                headers: { ...headers, origin: baseUrl },
            },
        );
        expect(res.status).toBe(200);
    });

    test('[http] responses to allowed origins carry CORS headers, errors included', async () => {
        const res = await fetch(`${baseUrl}/rpcs/tests/send-object`, {
            method: 'POST',
            headers: { origin: allowedOrigin },
            body: '{}',
        });
        // no x-test-header, so the middleware rejects it
        expect(res.status).toBe(401);
        expect(res.headers.get('access-control-allow-origin')).toBe(
            allowedOrigin,
        );
        expect(res.headers.get('access-control-expose-headers')).toContain(
            'heartbeat-interval',
        );
        expect(res.headers.get('access-control-expose-headers')).toContain(
            'x-request-id',
        );
    });

    /**
     * Sends a raw upgrade request, since WebSocket clients don't let you set the Origin header.
     * Resolves with 101 when the upgrade is accepted, or the status it was rejected with.
     */
    function upgradeStatus(origin?: string): Promise<number> {
        return new Promise((resolve, reject) => {
            const req = httpRequest({
                hostname: '127.0.0.1',
                port,
                path: '/rpcs/arri/ws',
                headers: {
                    connection: 'Upgrade',
                    upgrade: 'websocket',
                    'sec-websocket-version': '13',
                    'sec-websocket-key': 'dGhlIHNhbXBsZSBub25jZQ==',
                    'x-test-header': 'test',
                    ...(origin ? { origin } : {}),
                },
            });
            req.on('upgrade', (res, socket) => {
                socket.destroy();
                resolve(res.statusCode ?? 0);
            });
            req.on('response', (res) => {
                res.resume();
                resolve(res.statusCode ?? 0);
            });
            req.on('error', reject);
            req.end();
        });
    }

    test('[ws] only allowed origins can open a socket', async () => {
        expect(await upgradeStatus(allowedOrigin)).toBe(101);
        expect(await upgradeStatus(otherOrigin)).toBe(403);
        // the server's own origin
        expect(await upgradeStatus(baseUrl)).toBe(101);
        // requests without an Origin don't come from browsers
        expect(await upgradeStatus()).toBe(101);
    });
});

describe('rejected WebSocket connections', () => {
    function rejectedClient(code: string) {
        return new TestClient({
            baseUrl,
            headers,
            transport: 'ws',
            dispatchers: [
                new WsDispatcher({
                    url: `ws://127.0.0.1:${port}/rpcs/arri/ws?reject-connection=${code}`,
                }),
            ],
        });
    }

    test.each(['UNAUTHENTICATED', 'PERMISSION_DENIED'])(
        "calls fail with the server's error (%s)",
        async (code) => {
            const rejected = rejectedClient(code);
            const err = await expectClientError(
                rejected.tests.nested.emptyParamsRequest(),
                code,
            );
            expect(err.message).toBe(`connection rejected with ${code}`);
            await rejected.close();
        },
    );

    test("output streams don't reconnect after a rejection", async () => {
        const rejected = rejectedClient('UNAUTHENTICATED');
        let opens = 0;
        const stream = rejected.tests.streamMessages(
            { channelId: '1' },
            { onOpen: () => opens++ },
        );
        await expectClientError(
            (async () => {
                for await (const _ of stream) {
                    // nothing arrives
                }
            })(),
            'UNAUTHENTICATED',
        );
        expect(opens).toBe(0);
        await rejected.close();
    });
});

test('arri.describe returns the app definition', async () => {
    const res = await fetch(`${baseUrl}/rpcs/arri/describe`, {
        method: 'POST',
        headers,
    });
    expect(res.status).toBe(200);
    const def = await res.json();
    expect(def.schemaVersion).toBe('0.1.0');
    expect(def.info.version).toBe('10');
    const everyKind = ['unary', 'out_stream', 'in_stream', 'duplex_stream'];
    expect(def.transports).toStrictEqual({
        http: { prefix: '/rpcs', supportedKinds: everyKind },
        ws: { path: '/rpcs/arri/ws', supportedKinds: everyKind },
    });
    expect(def.procedures['tests.sendObject'].httpPath).toBe(
        '/rpcs/tests/send-object',
    );
    expect(TestClient.transports).toStrictEqual(def.transports);
    expect(def.definitions.ManuallyAddedModel).toBeDefined();
});
