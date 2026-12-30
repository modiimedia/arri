import { HttpResponse } from './utils';

/**
 * Browser origins that may call the server, in addition to its own:
 *
 * - `'*'`: any origin
 * - a string: one exact origin, e.g. `https://example.com`
 * - a RegExp: origins it matches, e.g. `/^https:\/\/(.+\.)?example\.com$/`
 * - an array of strings and RegExps: origins that match any of them
 * - a function: origins it returns true for
 */
export type AllowedOrigins =
    | '*'
    | string
    | RegExp
    | (string | RegExp)[]
    | ((origin: string) => boolean);

export function isOriginAllowed(
    allowedOrigins: AllowedOrigins,
    origin: string,
): boolean {
    if (allowedOrigins === '*') return true;
    if (typeof allowedOrigins === 'function') return allowedOrigins(origin);
    const patterns = Array.isArray(allowedOrigins)
        ? allowedOrigins
        : [allowedOrigins];
    return patterns.some((pattern) =>
        typeof pattern === 'string' ? pattern === origin : pattern.test(origin),
    );
}

/**
 * Whether a request came from the server's own origin. Compares the host and port only, not the
 * scheme, because proxies that terminate TLS pass `https` requests on as `http`.
 */
export function isSameOrigin(request: Request, origin: string): boolean {
    try {
        return new URL(origin).host === new URL(request.url).host;
    } catch {
        // e.g. `Origin: null`, sent by sandboxed pages and file:// URLs
        return false;
    }
}

/**
 * Whether a request may reach the server. Requests without an `Origin` header don't come from
 * browsers, and requests from the server's own origin are always accepted.
 */
export function isRequestOriginAllowed(
    request: Request,
    allowedOrigins: AllowedOrigins | undefined,
): boolean {
    const origin = request.headers.get('origin');
    if (origin === null) return true;
    if (isSameOrigin(request, origin)) return true;
    return (
        allowedOrigins !== undefined && isOriginAllowed(allowedOrigins, origin)
    );
}

/**
 * How the HTTP adapter responds to browsers on the origins in `allowedOrigins`
 */
export interface CorsOptions {
    /**
     * Let browsers send credentials (cookies and HTTP authentication) with cross-origin calls. The
     * request's origin is then sent back instead of `*`, since browsers reject `*` with credentials.
     * Defaults to false.
     */
    allowCredentials?: boolean;
    /**
     * Request headers browsers may send. Arri's own headers are always allowed. Defaults to whatever
     * headers the browser asks for, since custom headers are defined by the application.
     */
    allowedHeaders?: string[];
    /**
     * Response headers the page may read, in addition to Arri's own. Custom headers a procedure
     * responds with are only visible to browsers on other origins if they're listed here.
     */
    exposedHeaders?: string[];
    /**
     * How long browsers may cache a preflight response, in seconds. Defaults to 600.
     */
    maxAgeSeconds?: number;
}

/** Request headers Arri clients send over HTTP */
const ARRI_REQUEST_HEADERS = [
    'content-type',
    'accept',
    'client-version',
    'last-event-id',
    'arri-connection-id',
    'arri-seq',
];

/** Response headers Arri clients read over HTTP */
const ARRI_RESPONSE_HEADERS = ['arri-connection-id', 'heartbeat-interval'];

const DEFAULT_MAX_AGE_SECONDS = 600;

/**
 * Applies {@link CorsOptions} to requests and responses
 */
export class Cors {
    private readonly allowCredentials: boolean;
    private readonly exposedHeaders: string;
    private readonly maxAge: string;

    constructor(
        private readonly allowedOrigins: AllowedOrigins | undefined,
        private readonly options: CorsOptions = {},
    ) {
        this.allowCredentials = options.allowCredentials ?? false;
        this.exposedHeaders = unique([
            ...ARRI_RESPONSE_HEADERS,
            ...(options.exposedHeaders ?? []),
        ]).join(', ');
        this.maxAge = String(options.maxAgeSeconds ?? DEFAULT_MAX_AGE_SECONDS);
    }

    /**
     * The response to a preflight request. When the origin isn't allowed it carries no CORS headers,
     * so the browser doesn't send the call.
     */
    preflight(request: Request): Response {
        const headers = new Headers({ vary: 'origin' });
        const allowOrigin = this.allowOrigin(request);
        if (allowOrigin) {
            headers.set('access-control-allow-origin', allowOrigin);
            if (this.allowCredentials) {
                headers.set('access-control-allow-credentials', 'true');
            }
            headers.set('access-control-allow-methods', 'POST');
            const allowedHeaders = this.allowedHeaders(request);
            if (allowedHeaders) {
                headers.set('access-control-allow-headers', allowedHeaders);
            }
            headers.set('access-control-max-age', this.maxAge);
            headers.append('vary', 'access-control-request-headers');
        }
        return new HttpResponse(null, { status: 204, headers });
    }

    /**
     * Adds CORS headers to a response to an actual (non-preflight) request
     */
    apply(request: Request, response: Response): Response {
        response.headers.append('vary', 'origin');
        const allowOrigin = this.allowOrigin(request);
        if (!allowOrigin) return response;
        response.headers.set('access-control-allow-origin', allowOrigin);
        if (this.allowCredentials) {
            response.headers.set('access-control-allow-credentials', 'true');
        }
        response.headers.set(
            'access-control-expose-headers',
            this.exposedHeaders,
        );
        return response;
    }

    private allowOrigin(request: Request): string | undefined {
        const origin = request.headers.get('origin');
        if (!origin || !isRequestOriginAllowed(request, this.allowedOrigins)) {
            return undefined;
        }
        if (this.allowedOrigins === '*' && !this.allowCredentials) {
            return '*';
        }
        return origin;
    }

    private allowedHeaders(request: Request): string | undefined {
        if (this.options.allowedHeaders) {
            return unique([
                ...ARRI_REQUEST_HEADERS,
                ...this.options.allowedHeaders.map((h) => h.toLowerCase()),
            ]).join(', ');
        }
        return (
            request.headers.get('access-control-request-headers') ?? undefined
        );
    }
}

function unique(values: string[]): string[] {
    return [...new Set(values)];
}
