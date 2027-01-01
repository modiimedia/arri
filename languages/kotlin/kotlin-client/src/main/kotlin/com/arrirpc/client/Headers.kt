package com.arrirpc.client

/**
 * The headers that map to fields of specific message types, in canonical order. They can't be used
 * as custom headers.
 */
val RESERVED_HEADERS: List<String> = listOf(
    "req-id",
    "content-type",
    "accept",
    "client-version",
    "msg-id",
    "last-msg-id",
    "heartbeat-interval",
    "reason",
)

/**
 * Header keys starting with this prefix are reserved for transport bindings (e.g. the HTTP
 * binding's `arri-connection-id`). They can't be used as custom headers.
 */
const val BINDING_HEADER_PREFIX = "arri-"

/** Whether a lowercase header key is one of [RESERVED_HEADERS] */
fun isReservedHeader(lowercaseKey: String): Boolean = lowercaseKey in RESERVED_HEADERS

/** Whether a lowercase header key starts with [BINDING_HEADER_PREFIX] */
fun isBindingHeader(lowercaseKey: String): Boolean = lowercaseKey.startsWith(BINDING_HEADER_PREFIX)

/** Whether [key] is one or more HTTP token characters */
fun isValidHeaderKey(key: String): Boolean = key.isNotEmpty() && key.all { isTokenChar(it) }

private fun isTokenChar(c: Char): Boolean =
    c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c in "!#$%&'*+.^_`|~-"

/** Whether [value] only contains printable ASCII characters and tabs */
fun isValidHeaderValue(value: String): Boolean = value.all { isValidHeadChar(it.code) }

internal fun isValidHeadChar(code: Int): Boolean = code == 0x09 || code in 0x20..0x7e

/** Removes leading and trailing spaces and tabs */
fun trimHeaderValue(value: String): String = value.trim(' ', '\t')

/** A header key or value breaks Arri's header rules */
class InvalidHeaderException(val key: String, message: String) : IllegalArgumentException(message)

/**
 * The custom headers of a message.
 *
 * - Keys are case-insensitive and stored lowercase. They must be HTTP token characters.
 * - Reserved keys (see [RESERVED_HEADERS]) and keys starting with `arri-` can't be used.
 * - Values are trimmed of spaces and tabs, and may only contain printable ASCII and tabs.
 *
 * Headers keep the order they were added in, which is the order they're encoded in. Not safe for
 * concurrent use.
 */
class ArriHeaders() : Iterable<Pair<String, String>> {
    private val entries = LinkedHashMap<String, String>()

    /** Adds every pair in order. Throws [InvalidHeaderException] on the first invalid one. */
    constructor(vararg pairs: Pair<String, String>) : this() {
        for ((key, value) in pairs) append(key, value)
    }

    val size: Int get() = entries.size

    fun isEmpty(): Boolean = entries.isEmpty()

    operator fun get(key: String): String? = entries[key.lowercase()]

    fun has(key: String): Boolean = entries.containsKey(key.lowercase())

    /** Sets a header, replacing any value it had. Throws [InvalidHeaderException]. */
    operator fun set(key: String, value: String) {
        val (normalizedKey, normalizedValue) = validate(key, value)
        entries[normalizedKey] = normalizedValue
    }

    /**
     * Adds a value to a header. Values of a header that already exists are joined with ", ".
     * Throws [InvalidHeaderException].
     */
    fun append(key: String, value: String) {
        val (normalizedKey, normalizedValue) = validate(key, value)
        val existing = entries[normalizedKey]
        entries[normalizedKey] = if (existing == null) normalizedValue else "$existing, $normalizedValue"
    }

    fun delete(key: String) {
        entries.remove(key.lowercase())
    }

    /** Every header as a lowercase key and its value, in order */
    override fun iterator(): Iterator<Pair<String, String>> =
        entries.entries.map { it.key to it.value }.iterator()

    fun toMap(): Map<String, String> = LinkedHashMap(entries)

    fun copy(): ArriHeaders {
        val result = ArriHeaders()
        result.entries.putAll(entries)
        return result
    }

    /** For the parser, which has validated the header already */
    internal fun setValidated(lowercaseKey: String, value: String) {
        entries[lowercaseKey] = value
    }

    override fun equals(other: Any?): Boolean =
        other is ArriHeaders && entries.entries.toList() == other.entries.entries.toList()

    override fun hashCode(): Int = entries.hashCode()

    override fun toString(): String = "ArriHeaders(${entries.entries.joinToString { "${it.key}: ${it.value}" }})"

    private fun validate(key: String, value: String): Pair<String, String> {
        if (!isValidHeaderKey(key)) {
            throw InvalidHeaderException(
                key,
                "Invalid header key \"$key\". Header keys may only contain valid HTTP token characters.",
            )
        }
        val normalizedKey = key.lowercase()
        if (isReservedHeader(normalizedKey)) {
            throw InvalidHeaderException(
                normalizedKey,
                "\"$normalizedKey\" is a reserved header and cannot be used as a custom header.",
            )
        }
        if (isBindingHeader(normalizedKey)) {
            throw InvalidHeaderException(
                normalizedKey,
                "\"$normalizedKey\" cannot be used as a custom header. Header keys starting with \"$BINDING_HEADER_PREFIX\" are reserved for transport bindings.",
            )
        }
        val normalizedValue = trimHeaderValue(value)
        if (!isValidHeaderValue(normalizedValue)) {
            throw InvalidHeaderException(
                normalizedKey,
                "Invalid value for header \"$normalizedKey\". Header values may only contain printable ASCII characters and tabs.",
            )
        }
        return normalizedKey to normalizedValue
    }
}
