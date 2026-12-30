export interface NullableOptionRules {
    /** Used when the option is left out */
    default: number;
    /** The values allowed besides `null` */
    allowed: 'positive' | 'positive_integer' | 'zero_or_more';
    /** What `null` does, to finish the error message, e.g. `for no limit` */
    nullMeans: string;
}

const ALLOWED_DESCRIPTIONS: Record<NullableOptionRules['allowed'], string> = {
    positive: 'a positive number',
    positive_integer: 'a positive integer',
    zero_or_more: 'zero or more',
};

function isAllowed(value: number, allowed: NullableOptionRules['allowed']) {
    if (!Number.isFinite(value)) return false;
    switch (allowed) {
        case 'positive':
            return value > 0;
        case 'positive_integer':
            return value > 0 && Number.isInteger(value);
        case 'zero_or_more':
            return value >= 0;
    }
}

/**
 * Reads a limit or timeout option that `null` turns off. Left out (`undefined`), it's
 * `rules.default`. `null` stays `null`. Anything else must be a finite number of the kind
 * `rules.allowed` says, so `Infinity` is rejected in favor of `null`.
 *
 * Read these options only through this, never with `??`, which would turn `null` back into the
 * default. The result is never `undefined`.
 */
export function nullableOption(
    name: string,
    value: number | null | undefined,
    rules: NullableOptionRules,
): number | null {
    if (value === undefined) return rules.default;
    if (value === null) return null;
    if (typeof value === 'number' && isAllowed(value, rules.allowed)) {
        return value;
    }
    throw new Error(
        `${name} must be ${ALLOWED_DESCRIPTIONS[rules.allowed]}, or null ${rules.nullMeans}. Got ${String(value)}.`,
    );
}
