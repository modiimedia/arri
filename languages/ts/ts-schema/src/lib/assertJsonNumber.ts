/**
 * Throws if the number is NaN or Infinity since JSON has no way to represent them
 */
export function assertJsonNumber(input: number, instancePath: string) {
    if (Number.isNaN(input) || input === Infinity || input === -Infinity) {
        throw new Error(
            `Expected number at ${instancePath || '/'} got ${input}`,
        );
    }
}
