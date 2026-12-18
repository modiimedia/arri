import {
    ArriErrorPayload,
    ArriHeaders,
    DEFAULT_CONTENT_TYPE,
    ErrorCode,
    ErrorMessage,
} from '@arrirpc/core';

import { textEncoder } from './utils';

interface ArriErrorOptions {
    message?: string;
    type?: string;
    data?: any;
}

export class ArriError extends Error {
    code: ErrorCode;
    type?: string;
    data?: any;
    includeTrace: boolean = false;
    constructor(code: ErrorCode, options: ArriErrorOptions = {}) {
        super(options.message ?? `${code}`);
        this.code = code;
        this.type = options.type;
        this.data = options.data;
    }

    /**
     * Errors are always sent as JSON. The spec allows falling back to JSON when the requested
     * content type can't be produced, and every implementation supports it.
     */
    toMessage(reqId: string | undefined): ErrorMessage {
        return {
            type: 'ERROR',
            reqId,
            contentType: DEFAULT_CONTENT_TYPE,
            headers: new ArriHeaders(),
            body: textEncoder.encode(JSON.stringify(this)),
        };
    }

    toJSON(): ArriErrorPayload {
        return {
            code: this.code,
            message: this.message,
            type: this.type,
            data: this.data,
            trace: this.includeTrace ? this.stack?.split('\n') : undefined,
        };
    }

    static fromUnknown(err: unknown): ArriError {
        if (err instanceof ArriError) return err;
        if (err instanceof Error) {
            return new ArriError('UNKNOWN', {
                message: err.message,
                data: err,
            });
        }
        return new ArriError('UNKNOWN', {
            message: `unknown error`,
            data: err,
        });
    }
}

export function defineError(
    code: ErrorCode,
    options?: ArriErrorOptions,
): ArriError {
    return new ArriError(code, options);
}
