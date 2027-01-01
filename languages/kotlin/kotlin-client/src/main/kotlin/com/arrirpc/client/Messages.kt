package com.arrirpc.client

import java.io.ByteArrayOutputStream

/** The version of the wire protocol. Only the major version is sent. */
const val PROTOCOL_VERSION = "0"

/** The start of the first line of every message */
const val PROTOCOL_PREFIX = "ARRIRPC/$PROTOCOL_VERSION"

/** The content type whenever a message doesn't specify one */
const val DEFAULT_CONTENT_TYPE = "application/json"

/** The longest a request id may be */
const val MAX_REQ_ID_LENGTH = 128

/**
 * An Arri message. See "Message Format" in the Arri RPC spec.
 *
 * Optional fields are null when the message doesn't have them. A body is null when the message has
 * none; an empty body is the same as no body.
 */
sealed interface ArriMessage {
    /** The message type as written on the wire, e.g. `STREAM_DATA` */
    val type: String

    /** The encoding of this message in the canonical message format */
    fun encode(): ByteArray = encodeMessage(this)

    companion object {
        /** Parses a message. Throws [MessageParseException]. */
        fun parse(input: ByteArray): ArriMessage = parseMessage(input)

        /** Parses a message sent by a server. Throws [MessageParseException]. */
        fun parseServer(input: ByteArray): ServerMessage {
            val msg = parseMessage(input)
            return msg as? ServerMessage
                ?: throw MessageParseException("${msg.type} cannot be sent by a server.", msg.reqId)
        }

        /** Parses a message sent by a client. Throws [MessageParseException]. */
        fun parseClient(input: ByteArray): ClientMessage {
            val msg = parseMessage(input)
            return msg as? ClientMessage
                ?: throw MessageParseException("${msg.type} cannot be sent by a client.", msg.reqId)
        }
    }
}

/** A message clients send */
sealed interface ClientMessage : ArriMessage

/** A message servers send */
sealed interface ServerMessage : ArriMessage

/**
 * The messages a dispatcher yields for one call: `OK` for unary calls and input streams;
 * `STREAM_START` and then any number of `STREAM_DATA` for output and bidirectional streams.
 */
sealed interface CallResponse : ServerMessage

/** The request id of a message that belongs to a call, or null for connection-level messages */
val ArriMessage.reqId: String?
    get() = when (this) {
        is InvocationMessage -> reqId
        is OkMessage -> reqId
        is ErrorMessage -> reqId
        is StreamStartMessage -> reqId
        is StreamDataMessage -> reqId
        is StreamEndMessage -> reqId
        is CancelMessage -> reqId
        is ConnectionStartMessage, is HeartbeatMessage, is GoAwayMessage -> null
    }

/** Starts a call. When the procedure's input is a stream, it has no body. (Client → Server) */
class InvocationMessage(
    val rpcName: String,
    val reqId: String,
    val contentType: String? = null,
    val accept: String? = null,
    val clientVersion: String? = null,
    val lastMsgId: String? = null,
    val headers: ArriHeaders = ArriHeaders(),
    val body: ByteArray? = null,
) : ClientMessage {
    override val type get() = "INVOCATION"
    override fun equals(other: Any?) = other is InvocationMessage && rpcName == other.rpcName &&
        reqId == other.reqId && contentType == other.contentType && accept == other.accept &&
        clientVersion == other.clientVersion && lastMsgId == other.lastMsgId &&
        headers == other.headers && bodiesEqual(body, other.body)

    override fun hashCode() = listOf(rpcName, reqId, contentType, accept, clientVersion, lastMsgId, headers).hashCode()
    override fun toString() = describe("rpcName" to rpcName, "reqId" to reqId, "contentType" to contentType,
        "accept" to accept, "clientVersion" to clientVersion, "lastMsgId" to lastMsgId, "headers" to headers,
        "body" to body?.decodeToString())
}

/** The result of a call whose output isn't a stream. Ends the call. (Server → Client) */
class OkMessage(
    val reqId: String,
    val contentType: String? = null,
    val headers: ArriHeaders = ArriHeaders(),
    val body: ByteArray? = null,
) : CallResponse {
    override val type get() = "OK"
    override fun equals(other: Any?) = other is OkMessage && reqId == other.reqId &&
        contentType == other.contentType && headers == other.headers && bodiesEqual(body, other.body)

    override fun hashCode() = listOf(reqId, contentType, headers).hashCode()
    override fun toString() = describe("reqId" to reqId, "contentType" to contentType, "headers" to headers,
        "body" to body?.decodeToString())
}

/**
 * The call failed. Ends the call. Without a [reqId] it's a connection-level error.
 * (Server → Client)
 */
class ErrorMessage(
    val reqId: String? = null,
    val contentType: String? = null,
    val headers: ArriHeaders = ArriHeaders(),
    val body: ByteArray? = null,
) : ServerMessage {
    override val type get() = "ERROR"
    override fun equals(other: Any?) = other is ErrorMessage && reqId == other.reqId &&
        contentType == other.contentType && headers == other.headers && bodiesEqual(body, other.body)

    override fun hashCode() = listOf(reqId, contentType, headers).hashCode()
    override fun toString() = describe("reqId" to reqId, "contentType" to contentType, "headers" to headers,
        "body" to body?.decodeToString())
}

/**
 * Starts a stream, and sets the content type of its items. (Both directions)
 */
data class StreamStartMessage(
    val reqId: String,
    val contentType: String? = null,
    val headers: ArriHeaders = ArriHeaders(),
) : ClientMessage, CallResponse {
    override val type get() = "STREAM_START"
}

/** One stream item. (Both directions) */
class StreamDataMessage(
    val reqId: String,
    val msgId: String? = null,
    val body: ByteArray? = null,
) : ClientMessage, CallResponse {
    override val type get() = "STREAM_DATA"
    override fun equals(other: Any?) = other is StreamDataMessage && reqId == other.reqId &&
        msgId == other.msgId && bodiesEqual(body, other.body)

    override fun hashCode() = listOf(reqId, msgId).hashCode()
    override fun toString() = describe("reqId" to reqId, "msgId" to msgId, "body" to body?.decodeToString())
}

/**
 * Ends a stream. From the client: it's done sending input. From the server: the call is complete.
 * (Both directions)
 */
data class StreamEndMessage(val reqId: String, val reason: String? = null) : ClientMessage, ServerMessage {
    override val type get() = "STREAM_END"
}

/** The client is abandoning the call. Ends the call. (Client → Server) */
data class CancelMessage(val reqId: String, val reason: String? = null) : ClientMessage {
    override val type get() = "CANCEL"
}

/** Sent once when a connection is established. (Server → Client) */
data class ConnectionStartMessage(val heartbeatIntervalMs: Long? = null) : ServerMessage {
    override val type get() = "CONNECTION_START"
}

/** Keeps the connection alive. (Server → Client) */
data class HeartbeatMessage(val heartbeatIntervalMs: Long? = null) : ServerMessage {
    override val type get() = "HEARTBEAT"
}

/**
 * The server is going away: start no new calls on this connection, and reconnect once the calls in
 * progress finish. (Server → Client)
 */
data class GoAwayMessage(val reason: String? = null) : ServerMessage {
    override val type get() = "GOAWAY"
}

private fun bodiesEqual(a: ByteArray?, b: ByteArray?): Boolean =
    (a == null || a.isEmpty()) && (b == null || b.isEmpty()) || (a != null && b != null && a.contentEquals(b))

private fun ArriMessage.describe(vararg fields: Pair<String, Any?>) =
    "$type(${fields.filter { it.second != null }.joinToString { "${it.first}=${it.second}" }})"

/** A message can't be encoded because its rpc name or a header value is invalid */
class MessageEncodingException(message: String) : IllegalArgumentException(message)

/**
 * A message failed to parse. [reqId] is the message's `req-id` if it could still be found, so the
 * receiver can fail the right call.
 */
class MessageParseException(message: String, val reqId: String? = null) : Exception(message)

fun isValidReqId(value: String): Boolean = value.length <= MAX_REQ_ID_LENGTH && isVisibleAscii(value)

fun isValidRpcName(value: String): Boolean = isVisibleAscii(value)

private fun isVisibleAscii(value: String) = value.isNotEmpty() && value.all { it.code in 0x21..0x7e }

/** Encodes a message in the canonical message format. Throws [MessageEncodingException]. */
fun encodeMessage(msg: ArriMessage): ByteArray {
    val head = StringBuilder()
    head.append(PROTOCOL_PREFIX).append(' ').append(msg.type)
    if (msg is InvocationMessage) {
        if (!isValidRpcName(msg.rpcName)) {
            throw MessageEncodingException("Invalid rpc name \"${msg.rpcName}\". Rpc names must be non-empty visible ASCII characters.")
        }
        head.append(' ').append(msg.rpcName)
    }
    head.append('\n')
    fun header(key: String, value: String?) {
        if (value.isNullOrEmpty()) return
        val trimmed = trimHeaderValue(value)
        if (key == "req-id" && !isValidReqId(trimmed)) {
            throw MessageEncodingException("Invalid req-id \"$trimmed\". Request ids must be 1-$MAX_REQ_ID_LENGTH visible ASCII characters.")
        }
        if (!isValidHeaderValue(trimmed)) {
            throw MessageEncodingException("Invalid value for header \"$key\". Header values may only contain printable ASCII characters and tabs.")
        }
        head.append(key).append(": ").append(trimmed).append('\n')
    }

    fun custom(headers: ArriHeaders) {
        for ((key, value) in headers) head.append(key).append(": ").append(value).append('\n')
    }
    var body: ByteArray? = null
    when (msg) {
        is InvocationMessage -> {
            header("req-id", msg.reqId)
            header("content-type", msg.contentType)
            header("accept", msg.accept)
            header("client-version", msg.clientVersion)
            header("last-msg-id", msg.lastMsgId)
            custom(msg.headers)
            body = msg.body
        }

        is OkMessage -> {
            header("req-id", msg.reqId)
            header("content-type", msg.contentType)
            custom(msg.headers)
            body = msg.body
        }

        is ErrorMessage -> {
            header("req-id", msg.reqId)
            header("content-type", msg.contentType)
            custom(msg.headers)
            body = msg.body
        }

        is StreamStartMessage -> {
            header("req-id", msg.reqId)
            header("content-type", msg.contentType)
            custom(msg.headers)
        }

        is StreamDataMessage -> {
            header("req-id", msg.reqId)
            header("msg-id", msg.msgId)
            body = msg.body
        }

        is StreamEndMessage -> {
            header("req-id", msg.reqId)
            header("reason", msg.reason)
        }

        is CancelMessage -> {
            header("req-id", msg.reqId)
            header("reason", msg.reason)
        }

        is ConnectionStartMessage -> header("heartbeat-interval", msg.heartbeatIntervalMs?.toString())
        is HeartbeatMessage -> header("heartbeat-interval", msg.heartbeatIntervalMs?.toString())
        is GoAwayMessage -> header("reason", msg.reason)
    }
    if (msg !is ErrorMessage && msg !is ConnectionStartMessage && msg !is HeartbeatMessage && msg !is GoAwayMessage) {
        if (msg.reqId.isNullOrEmpty()) throw MessageEncodingException("${msg.type} messages require a req-id.")
    }
    head.append('\n')
    val output = ByteArrayOutputStream(head.length + (body?.size ?: 0))
    output.write(head.toString().toByteArray(Charsets.US_ASCII))
    if (body != null) output.write(body)
    return output.toByteArray()
}

private val MESSAGE_TYPES = setOf(
    "INVOCATION", "OK", "ERROR", "STREAM_START", "STREAM_DATA", "STREAM_END", "CANCEL",
    "CONNECTION_START", "HEARTBEAT", "GOAWAY",
)

private fun indexOfHeadEnd(input: ByteArray): Int {
    for (i in 0 until input.size - 1) {
        if (input[i] == '\n'.code.toByte() && input[i + 1] == '\n'.code.toByte()) return i
    }
    return -1
}

/** Parses a message in the Arri message format. Throws [MessageParseException]. */
fun parseMessage(input: ByteArray): ArriMessage {
    val headEnd = indexOfHeadEnd(input)
    if (headEnd < 0) {
        throw MessageParseException("Invalid message. Missing empty line after headers.", recoverReqId(input, input.size))
    }
    for (i in 0 until headEnd) {
        val b = input[i].toInt() and 0xff
        if (b != '\n'.code && !isValidHeadChar(b)) {
            throw MessageParseException(
                "Invalid message. Head contains a non-ASCII or control character at byte $i.",
                recoverReqId(input, headEnd),
            )
        }
    }
    val head = String(input, 0, headEnd, Charsets.US_ASCII)
    val bodyStart = headEnd + 2
    val body = if (input.size > bodyStart) input.copyOfRange(bodyStart, input.size) else null

    val lines = head.split('\n')
    val firstLine = lines[0]
    val reserved = HashMap<String, String>()
    val custom = ArriHeaders()
    var headerError: String? = null
    for (line in lines.drop(1)) {
        val sep = line.indexOf(':')
        if (sep <= 0) {
            headerError = headerError ?: "Invalid header line \"$line\"."
            continue
        }
        val rawKey = line.substring(0, sep)
        if (!isValidHeaderKey(rawKey)) {
            headerError = headerError ?: "Invalid header key \"$rawKey\"."
            continue
        }
        val key = rawKey.lowercase()
        val value = trimHeaderValue(line.substring(sep + 1))
        if (isReservedHeader(key)) {
            if (reserved.containsKey(key)) headerError = headerError ?: "Duplicate header \"$key\"."
            else reserved[key] = value
        } else if (!isBindingHeader(key)) {
            if (custom.has(key)) headerError = headerError ?: "Duplicate header \"$key\"."
            else custom.setValidated(key, value)
        }
    }

    val rawReqId = reserved["req-id"]
    if (rawReqId != null && !isValidReqId(rawReqId)) {
        throw MessageParseException("Invalid req-id \"$rawReqId\". Request ids must be 1-$MAX_REQ_ID_LENGTH visible ASCII characters.")
    }
    val reqId = rawReqId
    fun fail(message: String): Nothing = throw MessageParseException(message, reqId)
    if (headerError != null) fail(headerError)

    val parts = firstLine.split(' ')
    if (!parts[0].startsWith("ARRIRPC/")) fail("Invalid message. Expected first line to start with \"ARRIRPC/\".")
    if (parts[0] != PROTOCOL_PREFIX) {
        fail("Unsupported protocol version \"${parts[0].removePrefix("ARRIRPC/")}\". Expected \"$PROTOCOL_VERSION\".")
    }
    val type = parts.getOrElse(1) { "" }
    if (type !in MESSAGE_TYPES) fail("Unsupported message type \"$type\".")
    var rpcName = ""
    if (type == "INVOCATION") {
        if (parts.size != 3 || parts[2].isEmpty()) fail("Invalid INVOCATION message. Expected exactly one rpc name.")
        rpcName = parts[2]
    } else if (parts.size != 2) {
        fail("Invalid $type message. Unexpected content in first line.")
    }

    var heartbeatInterval: Long? = null
    val rawInterval = reserved["heartbeat-interval"]
    if (rawInterval != null) {
        heartbeatInterval = if (rawInterval.isNotEmpty() && rawInterval.all { it in '0'..'9' }) rawInterval.toLongOrNull() else null
        if (heartbeatInterval == null) fail("Invalid heartbeat-interval \"$rawInterval\". Expected a non-negative integer.")
    }
    fun opt(key: String) = reserved[key]?.ifEmpty { null }

    when (type) {
        "ERROR" -> return ErrorMessage(reqId, opt("content-type"), custom, body)
        "CONNECTION_START" -> return ConnectionStartMessage(heartbeatInterval)
        "HEARTBEAT" -> return HeartbeatMessage(heartbeatInterval)
        "GOAWAY" -> return GoAwayMessage(opt("reason"))
    }
    if (reqId == null) fail("$type messages require a req-id.")
    return when (type) {
        "INVOCATION" -> InvocationMessage(
            rpcName = rpcName,
            reqId = reqId,
            contentType = opt("content-type"),
            accept = opt("accept"),
            clientVersion = opt("client-version"),
            lastMsgId = opt("last-msg-id"),
            headers = custom,
            body = body,
        )

        "OK" -> OkMessage(reqId, opt("content-type"), custom, body)
        "STREAM_START" -> StreamStartMessage(reqId, opt("content-type"), custom)
        "STREAM_DATA" -> StreamDataMessage(reqId, opt("msg-id"), body)
        "STREAM_END" -> StreamEndMessage(reqId, opt("reason"))
        "CANCEL" -> CancelMessage(reqId, opt("reason"))
        else -> fail("Unsupported message type \"$type\".")
    }
}

/**
 * Looks for a valid `req-id` line in the first [end] bytes, so a message that fails to parse can
 * still be reported for the right call
 */
private fun recoverReqId(input: ByteArray, end: Int): String? {
    var start = 0
    while (start < end) {
        var lineEnd = start
        while (lineEnd < end && input[lineEnd] != '\n'.code.toByte()) lineEnd++
        val length = lineEnd - start
        if (length > 7) {
            val prefix = String(input, start, 7, Charsets.ISO_8859_1)
            if (prefix.equals("req-id:", ignoreCase = true)) {
                var valid = true
                for (i in start until lineEnd) {
                    if (!isValidHeadChar(input[i].toInt() and 0xff)) {
                        valid = false
                        break
                    }
                }
                if (valid) {
                    val value = trimHeaderValue(String(input, start + 7, length - 7, Charsets.ISO_8859_1))
                    return if (isValidReqId(value)) value else null
                }
            }
        }
        start = lineEnd + 1
    }
    return null
}
