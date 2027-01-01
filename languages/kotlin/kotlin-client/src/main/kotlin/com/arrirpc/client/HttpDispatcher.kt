package com.arrirpc.client

import io.ktor.client.HttpClient
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.HttpTimeoutConfig
import io.ktor.client.plugins.websocket.WebSockets
import io.ktor.client.request.HttpRequestBuilder
import io.ktor.client.request.post
import io.ktor.client.request.preparePost
import io.ktor.client.request.setBody
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsBytes
import io.ktor.client.statement.bodyAsChannel
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.content.ByteArrayContent
import io.ktor.http.isSuccess
import io.ktor.utils.io.readAvailable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

private const val CONNECTION_ID_HEADER = "arri-connection-id"
private const val SEQUENCE_HEADER = "arri-seq"

/** Headers HTTP manages itself. Never copied from response headers into Arri headers. */
private val PROTECTED_HTTP_HEADERS = setOf(
    "connection", "content-encoding", "content-length", "content-type", "expect", "host", "keep-alive",
    "last-event-id", "proxy-authenticate", "proxy-authorization", "proxy-connection", "te", "trailer",
    "transfer-encoding", "upgrade", "cache-control", "x-accel-buffering", "date", "vary",
)

/**
 * The HTTP binding's default rpc path: `users.getUser` → `/users/get-user`
 */
fun defaultRpcPath(rpcName: String): String =
    "/" + rpcName.split('.').joinToString("/") { part -> kebabCase(part).replace(Regex("[^A-Za-z0-9\\-_~]"), "") }

private fun kebabCase(input: String): String =
    input.replace(Regex("([a-z0-9])([A-Z])"), "$1-$2")
        .replace(Regex("([A-Z]+)([A-Z][a-z])"), "$1-$2")
        .replace(Regex("[_\\s]+"), "-")
        .lowercase()

/**
 * The [HttpClient] the built-in dispatchers use: [base] (or a new client on the engine found on the
 * classpath), with the WebSockets plugin, and with Ktor's request and socket timeouts turned off.
 * Streams stay open for as long as the server keeps them open; call timeouts and heartbeats
 * decide when to give up instead.
 */
internal fun arriHttpClient(base: HttpClient?): HttpClient {
    val configure: io.ktor.client.HttpClientConfig<*>.() -> Unit = {
        install(HttpTimeout) {
            requestTimeoutMillis = HttpTimeoutConfig.INFINITE_TIMEOUT_MS
            socketTimeoutMillis = HttpTimeoutConfig.INFINITE_TIMEOUT_MS
        }
        install(WebSockets)
    }
    return base?.config(configure) ?: HttpClient(configure)
}

/**
 * Sends calls over HTTP as described in the HTTP binding spec.
 *
 * - Unary calls and output streams are a single `POST`. Output streams arrive as Server-Sent
 *   Events.
 * - Input and bidirectional streams are split calls on a logical connection, which this dispatcher
 *   opens when it first needs one, closes once it has had no split calls for the client's
 *   `idleTimeout`, and reopens if it expires.
 *
 * @param baseUrl The server's origin, plus any path a proxy in front of it adds. Procedure paths
 *   from the app definition are relative to it. Defaults to the client's `baseUrl`.
 * @param prefix The server's HTTP adapter prefix. The binding's endpoints live under it. Defaults to
 *   the app definition's `transports.http.prefix`, or `""`.
 * @param httpClient The Ktor client to send requests with. Defaults to one on the engine found on
 *   the classpath. Its request and socket timeouts are turned off (see the call timeouts instead).
 * @param getRpcPath Maps an rpc name to its path, for calls without an `httpPath`. Must match the
 *   server's.
 * @param name The name of the transport, matching the server's HTTP adapter
 */
class HttpDispatcher(
    baseUrl: String? = null,
    private val prefix: String? = null,
    httpClient: HttpClient? = null,
    private val getRpcPath: (rpcName: String) -> String = ::defaultRpcPath,
    name: String = "http",
) : RpcDispatcher {
    override val transport: String = name
    private val explicitBaseUrl = baseUrl?.let(::trimTrailingSlashes)
    private val httpClient = arriHttpClient(httpClient)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()

    @Volatile
    private var baseUrl: String? = explicitBaseUrl

    @Volatile
    private var resolvedPrefix: String = trimTrailingSlashes(prefix ?: "")
    private var isSetUp = false
    private val activeCalls = ConcurrentHashMap.newKeySet<ActiveCall>()
    private var logicalConnection: Deferred<String>? = null

    /**
     * The custom headers of the request that opened [logicalConnection]. Sent again when
     * disconnecting, since servers may bind a logical connection to whoever opened it.
     */
    private var logicalConnectionHeaders: ArriHeaders = ArriHeaders()

    /** Never reused, as split calls require */
    private val nextReqId = AtomicLong(1)
    private val splitCallsInProgress = AtomicInteger(0)

    @Volatile
    private var idleTimer = IdleTimer(scope, DEFAULT_IDLE_TIMEOUT) { scope.launch { disconnect() } }

    private fun interface ActiveCall {
        fun cancel(reason: String?)
    }

    override fun setup(setup: DispatcherSetup) {
        val base = explicitBaseUrl ?: setup.baseUrl?.let(::trimTrailingSlashes)
            ?: throw IllegalStateException("The $transport transport needs a baseUrl")
        val entryPrefix = (setup.entry?.get("prefix") as? JsonPrimitive)?.takeIf { it.isString }?.content
        val newPrefix = trimTrailingSlashes(prefix ?: entryPrefix ?: "")
        synchronized(lock) {
            if (isSetUp) {
                check(base == baseUrl && newPrefix == resolvedPrefix) {
                    "This $transport dispatcher is already set up for $baseUrl$resolvedPrefix, so it can't also be used for $base$newPrefix. Give each client its own dispatcher."
                }
                return
            }
            isSetUp = true
            baseUrl = base
            resolvedPrefix = newPrefix
            idleTimer.stop()
            idleTimer = IdleTimer(scope, setup.idleTimeout) { scope.launch { disconnect() } }
        }
    }

    override fun dispatch(request: CallRequest): DispatchedCall {
        checkNotNull(baseUrl) {
            "The $transport transport needs a baseUrl. Pass one, or pass the dispatcher to a client that has one."
        }
        return if (request.kind.isInputStream) dispatchSplitCall(request) else dispatchSingleCall(request)
    }

    override suspend fun close() {
        for (call in activeCalls.toTypedArray()) call.cancel("dispatcher closed")
        idleTimer.stop()
        disconnect()
    }

    /** Ends the logical connection, if there is one. The next split call opens a new one. */
    private suspend fun disconnect() {
        val (connection, openedWith) = synchronized(lock) {
            val current = logicalConnection
            logicalConnection = null
            current to logicalConnectionHeaders
        }
        if (connection == null) return
        try {
            val connectionId = connection.await()
            httpClient.post(bindingUrl("/arri/disconnect")) {
                for ((key, value) in openedWith) headers.append(key, value)
                headers.append(CONNECTION_ID_HEADER, connectionId)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            // the server forgets idle connections anyway
        }
    }

    /** Unary calls and output streams: one request carries the call */
    private fun dispatchSingleCall(request: CallRequest): DispatchedCall {
        val queue = ResponseQueue()
        lateinit var job: Job
        val call = object : ActiveCall {
            override fun cancel(reason: String?) {
                if (!queue.fail(cancelledError(reason))) return
                job.cancel()
                activeCalls.remove(this)
            }
        }
        job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                httpClient.preparePost(rpcUrl(request)) {
                    applyCallHeaders(request)
                    val body = request.body
                    if (body != null && body.isNotEmpty()) {
                        setBody(ByteArrayContent(body, ContentType.parse(request.contentType ?: DEFAULT_CONTENT_TYPE)))
                    }
                }.execute { response -> readResponse(request, response, queue) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                queue.fail(toClientError(e))
            } finally {
                activeCalls.remove(call)
            }
        }
        activeCalls.add(call)
        job.start()
        return object : DispatchedCall {
            override val responses: ReceiveChannel<CallResponse> get() = queue.responses
            override suspend fun send(body: ByteArray) = throw notAnInputStream(request.rpcName)
            override suspend fun end() = throw notAnInputStream(request.rpcName)
            override fun cancel(reason: String?) = call.cancel(reason)
        }
    }

    /**
     * Input and bidirectional streams: the call is started by one request, which receives the
     * output, and its input is sent as separate requests on a logical connection.
     */
    private fun dispatchSplitCall(request: CallRequest): DispatchedCall {
        val queue = ResponseQueue()
        val reqId = nextReqId.getAndIncrement().toString()
        val contentType = request.contentType ?: DEFAULT_CONTENT_TYPE
        // STREAM_START is always 0
        val nextSeq = AtomicInteger(1)
        val isEnded = AtomicBoolean(false)
        val isDone = AtomicBoolean(false)

        val connectionId = AtomicReference<String?>(null)
        val attempt = AtomicReference<Job?>(null)

        suspend fun sendMessage(msg: ClientMessage, seq: Int?) {
            val response = httpClient.post(bindingUrl("/arri/messages")) {
                applyCallHeaders(request)
                headers.append(CONNECTION_ID_HEADER, connectionId.get()!!)
                if (seq != null) headers.append(SEQUENCE_HEADER, seq.toString())
                setBody(ByteArrayContent(encodeMessage(msg)))
            }
            if (response.status.value != 204) throw readError(response)
        }

        lateinit var call: ActiveCall

        /** The call is over, however it ended */
        fun done() {
            if (!isDone.compareAndSet(false, true)) return
            activeCalls.remove(call)
            if (splitCallsInProgress.decrementAndGet() == 0) idleTimer.start()
        }

        /**
         * Starts the call and sends STREAM_START. Returns once the server has accepted STREAM_START,
         * which also proves the logical connection is alive. If it expired, nothing has run yet, so
         * the call is started again on a new connection.
         */
        suspend fun start(isRetry: Boolean) {
            val connection = connect(request)
            val id = connection.await()
            connectionId.set(id)
            // the output request is read only once STREAM_START is accepted (true), or abandoned (false)
            val gate = CompletableDeferred<Boolean>()
            val output = scope.launch {
                try {
                    httpClient.preparePost(rpcUrl(request)) {
                        applyCallHeaders(request)
                        headers.append(CONNECTION_ID_HEADER, id)
                        headers.append("req-id", reqId)
                    }.execute { response ->
                        if (gate.await()) readResponse(request, response, queue)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    if (gate.await()) queue.fail(toClientError(e))
                }
            }
            attempt.set(output)
            try {
                sendMessage(StreamStartMessage(reqId, contentType), 0)
            } catch (e: Throwable) {
                if (!isRetry && e is ArriClientError && e.type == "UNKNOWN_CONNECTION") {
                    gate.complete(false)
                    output.cancel()
                    synchronized(lock) { if (logicalConnection === connection) logicalConnection = null }
                    return start(true)
                }
                if (e is ArriClientError && e.code == ErrorCode.NOT_FOUND) {
                    // The call ended before it got its input, e.g. middleware rejected it. The output
                    // request has the reason, and it is already complete.
                    gate.complete(true)
                    output.join()
                } else {
                    gate.complete(false)
                }
                output.cancel()
                throw e
            }
            gate.complete(true)
            output.invokeOnCompletion { done() }
        }

        val started = scope.async(start = CoroutineStart.LAZY) {
            try {
                start(false)
            } catch (e: Throwable) {
                queue.fail(if (e is CancellationException) cancelledError() else toClientError(e))
                done()
                throw e
            }
        }
        call = ActiveCall { reason ->
            if (queue.fail(cancelledError(reason))) {
                started.cancel()
                attempt.get()?.cancel()
                done()
                if (connectionId.get() != null) {
                    scope.launch {
                        try {
                            sendMessage(CancelMessage(reqId, reason), null)
                        } catch (e: Throwable) {
                            // the call is over for this client either way
                        }
                    }
                }
            }
        }
        activeCalls.add(call)
        splitCallsInProgress.incrementAndGet()
        idleTimer.stop()
        started.start()

        // Sequence numbers are assigned in the order send() is called. The requests themselves go
        // out concurrently once the call has started, and the server puts them back in order.
        suspend fun enqueue(msg: ClientMessage) {
            val seq = nextSeq.getAndIncrement()
            try {
                started.await()
            } catch (e: Throwable) {
                currentCoroutineContext().ensureActive()
                // the call failed to start, so the queue has the reason
                throw queue.callOverError()
            }
            if (!queue.isOpen) throw queue.callOverError()
            try {
                sendMessage(msg, seq)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                throw toClientError(e)
            }
        }

        return object : DispatchedCall {
            override val responses: ReceiveChannel<CallResponse> get() = queue.responses
            override suspend fun send(body: ByteArray) {
                if (isEnded.get()) throw sendAfterEndError()
                enqueue(StreamDataMessage(reqId, body = body))
            }

            override suspend fun end() {
                if (!isEnded.compareAndSet(false, true)) return
                enqueue(StreamEndMessage(reqId))
            }

            override fun cancel(reason: String?) = call.cancel(reason)
        }
    }

    private fun connect(request: CallRequest): Deferred<String> = synchronized(lock) {
        logicalConnection?.let { return it }
        logicalConnectionHeaders = request.headers.copy()
        val connection = scope.async {
            val response = httpClient.post(bindingUrl("/arri/connect")) { applyCallHeaders(request) }
            if (!response.status.isSuccess()) throw readError(response)
            val body = try {
                Json.parseToJsonElement(response.bodyAsText()) as? JsonObject
            } catch (e: Exception) {
                null
            }
            (body?.get("connectionId") as? JsonPrimitive)?.takeIf { it.isString }?.content
                ?: throw ArriClientError(ErrorCode.INVALID_RESPONSE, message = "connect response has no connectionId")
        }
        logicalConnection = connection
        connection.invokeOnCompletion { error ->
            if (error != null) synchronized(lock) { if (logicalConnection === connection) logicalConnection = null }
        }
        connection
    }

    /** Turns the response that carries a call's output into messages */
    private suspend fun readResponse(request: CallRequest, response: HttpResponse, queue: ResponseQueue) {
        if (!response.status.isSuccess()) {
            queue.fail(readError(response))
            return
        }
        val contentType = response.headers["content-type"]
        val isEventStream = mediaType(contentType) == "text/event-stream"
        if (!request.kind.isOutputStream) {
            if (isEventStream) {
                queue.fail(
                    ArriClientError(
                        ErrorCode.INVALID_RESPONSE,
                        message = "expected a single response for \"${request.rpcName}\" but got an event stream",
                    ),
                )
                return
            }
            val body = response.bodyAsBytes()
            queue.push(OkMessage("", contentType?.ifEmpty { null }, toArriHeaders(response), body.takeIf { it.isNotEmpty() }))
            queue.end()
            return
        }
        if (!isEventStream) {
            queue.fail(
                ArriClientError(
                    ErrorCode.INVALID_RESPONSE,
                    message = "expected an event stream for \"${request.rpcName}\" but got \"${contentType ?: ""}\"",
                    httpStatus = response.status.value,
                ),
            )
            return
        }
        queue.push(StreamStartMessage("", headers = toArriHeaders(response)))
        val heartbeatInterval = response.headers["heartbeat-interval"]?.toLongOrNull()?.takeIf { it > 0 }
        readEvents(response, queue, heartbeatInterval?.let { it * MISSED_HEARTBEATS_BEFORE_DEAD })
    }

    private suspend fun readEvents(response: HttpResponse, queue: ResponseQueue, silentTimeoutMs: Long?) {
        val channel = response.bodyAsChannel()
        val parser = SseParser()
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val read = if (silentTimeoutMs == null) {
                channel.readAvailable(buffer, 0, buffer.size)
            } else {
                withTimeoutOrNull(silentTimeoutMs) { channel.readAvailable(buffer, 0, buffer.size) }
            }
            if (read == null) {
                queue.fail(
                    ArriClientError(
                        ErrorCode.CONNECTION_ERROR,
                        message = "nothing received for ${silentTimeoutMs}ms, more than $MISSED_HEARTBEATS_BEFORE_DEAD heartbeat intervals",
                    ),
                )
                return
            }
            if (read == -1) break
            for (event in parser.feed(buffer, read)) {
                if (!queue.isOpen) return
                when (event.event) {
                    null, "", "message" -> queue.push(StreamDataMessage("", event.id, event.data))
                    "STREAM_END" -> {
                        queue.end()
                        return
                    }

                    "ERROR" -> {
                        queue.fail(
                            errorFromBody(event.data) ?: ArriClientError(
                                ErrorCode.INVALID_RESPONSE,
                                message = "received an invalid ERROR event",
                                responseBody = event.data.decodeToString(),
                            ),
                        )
                        return
                    }

                    "HEARTBEAT" -> {}
                }
            }
        }
        queue.fail(ArriClientError(ErrorCode.CONNECTION_ERROR, message = "the stream ended before STREAM_END"))
    }

    private fun HttpRequestBuilder.applyCallHeaders(request: CallRequest) {
        for ((key, value) in request.headers) headers.append(key, value)
        request.clientVersion?.takeIf { it.isNotEmpty() }?.let { headers.append("client-version", it) }
        request.lastMsgId?.takeIf { it.isNotEmpty() }?.let { headers.append("last-event-id", it) }
        val accept = request.accept ?: request.contentType
        if (request.kind.isOutputStream) {
            headers.append("accept", if (accept != null) "text/event-stream, $accept" else "text/event-stream")
        } else if (accept != null) {
            headers.append("accept", accept)
        }
    }

    private fun rpcUrl(request: CallRequest) =
        "$baseUrl${request.httpPath ?: "$resolvedPrefix${getRpcPath(request.rpcName)}"}"

    /** One of the binding's own endpoints, e.g. `/arri/connect` */
    private fun bindingUrl(path: String) = "$baseUrl$resolvedPrefix$path"
}

private suspend fun readError(response: HttpResponse): ArriClientError {
    val text = try {
        response.bodyAsText()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Throwable) {
        ""
    }
    return errorFromBody(text, response.status.value) ?: ArriClientError(
        errorCodeFromHttpStatus(response.status.value),
        message = "${response.status.value} ${response.status.description}".trim(),
        httpStatus = response.status.value,
        responseBody = text,
    )
}

private fun toArriHeaders(response: HttpResponse): ArriHeaders {
    val result = ArriHeaders()
    for ((name, values) in response.headers.entries()) {
        val key = name.lowercase()
        if (key in PROTECTED_HTTP_HEADERS || isReservedHeader(key) || isBindingHeader(key)) continue
        try {
            result.append(key, values.joinToString(", "))
        } catch (e: InvalidHeaderException) {
            // not representable as an Arri header
        }
    }
    return result
}

private fun notAnInputStream(rpcName: String) = IllegalStateException("\"$rpcName\" does not take a stream of inputs")
