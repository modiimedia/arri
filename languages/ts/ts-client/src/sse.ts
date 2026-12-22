export interface SseEvent {
    event: string | undefined;
    id: string | undefined;
    data: string;
}

/**
 * Parses a Server-Sent Events stream. Follows the WHATWG parsing rules: `\n`, `\r\n`, and `\r` all end
 * a line, lines starting with `:` are comments, and an event is only dispatched if it has a `data`
 * line. Cancels the body if the consumer stops early.
 */
export async function* readSse(
    body: ReadableStream<Uint8Array>,
): AsyncGenerator<SseEvent> {
    const reader = body.getReader();
    const decoder = new TextDecoder('utf8');
    let buffer = '';
    let event: string | undefined;
    let id: string | undefined;
    let data: string[] = [];
    let hasData = false;
    let isDone = false;
    try {
        while (!isDone) {
            const chunk = await reader.read();
            if (chunk.done) {
                isDone = true;
                buffer += decoder.decode();
            } else {
                buffer += decoder.decode(chunk.value, { stream: true });
            }
            let lineEnd = findLineEnd(buffer);
            while (lineEnd) {
                const line = buffer.slice(0, lineEnd.index);
                buffer = buffer.slice(lineEnd.index + lineEnd.length);
                if (line === '') {
                    if (hasData) yield { event, id, data: data.join('\n') };
                    event = undefined;
                    data = [];
                    hasData = false;
                } else if (!line.startsWith(':')) {
                    const colon = line.indexOf(':');
                    const field = colon === -1 ? line : line.slice(0, colon);
                    let value = colon === -1 ? '' : line.slice(colon + 1);
                    if (value.startsWith(' ')) value = value.slice(1);
                    switch (field) {
                        case 'event':
                            event = value;
                            break;
                        case 'data':
                            data.push(value);
                            hasData = true;
                            break;
                        case 'id':
                            if (!value.includes('\0')) id = value;
                            break;
                    }
                }
                lineEnd = findLineEnd(buffer);
            }
        }
    } finally {
        if (!isDone) await reader.cancel().catch(() => {});
        reader.releaseLock();
    }
}

function findLineEnd(
    buffer: string,
): { index: number; length: number } | undefined {
    for (let i = 0; i < buffer.length; i++) {
        const char = buffer[i];
        if (char === '\n') return { index: i, length: 1 };
        if (char === '\r') {
            // a trailing \r may be the first half of \r\n. wait for more input
            if (i === buffer.length - 1) return undefined;
            return { index: i, length: buffer[i + 1] === '\n' ? 2 : 1 };
        }
    }
    return undefined;
}
