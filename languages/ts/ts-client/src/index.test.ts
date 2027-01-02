import { INT64_MAX, INT64_MIN, UINT64_MAX } from './_index';

test('64 bit integer limits', () => {
    expect(INT64_MIN).toBe(BigInt(-1) * BigInt(2) ** BigInt(63));
    expect(INT64_MAX).toBe(BigInt(2) ** BigInt(63) - BigInt(1));
    expect(UINT64_MAX).toBe(BigInt(2) ** BigInt(64) - BigInt(1));
});
