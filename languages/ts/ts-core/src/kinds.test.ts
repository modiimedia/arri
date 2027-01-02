import { isRpcKind, unsupportedKindError } from './kinds';

test('isRpcKind()', () => {
    expect(isRpcKind('unary')).toBe(true);
    expect(isRpcKind('duplex_stream')).toBe(true);
    expect(isRpcKind('stream')).toBe(false);
    expect(isRpcKind(undefined)).toBe(false);
});

test('unsupportedKindError()', () => {
    expect(
        unsupportedKindError('chat.send', {
            transport: 'http',
            kind: 'in_stream',
            availableTransports: ['ws'],
        }),
    ).toStrictEqual({
        message:
            '"chat.send" is an input stream, which the server doesn\'t serve over "http". It\'s available over "ws".',
        data: {
            transport: 'http',
            kind: 'in_stream',
            availableTransports: ['ws'],
        },
    });
    expect(
        unsupportedKindError('chat.join', {
            transport: 'http',
            kind: 'duplex_stream',
            availableTransports: ['ws', 'tcp', 'quic'],
        }).message,
    ).toBe(
        '"chat.join" is a bidirectional stream, which the server doesn\'t serve over "http". It\'s available over "ws", "tcp" and "quic".',
    );
    expect(
        unsupportedKindError('ping', {
            transport: 'udp',
            kind: 'unary',
            availableTransports: [],
        }).message,
    ).toBe(
        '"ping" is a unary procedure, which the server doesn\'t serve over "udp". None of the server\'s transports carry it.',
    );
});
