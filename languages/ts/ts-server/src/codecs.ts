import { DEFAULT_CONTENT_TYPE, Err, Ok, Result } from '@arrirpc/core';
import { ValueError } from '@arrirpc/schema';

import { PreparedSchema } from './schemas';
import { textDecoder, textEncoder } from './utils';

/**
 * Converts between bytes and values for a single content type.
 *
 * A procedure without a schema for one side has no body on that side: `decode` is not called and
 * `encode` is replaced with an empty body.
 *
 * Codecs receive a {@link PreparedSchema}, which may be backed by compiled or interpreted validators.
 */
export interface Codec {
    readonly contentType: string;
    decode<T>(
        schema: PreparedSchema<T>,
        body: Uint8Array | undefined,
    ): Result<T, ValueError[]>;
    /**
     * Must validate `value` before encoding it. Handler output is only typed, not checked.
     */
    encode<T>(
        schema: PreparedSchema<T>,
        value: T,
    ): Result<Uint8Array, ValueError[]>;
}

export const jsonCodec: Codec = {
    contentType: DEFAULT_CONTENT_TYPE,
    decode(schema, body) {
        const text = body ? textDecoder.decode(body) : undefined;
        return schema.parse(text);
    },
    encode(schema, value) {
        if (!schema.validate(value)) return Err(schema.errors(value));
        const result = schema.serialize(value);
        if (!result.ok) return Err(result.error);
        return Ok(textEncoder.encode(result.value));
    },
};

export class CodecRegistry {
    private readonly codecs = new Map<string, Codec>();

    constructor(codecs: Codec[] = [jsonCodec]) {
        for (const codec of codecs) this.register(codec);
    }

    /**
     * The content types of every registered codec
     */
    get contentTypes(): string[] {
        return [...this.codecs.values()].map((codec) => codec.contentType);
    }

    register(codec: Codec) {
        this.codecs.set(normalizeMediaType(codec.contentType), codec);
    }

    /**
     * The codec for a body's content type. `undefined` means the default (`application/json`).
     */
    forContentType(contentType: string | undefined): Codec | undefined {
        return this.codecs.get(
            normalizeMediaType(contentType ?? DEFAULT_CONTENT_TYPE),
        );
    }

    /**
     * Picks the codec for the response.
     *
     * If `accept` is omitted the response uses the request's content type. Otherwise the first listed
     * media type with a codec wins. Wildcards resolve to `fallback`, then to JSON. Quality values are
     * not ranked yet; list order is used.
     */
    negotiate(accept: string | undefined, fallback: Codec): Codec | undefined {
        if (typeof accept === 'undefined' || accept.trim() === '') {
            return fallback;
        }
        for (const part of accept.split(',')) {
            const mediaType = normalizeMediaType(part);
            if (mediaType === '*/*') return fallback;
            if (mediaType.endsWith('/*')) {
                const prefix = mediaType.slice(0, -1);
                if (fallback.contentType.startsWith(prefix)) return fallback;
                for (const [key, codec] of this.codecs) {
                    if (key.startsWith(prefix)) return codec;
                }
                continue;
            }
            const codec = this.codecs.get(mediaType);
            if (codec) return codec;
        }
        return undefined;
    }
}

function normalizeMediaType(input: string) {
    return (input.split(';')[0] ?? '').trim().toLowerCase();
}
