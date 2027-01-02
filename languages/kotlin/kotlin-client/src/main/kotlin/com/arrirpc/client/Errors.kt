package com.arrirpc.client

import kotlinx.coroutines.CopyableThrowable
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/**
 * The error codes of the Arri RPC spec. Servers may send codes this client doesn't know, so
 * [ArriClientError.code] is a plain string.
 */
object ErrorCode {
    // Arri errors
    const val PROTOCOL_ERROR = "PROTOCOL_ERROR"
    const val PROCEDURE_NOT_FOUND = "PROCEDURE_NOT_FOUND"
    const val INVALID_INPUT = "INVALID_INPUT"
    const val UNSUPPORTED_CONTENT_TYPE = "UNSUPPORTED_CONTENT_TYPE"
    const val NOT_ACCEPTABLE = "NOT_ACCEPTABLE"
    const val MESSAGE_TOO_LARGE = "MESSAGE_TOO_LARGE"
    const val OUTPUT_ENCODING_ERROR = "OUTPUT_ENCODING_ERROR"

    // General errors
    const val BAD_REQUEST = "BAD_REQUEST"
    const val UNAUTHENTICATED = "UNAUTHENTICATED"
    const val PERMISSION_DENIED = "PERMISSION_DENIED"
    const val NOT_FOUND = "NOT_FOUND"
    const val CONFLICT = "CONFLICT"
    const val FAILED_PRECONDITION = "FAILED_PRECONDITION"
    const val RATE_LIMITED = "RATE_LIMITED"
    const val INTERNAL = "INTERNAL"
    const val UNIMPLEMENTED = "UNIMPLEMENTED"
    const val UNAVAILABLE = "UNAVAILABLE"
    const val TIMEOUT = "TIMEOUT"
    const val UNKNOWN = "UNKNOWN"

    // Client errors: created by clients, never sent over the wire
    const val CANCELLED = "CANCELLED"
    const val CONNECTION_ERROR = "CONNECTION_ERROR"
    const val INVALID_RESPONSE = "INVALID_RESPONSE"
    const val STREAM_CLOSED = "STREAM_CLOSED"

    /** Codes of transient failures. Whether a call is safe to retry also depends on the procedure. */
    val RETRYABLE: Set<String> = setOf(UNAVAILABLE, TIMEOUT, RATE_LIMITED, CONNECTION_ERROR)
}

/**
 * Any error a call fails with: one the server sent, or one of the client error codes
 * (`CANCELLED`, `CONNECTION_ERROR`, `INVALID_RESPONSE`, `STREAM_CLOSED`).
 */
@OptIn(ExperimentalCoroutinesApi::class)
class ArriClientError(
    /** Usually one of [ErrorCode]. Servers may send codes this client doesn't know. */
    val code: String,
    message: String = code,
    /** Identifies the specific error, e.g. `USER_NOT_FOUND`. Defined by the application. */
    val type: String? = null,
    val data: JsonElement? = null,
    /** HTTP: the status of the response the error came from */
    val httpStatus: Int? = null,
    /** HTTP: the raw body of a response that wasn't an Arri error body */
    val responseBody: String? = null,
    /** The underlying error, e.g. from the HTTP client */
    cause: Throwable? = null,
) : Exception(message, cause), CopyableThrowable<ArriClientError> {
    /** Never copied by coroutine stack trace recovery, so a call's error is always the same object */
    override fun createCopy(): ArriClientError? = null

    override fun toString(): String = "ArriClientError($code): $message"
}

/** Reads an Arri error body. Returns null if [body] isn't one. */
fun errorFromBody(body: String?, httpStatus: Int? = null): ArriClientError? {
    if (body.isNullOrEmpty()) return null
    val parsed = try {
        Json.parseToJsonElement(body)
    } catch (e: Exception) {
        return null
    }
    if (parsed !is JsonObject) return null
    val code = (parsed["code"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return null
    fun string(key: String) = (parsed[key] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
    return ArriClientError(
        code = code,
        message = string("message") ?: code,
        type = string("type"),
        data = parsed["data"],
        httpStatus = httpStatus,
    )
}

/** Reads an Arri error body. Returns null if [body] isn't one. */
fun errorFromBody(body: ByteArray?, httpStatus: Int? = null): ArriClientError? =
    errorFromBody(body?.decodeToString(), httpStatus)

/**
 * See "HTTP Status Codes to Error Codes" in the HTTP binding spec. For error responses that didn't
 * come from an Arri server, e.g. a proxy's 502 page.
 */
fun errorCodeFromHttpStatus(status: Int): String = when (status) {
    400 -> ErrorCode.BAD_REQUEST
    401 -> ErrorCode.UNAUTHENTICATED
    403 -> ErrorCode.PERMISSION_DENIED
    404 -> ErrorCode.NOT_FOUND
    406 -> ErrorCode.NOT_ACCEPTABLE
    408 -> ErrorCode.TIMEOUT
    409 -> ErrorCode.CONFLICT
    412 -> ErrorCode.FAILED_PRECONDITION
    413 -> ErrorCode.MESSAGE_TOO_LARGE
    415 -> ErrorCode.UNSUPPORTED_CONTENT_TYPE
    429 -> ErrorCode.RATE_LIMITED
    501 -> ErrorCode.UNIMPLEMENTED
    502, 503 -> ErrorCode.UNAVAILABLE
    504 -> ErrorCode.TIMEOUT
    else -> ErrorCode.UNKNOWN
}

/** [err] if it's an [ArriClientError], or else a `CONNECTION_ERROR` caused by it */
fun toClientError(err: Throwable): ArriClientError =
    err as? ArriClientError ?: ArriClientError(
        ErrorCode.CONNECTION_ERROR,
        message = err.message ?: err.toString(),
        cause = err,
    )

fun cancelledError(reason: String? = null) =
    ArriClientError(ErrorCode.CANCELLED, message = reason ?: "call was cancelled")

/** What sending fails with once the input is ended */
fun sendAfterEndError() =
    ArriClientError(ErrorCode.STREAM_CLOSED, message = "send() was called after end()")

/**
 * The `UNIMPLEMENTED` error for a call on a transport that doesn't carry its kind. See "Choosing a
 * Transport" in the Arri RPC spec.
 */
fun unsupportedKindError(
    rpcName: String,
    transport: String,
    kind: RpcKind,
    availableTransports: List<String>,
): ArriClientError {
    val quoted = availableTransports.map { "\"$it\"" }
    val alternatives = if (quoted.isEmpty()) {
        "None of the server's transports carry it."
    } else {
        "It's available over ${joinWithAnd(quoted)}."
    }
    return ArriClientError(
        ErrorCode.UNIMPLEMENTED,
        message = "\"$rpcName\" is ${kind.description}, which the server doesn't serve over \"$transport\". $alternatives",
        data = JsonObject(
            mapOf(
                "transport" to JsonPrimitive(transport),
                "kind" to JsonPrimitive(kind.value),
                "availableTransports" to kotlinx.serialization.json.JsonArray(availableTransports.map { JsonPrimitive(it) }),
            ),
        ),
    )
}

private fun joinWithAnd(items: List<String>): String =
    if (items.size <= 2) items.joinToString(" and ")
    else "${items.dropLast(1).joinToString(", ")} and ${items.last()}"
