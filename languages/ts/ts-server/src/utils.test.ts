import { describe, expect, test } from 'vitest';

import { requestPathname } from './utils';

describe('requestPathname', () => {
    const urls = [
        'http://localhost:3000/echo',
        'http://localhost:3000/echo?x=1',
        'http://localhost:3000/echo?x=/a/b',
        'http://localhost:3000/rpcs/users/get-user/',
        'http://localhost:3000/',
        'http://localhost:3000',
        'http://localhost:3000?x=1',
        'https://[::1]:8443/echo',
        'http://user:pass@example.com/echo',
        'http://localhost/a%2Fb',
        'http://localhost/%7Euser',
        'http://localhost/echo#fragment',
        'http://localhost/echo#frag?x=1',
        // these need the URL parser: dot segments, separators and characters it encodes
        'http://localhost/rpcs/../echo',
        'http://localhost/rpcs/./echo',
        'http://localhost/rpcs/%2e%2e/echo',
        'http://localhost/rpcs/.%2E/echo',
        'http://localhost/rpcs/..',
        'http://localhost/a\\b',
        'http://localhost/a b',
        'http://localhost/a"b',
        'http://localhost/caf\u00e9',
        'http://localhost/a\u0001b',
        'http://localhost/a{b}',
        // dots that aren't whole segments stay as they are
        'http://localhost/v1.2/echo',
        'http://localhost/.well-known/x',
        'http://localhost/a..b',
    ];
    test.each(urls)('%s matches new URL()', (url) => {
        expect(requestPathname(url)).toBe(new URL(url).pathname);
    });
});
