package com.arrirpc.client

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.FlowCollector
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.ConcurrentHashMap
import kotlin.random.Random
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds

/**
 * How a generated client is set up. Each call's options default to these.
 */
class ArriClientConfig(
    /**
     * The server's origin (e.g. `https://api.example.com`), plus any path a proxy in front of the
     * server adds. Paths from the app definition are relative to it.
     */
    val baseUrl: String? = null,
    /**
     * The transport every call uses unless it says otherwise: `http`, `ws`, or the name of one of
     * [dispatchers]. Calls fail rather than switch to another transport if this one can't carry
     * them.
     *
     * Null lets the app definition decide: each call uses the first of the server's transports, in
     * the order it lists them, that this client can use and that carries the call's kind.
     */
    val transport: String? = null,
    /**
     * Headers sent with every call, resolved again for each call (and each reconnect of an output
     * stream), e.g. to read a fresh access token. If it throws, the call fails: with that error if
     * it's an [ArriClientError], or else with `CONNECTION_ERROR` caused by it (so output streams
     * retry it).
     */
    val headers: (suspend () -> Map<String, String>)? = null,
    /**
     * Fail unary calls and input streams that haven't finished after this long with `TIMEOUT`. The
     * call is cancelled, so the server stops working on it. Output and bidirectional streams have no
     * timeout: heartbeats detect lost connections. Null means no timeout.
     */
    val timeout: Duration? = null,
    /**
     * How long the built-in transports keep a connection open with no calls in progress: the
     * WebSocket, and the HTTP logical connection that input and bidirectional streams use. The
     * next call opens a new one. Null keeps connections open until [ArriClientContext.close].
     * Dispatchers get it in [RpcDispatcher.setup].
     */
    val idleTimeout: Duration? = DEFAULT_IDLE_TIMEOUT,
    /**
     * Reconnect output streams that lose their connection (`CONNECTION_ERROR`) or that the server
     * can't continue for now (`UNAVAILABLE`). The stream is called again with the id of the last
     * item received, and [headers] are resolved again. Input and bidirectional streams never
     * reconnect, since the input already sent can't be replayed.
     */
    val autoReconnect: Boolean = true,
    /**
     * Dispatchers for transports other than the built-in ones, or built-in ones configured your way
     * (e.g. `WsDispatcher(url = ...)`). One with the same `transport` name as a built-in one replaces
     * it. The built-in `http` and `ws` dispatchers are otherwise created when first needed, if the
     * app definition lists them.
     */
    val dispatchers: List<RpcDispatcher> = emptyList(),
    /**
     * Called with every [ArriClientError] a call fails with, before the call throws it. Not called
     * for `CANCELLED`, which only comes from this client (the call was cancelled, or the client
     * closed), when the calling coroutine is cancelled, or for a lost connection an output stream
     * reconnects after.
     */
    val onError: ((ArriClientError) -> Unit)? = null,
)

/**
 * How a generated client encodes one procedure's input and decodes its output
 */
class ProcedureCodec<TIn, TOut>(
    val rpcName: String,
    /** HTTP: the procedure's path from the app definition */
    val httpPath: String?,
    /** Returns null for procedures without an input */
    val encodeInput: (TIn) -> ByteArray?,
    /** [body] is null for procedures without an output */
    val decodeOutput: (body: ByteArray?) -> TOut,
    /** Null means `application/json` */
    val contentType: String? = null,
)

/**
 * A stream of outputs. It's a cold [Flow]: each collection makes the call, and cancelling the
 * collection (e.g. with `take()`, `first()` or by cancelling its coroutine) cancels the call.
 * A call that fails throws its [ArriClientError] from `collect`.
 */
interface OutputStream<T> : Flow<T> {
    /** The id of the last item received. Pass it as `lastMsgId` to resume. */
    val lastMsgId: String?
}

/**
 * Holds what a generated client and its services share: configuration and connections. Calls are
 * made through it.
 */
class ArriClientContext(
    val config: ArriClientConfig,
    /** Sent as `client-version` */
    val clientVersion: String?,
    /**
     * The app definition's `transports`. It decides which transport each call uses by default (see
     * [ArriClientConfig.transport]), and dispatchers read their entries in [RpcDispatcher.setup].
     * Only the built-in transports listed here are used. Dispatchers in
     * [ArriClientConfig.dispatchers] are always used.
     */
    val transports: TransportDefinitions,
) {
    private val dispatchers = ConcurrentHashMap<String, RpcDispatcher>()

    init {
        for (dispatcher in config.dispatchers) dispatchers[dispatcher.transport] = dispatcher
        for (dispatcher in dispatchers.values) dispatcher.setup(dispatcherSetup(dispatcher.transport))
        // Calls that don't name a transport need one. Without it no call could work, so fail here
        // rather than on every call
        val default = config.transport ?: transports.names.firstOrNull(::canUse)
        require(default != null) { noUsableTransport() }
        missingDispatcher(default)?.let { throw IllegalArgumentException(it) }
    }

    private fun dispatcherSetup(transport: String) =
        DispatcherSetup(transports[transport], config.baseUrl, config.idleTimeout)

    /**
     * The transport a call of [kind] uses: [requested] if it's not null, or else the first of the
     * server's transports that this client can use and that carries the kind. Throws
     * `UNIMPLEMENTED` if the transport can't carry it.
     */
    fun chooseTransport(kind: RpcKind, rpcName: String, requested: String?): String {
        if (requested != null) {
            if (!carries(requested, kind)) throw unsupportedKind(rpcName, requested, kind)
            return requested
        }
        val usable = transports.names.filter(::canUse)
        usable.firstOrNull { carries(it, kind) }?.let { return it }
        val first = usable.firstOrNull()
            ?: throw ArriClientError(ErrorCode.UNIMPLEMENTED, message = noUsableTransport())
        throw unsupportedKind(rpcName, first, kind)
    }

    /** The dispatcher for a transport, created when first needed */
    fun getDispatcher(transport: String): RpcDispatcher {
        dispatchers[transport]?.let { return it }
        missingDispatcher(transport)?.let { throw ArriClientError(ErrorCode.UNIMPLEMENTED, message = it) }
        return dispatchers.computeIfAbsent(transport) {
            val dispatcher = if (transport == "http") HttpDispatcher() else WsDispatcher()
            dispatcher.setup(dispatcherSetup(transport))
            dispatcher
        }
    }

    /** Why this client has no dispatcher for [transport] and can't create one, if it can't */
    private fun missingDispatcher(transport: String): String? {
        if (dispatchers.containsKey(transport)) return null
        if (transport != "http" && transport != "ws") {
            return "No dispatcher for transport \"$transport\". Pass one in the dispatchers option."
        }
        if (transport !in transports) {
            val offered = transports.names
            return "The server doesn't offer the \"$transport\" transport. Its app definition lists ${
                if (offered.isEmpty()) "none" else offered.joinToString(", ") { "\"$it\"" }
            }."
        }
        if (config.baseUrl == null) {
            return "The \"$transport\" transport needs a baseUrl. Set baseUrl, or pass a dispatcher for it in the dispatchers option."
        }
        return null
    }

    /**
     * Whether the server serves [kind] over [transport], as far as the definition says. Transports
     * it doesn't list aren't restricted here.
     */
    private fun carries(transport: String, kind: RpcKind): Boolean {
        if (transport !in transports) return true
        return kind in transports.supportedKinds(transport)
    }

    /** Whether this client has, or can create, a dispatcher for [transport] */
    private fun canUse(transport: String): Boolean {
        if (dispatchers.containsKey(transport)) return true
        if (transport == "http" || transport == "ws") return config.baseUrl != null
        return false
    }

    private fun unsupportedKind(rpcName: String, transport: String, kind: RpcKind) =
        unsupportedKindError(rpcName, transport, kind, transports.names.filter { carries(it, kind) })

    private fun noUsableTransport(): String {
        val offered = transports.names
        return if (offered.isEmpty()) "The server's app definition lists no transports"
        else "This client can't use any of the server's transports (${offered.joinToString(", ") { "\"$it\"" }}). Set baseUrl, or pass a dispatcher for one of them in the dispatchers option."
    }

    /** Cancels every call in progress and closes connections. The client can still be used afterwards. */
    suspend fun close() {
        for (dispatcher in dispatchers.values) dispatcher.close()
    }

    /**
     * Makes a unary call
     *
     * @param headers Merged over the client's headers
     * @param timeout Null means no timeout
     * @param transport Null lets the app definition decide
     */
    suspend fun <TIn, TOut> unary(
        codec: ProcedureCodec<TIn, TOut>,
        input: TIn,
        headers: Map<String, String>,
        timeout: Duration?,
        transport: String?,
    ): TOut = reportingErrors {
        val call = dispatch(RpcKind.Unary, codec, headers, transport, null, codec.encodeInput(input))
        decode(codec, withCallTimeout(call, timeout) { result(call) })
    }

    /**
     * An output stream. Nothing is sent until it's collected.
     *
     * @param lastMsgId Resume the stream after this item
     * @param autoReconnect See [ArriClientConfig.autoReconnect]
     * @param onOpen Called each time the server starts the stream, including after a reconnect
     */
    fun <TIn, TOut> outStream(
        codec: ProcedureCodec<TIn, TOut>,
        input: TIn,
        headers: Map<String, String>,
        transport: String?,
        lastMsgId: String?,
        autoReconnect: Boolean,
        onOpen: (() -> Unit)?,
    ): OutputStream<TOut> = OutStreamReader(lastMsgId) { reader, collector ->
        val body = codec.encodeInput(input)
        var failedAttempts = 0
        reportingErrors {
            while (true) {
                val error = try {
                    val call = dispatch(RpcKind.OutStream, codec, headers, transport, reader.lastMsgId, body)
                    readStream(call, codec, collector, onStart = {
                        failedAttempts = 0
                        onOpen?.invoke()
                    }, onItem = { msgId -> if (msgId != null) reader.lastMsgId = msgId })
                        ?: return@reportingErrors
                } catch (e: ArriClientError) {
                    // e.g. the headers function failed, which a reconnect may fix like a lost connection
                    e
                }
                if (!autoReconnect || error.code !in RECONNECT_ERROR_CODES) throw error
                failedAttempts++
                delay(reconnectDelay(failedAttempts))
            }
        }
    }

    /**
     * An input stream: sends every item of [input], then waits for the result. The server may
     * respond before [input] is done, which stops collecting it. If the call fails, collecting
     * [input] is cancelled and the call's error is thrown. If collecting [input] throws, the call is
     * cancelled and that exception is thrown.
     *
     * @param timeout Runs until the result arrives. Null means no timeout.
     */
    suspend fun <TIn, TOut> inStream(
        codec: ProcedureCodec<TIn, TOut>,
        input: Flow<TIn>,
        headers: Map<String, String>,
        timeout: Duration?,
        transport: String?,
    ): TOut = reportingErrors {
        val call = dispatch(RpcKind.InStream, codec, headers, transport, null, null)
        coroutineScope {
            val sender = InputSender(call)
            val sending = launch { sender.sendAll(input, codec) }
            try {
                val body = try {
                    withCallTimeout(call, timeout) { result(call) }
                } catch (e: ArriClientError) {
                    throw sender.errorFor(e)
                }
                decode(codec, body)
            } finally {
                sending.cancel()
            }
        }
    }

    /**
     * A bidirectional stream. Nothing is sent until it's collected. Collecting it sends every item
     * of [input] while outputs arrive. The stream is over when the server ends it, which stops
     * collecting [input]. It never reconnects.
     */
    fun <TIn, TOut> duplexStream(
        codec: ProcedureCodec<TIn, TOut>,
        input: Flow<TIn>,
        headers: Map<String, String>,
        transport: String?,
        onOpen: (() -> Unit)?,
    ): OutputStream<TOut> = OutStreamReader(null) { reader, collector ->
        reportingErrors {
            val call = dispatch(RpcKind.DuplexStream, codec, headers, transport, null, null)
            coroutineScope {
                val sender = InputSender(call)
                val sending = launch { sender.sendAll(input, codec) }
                try {
                    val error = readStream(call, codec, collector, onStart = { onOpen?.invoke() }, onItem = { msgId ->
                        if (msgId != null) reader.lastMsgId = msgId
                    })
                    if (error != null) throw sender.errorFor(error)
                } finally {
                    sending.cancel()
                }
            }
        }
    }

    /**
     * Resolves the headers, then dispatches the call. If the headers function throws something
     * other than an [ArriClientError], the call fails with `CONNECTION_ERROR`, caused by it.
     */
    private suspend fun dispatch(
        kind: RpcKind,
        codec: ProcedureCodec<*, *>,
        headers: Map<String, String>,
        transport: String?,
        lastMsgId: String?,
        body: ByteArray?,
    ): DispatchedCall {
        val dispatcher = getDispatcher(chooseTransport(kind, codec.rpcName, transport))
        val merged = ArriHeaders()
        val clientHeaders = try {
            config.headers?.invoke()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw toClientError(e)
        }
        clientHeaders?.forEach { (key, value) -> merged[key] = value }
        for ((key, value) in headers) merged[key] = value
        return dispatcher.dispatch(
            CallRequest(
                rpcName = codec.rpcName,
                kind = kind,
                httpPath = codec.httpPath,
                body = body,
                contentType = codec.contentType,
                headers = merged,
                clientVersion = clientVersion?.ifEmpty { null },
                lastMsgId = lastMsgId,
            ),
        )
    }

    /** Calls [ArriClientConfig.onError] with any [ArriClientError] [block] throws, except `CANCELLED` */
    private suspend inline fun <T> reportingErrors(block: () -> T): T {
        try {
            return block()
        } catch (e: ArriClientError) {
            if (e.code != ErrorCode.CANCELLED) config.onError?.invoke(e)
            throw e
        }
    }
}

/** Errors an output stream reconnects after */
private val RECONNECT_ERROR_CODES = setOf(ErrorCode.CONNECTION_ERROR, ErrorCode.UNAVAILABLE)
private const val RECONNECT_INITIAL_DELAY_MS = 100.0
private const val RECONNECT_MAX_DELAY_MS = 5_000.0

/**
 * How long to wait before reconnect attempt [attempt] (1 for the first). Doubles each time, with
 * jitter so clients that lost the same server don't all come back at once.
 */
private fun reconnectDelay(attempt: Int): Duration {
    val delay = minOf(RECONNECT_INITIAL_DELAY_MS * Math.pow(2.0, (attempt - 1).toDouble()), RECONNECT_MAX_DELAY_MS)
    return (delay / 2 + Random.nextDouble() * delay / 2).milliseconds
}

private class OutStreamReader<T>(
    initialLastMsgId: String?,
    private val read: suspend (reader: OutStreamReader<T>, collector: FlowCollector<T>) -> Unit,
) : OutputStream<T> {
    @Volatile
    override var lastMsgId: String? = initialLastMsgId

    override suspend fun collect(collector: FlowCollector<T>) = read(this, collector)
}

/**
 * Reads a stream's outputs into [collector] until the server ends it (returns null) or it fails
 * (returns the error). Cancels the call if reading stops early, e.g. because the collector threw.
 */
private suspend fun <TOut> readStream(
    call: DispatchedCall,
    codec: ProcedureCodec<*, TOut>,
    collector: FlowCollector<TOut>,
    onStart: () -> Unit,
    onItem: (msgId: String?) -> Unit,
): ArriClientError? {
    var isOver = false
    try {
        while (true) {
            val result = call.responses.receiveCatching()
            if (result.isClosed) {
                isOver = true
                return result.exceptionOrNull()?.let(::toClientError)
            }
            when (val msg = result.getOrThrow()) {
                is StreamStartMessage -> onStart()
                is StreamDataMessage -> {
                    onItem(msg.msgId)
                    val item = try {
                        decode(codec, msg.body)
                    } catch (e: ArriClientError) {
                        call.cancel(e.message)
                        isOver = true
                        throw e
                    }
                    collector.emit(item)
                }

                is OkMessage -> {}
            }
        }
    } finally {
        if (!isOver) call.cancel("stopped reading the stream")
    }
}

/** Sends an input stream's items, and remembers a failure to send one */
private class InputSender(private val call: DispatchedCall) {
    @Volatile
    var error: ArriClientError? = null
        private set

    /**
     * The error to fail the call with, given the one it ended with: if the call was cancelled
     * because sending failed, why sending failed
     */
    fun errorFor(callError: ArriClientError): ArriClientError =
        if (callError.code == ErrorCode.CANCELLED) error ?: callError else callError

    suspend fun <TIn> sendAll(input: Flow<TIn>, codec: ProcedureCodec<TIn, *>) {
        try {
            input.collect { item -> call.send(codec.encodeInput(item) ?: ByteArray(0)) }
            call.end()
        } catch (e: ArriClientError) {
            // If the call is over, this is the error it failed with, or STREAM_CLOSED because the
            // server already finished it, and the result says which. Otherwise sending failed, and
            // the call can't go on without its input.
            error = e
            call.cancel(e.message)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            // the input itself failed: the call can't go on, and the exception is the caller's
            call.cancel("the input stream failed")
            throw e
        }
    }
}

/** The body of the call's `OK` */
private suspend fun result(call: DispatchedCall): ByteArray? {
    for (msg in call.responses) {
        if (msg is OkMessage) return msg.body
    }
    throw ArriClientError(ErrorCode.INVALID_RESPONSE, message = "the call ended without a result")
}

/**
 * Runs [block], which waits for [call]'s result. Cancels the call if the calling coroutine is
 * cancelled, or (failing with `TIMEOUT`) if [timeout] passes first.
 */
private suspend fun <T> withCallTimeout(call: DispatchedCall, timeout: Duration?, block: suspend () -> T): T {
    try {
        if (timeout == null) return block()
        // withTimeoutOrNull returns null only when its own timeout passes
        val finished = withTimeoutOrNull(timeout) { Finished(block()) }
        if (finished != null) return finished.value
    } catch (e: CancellationException) {
        call.cancel("the calling coroutine was cancelled")
        throw e
    }
    call.cancel("timed out after ${timeout.inWholeMilliseconds}ms")
    throw ArriClientError(
        ErrorCode.TIMEOUT,
        message = "the call did not finish within ${timeout.inWholeMilliseconds}ms",
    )
}

private class Finished<T>(val value: T)

private fun <TOut> decode(codec: ProcedureCodec<*, TOut>, body: ByteArray?): TOut {
    try {
        return codec.decodeOutput(body)
    } catch (e: Exception) {
        throw ArriClientError(
            ErrorCode.INVALID_RESPONSE,
            message = "could not decode the output of \"${codec.rpcName}\": ${e.message}",
            cause = e,
        )
    }
}
