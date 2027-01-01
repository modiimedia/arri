package com.arrirpc.client

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * Everything a dispatcher needs to start a call. Bodies are bytes: dispatchers never encode or
 * decode, so the same dispatcher serves generated clients and raw callers alike.
 */
class CallRequest(
    val rpcName: String,
    val kind: RpcKind,
    /**
     * HTTP: the procedure's path from the app definition, prefix included, relative to the base
     * URL. When null the HTTP dispatcher derives one from [rpcName].
     */
    val httpPath: String? = null,
    /**
     * The INVOCATION body: the encoded input of a unary or output stream call. Calls with a stream
     * input send their items with [DispatchedCall.send] instead.
     */
    val body: ByteArray? = null,
    /** The content type of [body], and of every input stream item. Null means `application/json`. */
    val contentType: String? = null,
    /** The content type to receive. Null means [contentType]. */
    val accept: String? = null,
    /** Custom headers. These are Arri headers, so they mean the same thing on every transport. */
    val headers: ArriHeaders = ArriHeaders(),
    val clientVersion: String? = null,
    /** The id of the last stream item received, to resume an output stream */
    val lastMsgId: String? = null,
)

/**
 * A call in progress
 */
interface DispatchedCall {
    /**
     * The messages the server sends for the call, in order (see [CallResponse]). The channel is
     * closed after `OK` or the server's `STREAM_END`. If the call fails (an `ERROR` from the
     * server, a lost connection, a cancel) it's closed with an [ArriClientError], which receiving
     * throws.
     *
     * Call [cancel] if you stop reading before the channel is closed.
     */
    val responses: ReceiveChannel<CallResponse>

    /**
     * Sends one input stream item (input and bidirectional streams). Returns once the transport has
     * accepted it. Items are delivered in the order `send` is called.
     *
     * Throws an [ArriClientError]: once the call is over, the error it failed with, or
     * `STREAM_CLOSED` if the server finished it. After [end], `STREAM_CLOSED`.
     */
    suspend fun send(body: ByteArray)

    /** Finishes the input stream. Does nothing if it was already ended. Throws like [send]. */
    suspend fun end()

    /** Abandons the call: [responses] fails with `CANCELLED`. Does nothing once the call is over. */
    fun cancel(reason: String? = null)
}

/**
 * The app definition's `transports`: the server's transports in its order of preference, each with
 * its entry (the settings its dispatcher reads, and `supportedKinds`). Generated clients include it.
 */
class TransportDefinitions(
    /** Keyed by transport name, in the server's order of preference */
    val entries: Map<String, JsonObject>,
) {
    val names: List<String> get() = entries.keys.toList()

    operator fun get(transport: String): JsonObject? = entries[transport]

    operator fun contains(transport: String): Boolean = entries.containsKey(transport)

    /**
     * The kinds the server serves over [transport]. An entry without `supportedKinds` isn't valid,
     * so it carries nothing.
     */
    fun supportedKinds(transport: String): Set<RpcKind> {
        val kinds = entries[transport]?.get("supportedKinds") as? JsonArray ?: return emptySet()
        return kinds.mapNotNull { (it as? JsonPrimitive)?.content?.let(RpcKind::fromValue) }.toSet()
    }

    override fun toString() = JsonObject(entries).toString()

    companion object {
        /** Reads the app definition's `transports` object */
        fun fromJson(json: String): TransportDefinitions =
            TransportDefinitions(Json.parseToJsonElement(json).jsonObject.mapValues { it.value.jsonObject })
    }
}

/**
 * What an [ArriClientContext] hands each of its dispatchers in [RpcDispatcher.setup]
 */
class DispatcherSetup(
    /**
     * This transport's entry in the app definition's `transports`, with the settings the server's
     * adapter published (e.g. the WebSocket path). Null when the definition doesn't list it.
     */
    val entry: JsonObject?,
    /** [ArriClientConfig.baseUrl]: where the server is */
    val baseUrl: String?,
    /**
     * [ArriClientConfig.idleTimeout], for dispatchers that keep connections open. Null keeps idle
     * connections open.
     */
    val idleTimeout: Duration?,
)

/**
 * Carries calls over one transport. The client side of a server's transport adapter.
 */
interface RpcDispatcher {
    /** Matches the server's transport adapter name (e.g. `http`, `ws`) */
    val transport: String

    /**
     * Called by each [ArriClientContext] the dispatcher is passed to, when the context is created
     * and before any call. Options passed to the dispatcher itself win over these.
     *
     * Throw if the dispatcher can't work with what it's given (e.g. no address), so the mistake
     * shows when the client is created rather than on the first call.
     */
    fun setup(setup: DispatcherSetup) {}

    fun dispatch(request: CallRequest): DispatchedCall

    /**
     * Cancels every call in progress and releases connections. The dispatcher can still be used
     * afterwards; it reconnects on the next call.
     */
    suspend fun close()
}

/** How long a connection with no calls in progress stays open unless told otherwise */
val DEFAULT_IDLE_TIMEOUT: Duration = 60.seconds

/** A connection that has been silent this many heartbeat intervals is treated as dead */
const val MISSED_HEARTBEATS_BEFORE_DEAD = 2

/**
 * The responses of one call. The producer pushes messages, then ends or fails it. Safe to use from
 * any thread.
 */
internal class ResponseQueue {
    private val channel = Channel<CallResponse>(Channel.UNLIMITED)
    private val lock = Any()

    @Volatile
    var failure: ArriClientError? = null
        private set

    val responses: ReceiveChannel<CallResponse> get() = channel

    val isOpen: Boolean get() = !channel.isClosedForSend

    fun push(msg: CallResponse) {
        channel.trySend(msg)
    }

    fun end() {
        synchronized(lock) { channel.close() }
    }

    /** Returns false if the queue was already over */
    fun fail(error: ArriClientError): Boolean = synchronized(lock) {
        if (channel.isClosedForSend) return false
        failure = error
        channel.close(error)
        true
    }

    /**
     * What sending fails with once the call is over: the error the call failed with, or
     * `STREAM_CLOSED` if the server finished it
     */
    fun callOverError(): ArriClientError =
        failure ?: ArriClientError(ErrorCode.STREAM_CLOSED, message = "the server already finished the call")
}

/**
 * Closes a connection once it has had no calls in progress for [timeout]. Start it when the last
 * call ends, and stop it when a call starts.
 */
internal class IdleTimer(
    private val scope: CoroutineScope,
    private val timeout: Duration?,
    private val onIdle: (idleFor: Duration) -> Unit,
) {
    private var job: Job? = null

    /** Does nothing if the timeout is null */
    @Synchronized
    fun start() {
        job?.cancel()
        val timeout = timeout ?: return
        job = scope.launch {
            delay(timeout)
            onIdle(timeout)
        }
    }

    @Synchronized
    fun stop() {
        job?.cancel()
        job = null
    }
}

internal fun trimTrailingSlashes(value: String) = value.trimEnd('/')

internal fun mediaType(contentType: String?) =
    (contentType ?: "").substringBefore(';').trim().lowercase()
