package com.arrirpc.client

/**
 * The kinds of procedure. See "Overview" in the Arri RPC spec.
 */
enum class RpcKind(
    /** The kind's name in app definitions, e.g. `out_stream` */
    val value: String,
    /** Used in error messages, e.g. "an output stream" */
    internal val description: String,
) {
    /** One input, one output */
    Unary("unary", "a unary procedure"),

    /** One input, a stream of outputs */
    OutStream("out_stream", "an output stream"),

    /** A stream of inputs, one output */
    InStream("in_stream", "an input stream"),

    /** A stream of inputs and a stream of outputs */
    DuplexStream("duplex_stream", "a bidirectional stream");

    val isInputStream: Boolean get() = this == InStream || this == DuplexStream
    val isOutputStream: Boolean get() = this == OutStream || this == DuplexStream

    companion object {
        /** The kind with this name in app definitions, or null if there's none */
        fun fromValue(value: String): RpcKind? = entries.firstOrNull { it.value == value }
    }
}
