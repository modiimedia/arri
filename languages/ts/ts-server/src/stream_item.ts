const STREAM_ITEM = Symbol.for('arri.streamItem');

export interface StreamItemOptions {
    /**
     * Identifies the item so a client that reconnects can resume after it. The client sends the id of
     * the last item it received as `call.lastMsgId`. Must be a valid header value (no line breaks).
     */
    msgId?: string;
}

/**
 * An output stream item with options attached. Create one with {@link defineStreamItem}.
 */
export interface StreamItem<T> {
    readonly [STREAM_ITEM]: true;
    readonly value: T;
    readonly msgId: string | undefined;
}

/**
 * What output stream and bidirectional stream handlers yield: an item, or an item with options
 */
export type StreamOutput<T> = T | StreamItem<T>;

/**
 * Attach options, such as an id, to an output stream item:
 *
 * ```ts
 * async *handler(input, call) {
 *     // undefined on a fresh call, the id of the last item the client received when it reconnects
 *     let index = call.lastMsgId === undefined ? 0 : Number(call.lastMsgId) + 1;
 *     for (; index < events.length; index++) {
 *         yield defineStreamItem(events[index], { msgId: String(index) });
 *     }
 * }
 * ```
 */
export function defineStreamItem<T>(
    value: T,
    options: StreamItemOptions = {},
): StreamItem<T> {
    return { [STREAM_ITEM]: true, value, msgId: options.msgId };
}

export function isStreamItem(input: unknown): input is StreamItem<unknown> {
    return (
        typeof input === 'object' &&
        input !== null &&
        (input as Record<PropertyKey, unknown>)[STREAM_ITEM] === true
    );
}
