/**
 * The kinds of procedure. See "Overview" in the Arri RPC spec.
 *
 * - `unary`: one input, one output
 * - `out_stream`: one input, a stream of outputs
 * - `in_stream`: a stream of inputs, one output
 * - `duplex_stream`: a stream of inputs and a stream of outputs
 */
export const RPC_KINDS = [
    'unary',
    'out_stream',
    'in_stream',
    'duplex_stream',
] as const;

export type RpcKind = (typeof RPC_KINDS)[number];

export function isRpcKind(input: unknown): input is RpcKind {
    return typeof input === 'string' && RPC_KINDS.includes(input as RpcKind);
}

const KIND_DESCRIPTIONS: Record<RpcKind, string> = {
    unary: 'a unary procedure',
    out_stream: 'an output stream',
    in_stream: 'an input stream',
    duplex_stream: 'a bidirectional stream',
};

/**
 * The `data` of the `UNIMPLEMENTED` error for a call on a transport that doesn't carry its kind.
 * See "Choosing a Transport" in the Arri RPC spec.
 */
export interface UnsupportedKindData {
    /** The transport the call was made on */
    transport: string;
    kind: RpcKind;
    /** The server's transports that do carry this kind, in its order of preference */
    availableTransports: string[];
}

/**
 * The message and data of the `UNIMPLEMENTED` error for a call on a transport that doesn't carry
 * its kind. Servers and clients use the same wording.
 */
export function unsupportedKindError(
    rpcName: string,
    data: UnsupportedKindData,
): { message: string; data: UnsupportedKindData } {
    const { transport, kind, availableTransports } = data;
    const quoted = availableTransports.map((t) => `"${t}"`);
    const alternatives =
        quoted.length === 0
            ? "None of the server's transports carry it."
            : `It's available over ${joinWithAnd(quoted)}.`;
    return {
        message: `"${rpcName}" is ${KIND_DESCRIPTIONS[kind]}, which the server doesn't serve over "${transport}". ${alternatives}`,
        data,
    };
}

function joinWithAnd(items: string[]): string {
    if (items.length <= 2) return items.join(' and ');
    return `${items.slice(0, -1).join(', ')} and ${items[items.length - 1]}`;
}
