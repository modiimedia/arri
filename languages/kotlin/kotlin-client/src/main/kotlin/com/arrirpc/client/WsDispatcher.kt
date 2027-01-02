package com.arrirpc.client

import io.ktor.client.HttpClient
import io.ktor.client.plugins.websocket.DefaultClientWebSocketSession
import io.ktor.client.plugins.websocket.webSocketSession
import io.ktor.client.request.header
import io.ktor.http.HttpHeaders
import io.ktor.websocket.CloseReason
import io.ktor.websocket.Frame
import io.ktor.websocket.close
import io.ktor.websocket.readBytes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.time.Duration

/** The WebSocket subprotocol for this protocol version. See the WebSocket binding spec. */
const val WEBSOCKET_SUBPROTOCOL = "arrirpc.$PROTOCOL_VERSION"

/** Where servers accept WebSocket upgrades unless the app definition says otherwise */
const val DEFAULT_WEBSOCKET_PATH = "/arri/ws"

/**
 * Sends calls over WebSockets as described in the WebSocket binding spec. Every call shares one
 * socket, opened on the first call and closed once it has had no calls for the client's
 * `idleTimeout`. After a GOAWAY, new calls open a new socket while calls in progress finish on the
 * old one.
 *
 * Custom headers are sent with each call's INVOCATION, not on the handshake.
 *
 * @param url The full URL of the server's WebSocket endpoint, e.g. `wss://api.example.com/arri/ws`.
 *   Defaults to the client's `baseUrl` with a `ws://` or `wss://` scheme, plus the app definition's
 *   `transports.ws.path` (`/arri/ws` if it has none).
 * @param httpClient The Ktor client to open sockets with. Defaults to one on the engine found on
 *   the classpath. The WebSockets plugin is installed on it.
 * @param name The name of the transport, matching the server's WebSocket adapter
 */
class WsDispatcher(
    private val url: String? = null,
    httpClient: HttpClient? = null,
    name: String = "ws",
) : RpcDispatcher {
    override val transport: String = name
    private val httpClient = arriHttpClient(httpClient)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()

    @Volatile
    private var resolvedUrl: String? = url

    @Volatile
    private var idleTimeout: Duration? = DEFAULT_IDLE_TIMEOUT
    private var isSetUp = false
    private var current: Socket? = null
    private val sockets = ConcurrentHashMap.newKeySet<Socket>()

    override fun setup(setup: DispatcherSetup) {
        val entryPath = (setup.entry?.get("path") as? JsonPrimitive)?.takeIf { it.isString }?.content
        val newUrl = url ?: setup.baseUrl?.let {
            trimTrailingSlashes(it).replace(Regex("^http(s?)://", RegexOption.IGNORE_CASE), "ws$1://") +
                (entryPath ?: DEFAULT_WEBSOCKET_PATH)
        } ?: throw IllegalStateException("The $transport transport needs a url, or a baseUrl to derive it from")
        synchronized(lock) {
            if (isSetUp) {
                check(newUrl == resolvedUrl) {
                    "This $transport dispatcher is already set up for $resolvedUrl, so it can't also be used for $newUrl. Give each client its own dispatcher."
                }
                return
            }
            isSetUp = true
            resolvedUrl = newUrl
            idleTimeout = setup.idleTimeout
        }
    }

    override fun dispatch(request: CallRequest): DispatchedCall {
        val url = checkNotNull(resolvedUrl) {
            "The $transport transport needs a url. Pass one, or pass the dispatcher to a client that has a baseUrl."
        }
        val socket = socket(url)
        val reqId = socket.allocateReqId()
        val queue = ResponseQueue()
        val isEnded = AtomicBoolean(false)
        val cancel: (String?) -> Unit = { reason ->
            if (queue.fail(cancelledError(reason))) {
                socket.release(reqId)
                if (!socket.isClosed) socket.enqueue(CancelMessage(reqId, reason))
            }
        }
        socket.track(reqId, WsCall(queue, cancel))
        val contentType = request.contentType ?: DEFAULT_CONTENT_TYPE

        fun sendInBackground(msg: ClientMessage) {
            socket.enqueue(msg).invokeOnCompletion { error ->
                if (error != null) queue.fail(toClientError(error))
            }
        }
        sendInBackground(
            InvocationMessage(
                rpcName = request.rpcName,
                reqId = reqId,
                contentType = request.contentType,
                accept = request.accept,
                clientVersion = request.clientVersion?.ifEmpty { null },
                lastMsgId = request.lastMsgId,
                headers = request.headers,
                body = if (request.kind.isInputStream) null else request.body,
            ),
        )
        if (request.kind.isInputStream) sendInBackground(StreamStartMessage(reqId, contentType))

        suspend fun sendInput(msg: ClientMessage) {
            check(request.kind.isInputStream) { "\"${request.rpcName}\" does not take a stream of inputs" }
            if (!queue.isOpen) throw queue.callOverError()
            try {
                socket.enqueue(msg).await()
            } catch (e: ArriClientError) {
                queue.fail(e)
                throw e
            }
        }

        return object : DispatchedCall {
            override val responses: ReceiveChannel<CallResponse> get() = queue.responses

            override suspend fun send(body: ByteArray) {
                if (isEnded.get()) throw sendAfterEndError()
                sendInput(StreamDataMessage(reqId, body = body))
            }

            override suspend fun end() {
                if (!isEnded.compareAndSet(false, true)) return
                sendInput(StreamEndMessage(reqId))
            }

            override fun cancel(reason: String?) = cancel(reason)
        }
    }

    override suspend fun close() {
        for (socket in sockets.toTypedArray()) {
            for (call in socket.calls.values.toTypedArray()) call.cancel("dispatcher closed")
            socket.close()
        }
    }

    private fun socket(url: String): Socket = synchronized(lock) {
        current?.takeIf { it.isUsable }?.let { return it }
        val socket = Socket(url, idleTimeout)
        sockets.add(socket)
        current = socket
        socket.open()
        socket
    }

    private fun onSocketClosed(socket: Socket) = synchronized(lock) {
        sockets.remove(socket)
        if (current === socket) current = null
    }

    private class WsCall(val queue: ResponseQueue, val cancel: (String?) -> Unit)

    private class Outgoing(val bytes: ByteArray, val ack: CompletableDeferred<Unit>)

    /** One WebSocket and the calls on it */
    private inner class Socket(private val url: String, idleTimeout: Duration?) {
        val calls = ConcurrentHashMap<String, WsCall>()
        private val outgoing = Channel<Outgoing>(Channel.UNLIMITED)
        private val nextReqId = AtomicLong(1)
        private val socketLock = Any()

        @Volatile
        var isGoingAway = false

        @Volatile
        var isClosed = false

        @Volatile
        private var session: DefaultClientWebSocketSession? = null

        /**
         * A connection-level ERROR that was the last message received. If the socket closes right
         * after one, the server rejected the connection, and its calls fail with that error.
         */
        @Volatile
        private var rejection: ArriClientError? = null
        private val idleTimer = IdleTimer(scope, idleTimeout) { idleFor ->
            close(1000, "no calls for ${idleFor.inWholeMilliseconds}ms")
        }
        private val job = scope.launch(start = kotlinx.coroutines.CoroutineStart.LAZY) { run() }

        val isUsable: Boolean get() = !isClosed && !isGoingAway

        fun open() {
            job.start()
        }

        fun allocateReqId(): String = nextReqId.getAndIncrement().toString()

        /** A call has started on this socket */
        fun track(reqId: String, call: WsCall) {
            calls[reqId] = call
            idleTimer.stop()
        }

        /**
         * Sends once the socket is open, in the order this is called. The result completes once the
         * message is written, or fails with an [ArriClientError].
         */
        fun enqueue(msg: ClientMessage): Deferred<Unit> {
            val ack = CompletableDeferred<Unit>()
            if (isClosed || outgoing.trySend(Outgoing(encodeMessage(msg), ack)).isFailure) {
                ack.completeExceptionally(ArriClientError(ErrorCode.CONNECTION_ERROR, message = "WebSocket is closed"))
            }
            return ack
        }

        /**
         * The call is over. Closes the socket if it's draining after a GOAWAY, and otherwise starts
         * the idle timeout once no calls are left.
         */
        fun release(reqId: String) {
            if (calls.remove(reqId) == null || calls.isNotEmpty()) return
            if (isGoingAway) close() else idleTimer.start()
        }

        fun close(code: Short = 1000, reason: String = "client closed the connection") {
            if (isClosed) return
            handleClosed(ArriClientError(ErrorCode.CONNECTION_ERROR, message = reason))
            val openSession = session
            scope.launch {
                try {
                    openSession?.close(CloseReason(code, reason))
                } catch (e: Throwable) {
                    // already closed
                }
                job.cancel()
            }
        }

        private suspend fun run() {
            val openSession = try {
                httpClient.webSocketSession(url) {
                    header(HttpHeaders.SecWebSocketProtocol, WEBSOCKET_SUBPROTOCOL)
                }
            } catch (e: CancellationException) {
                handleClosed(ArriClientError(ErrorCode.CONNECTION_ERROR, message = "WebSocket closed before it opened"))
                throw e
            } catch (e: Throwable) {
                handleClosed(
                    ArriClientError(
                        ErrorCode.CONNECTION_ERROR,
                        message = "WebSocket closed before it opened: ${e.message}",
                        cause = e,
                    ),
                )
                return
            }
            session = openSession
            if (isClosed) {
                openSession.close()
                return
            }
            val writer = scope.launch {
                for (item in outgoing) {
                    try {
                        openSession.send(Frame.Binary(true, item.bytes))
                        item.ack.complete(Unit)
                    } catch (e: Throwable) {
                        item.ack.completeExceptionally(toClientError(e))
                        if (e is CancellationException) throw e
                    }
                }
            }
            var silentTimeoutMs: Long? = null
            try {
                while (true) {
                    val timeout = silentTimeoutMs
                    val result = if (timeout == null) {
                        openSession.incoming.receiveCatching()
                    } else {
                        withTimeoutOrNull(timeout) { openSession.incoming.receiveCatching() }
                    }
                    if (result == null) {
                        close(
                            1000,
                            "nothing received for ${timeout}ms, more than $MISSED_HEARTBEATS_BEFORE_DEAD heartbeat intervals",
                        )
                        return
                    }
                    val frame = result.getOrNull() ?: break
                    val bytes = when (frame) {
                        is Frame.Binary, is Frame.Text -> frame.readBytes()
                        else -> continue
                    }
                    handleMessage(bytes)?.let { silentTimeoutMs = it * MISSED_HEARTBEATS_BEFORE_DEAD }
                }
                val closeReason = withTimeoutOrNull(1000) { openSession.closeReason.await() }
                val code = closeReason?.code
                val reasonText = closeReason?.message?.takeIf { it.isNotEmpty() }
                handleClosed(
                    rejection ?: ArriClientError(
                        ErrorCode.CONNECTION_ERROR,
                        message = "WebSocket closed (code $code)${reasonText?.let { ": $it" } ?: ""}",
                        data = JsonObject(
                            mapOf(
                                "closeCode" to JsonPrimitive(code),
                                "closeReason" to JsonPrimitive(reasonText ?: ""),
                            ),
                        ),
                    ),
                )
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                handleClosed(toClientError(e))
            } finally {
                writer.cancel()
            }
        }

        private fun handleClosed(error: ArriClientError) {
            synchronized(socketLock) {
                if (isClosed) return
                isClosed = true
            }
            idleTimer.stop()
            for (call in calls.values) call.queue.fail(error)
            calls.clear()
            outgoing.close()
            while (true) {
                val item = outgoing.tryReceive().getOrNull() ?: break
                item.ack.completeExceptionally(error)
            }
            onSocketClosed(this)
        }

        /** Returns the heartbeat interval if the message announced one */
        private fun handleMessage(bytes: ByteArray): Long? {
            val msg = try {
                ArriMessage.parseServer(bytes)
            } catch (e: MessageParseException) {
                // The server sent something unreadable. Its call (if we can tell) can't continue.
                e.reqId?.let { finish(it, ArriClientError(ErrorCode.INVALID_RESPONSE, message = e.message ?: "")) }
                return null
            }
            rejection = if (msg is ErrorMessage && msg.reqId == null) {
                errorFromBody(msg.body) ?: invalidErrorMessage()
            } else {
                null
            }
            when (msg) {
                is GoAwayMessage -> {
                    isGoingAway = true
                    if (calls.isEmpty()) close()
                }

                is ConnectionStartMessage -> return msg.heartbeatIntervalMs?.takeIf { it > 0 }
                is HeartbeatMessage -> {}
                // Without a req-id it's about the connection. If the socket closes next, it's why.
                is ErrorMessage -> msg.reqId?.let { finish(it, errorFromBody(msg.body) ?: invalidErrorMessage()) }
                is OkMessage -> {
                    calls[msg.reqId]?.queue?.push(msg)
                    finish(msg.reqId)
                }

                is StreamStartMessage -> calls[msg.reqId]?.queue?.push(msg)
                is StreamDataMessage -> calls[msg.reqId]?.queue?.push(msg)
                is StreamEndMessage -> finish(msg.reqId)
            }
            return null
        }

        private fun finish(reqId: String, error: ArriClientError? = null) {
            val call = calls[reqId] ?: return
            if (error != null) call.queue.fail(error) else call.queue.end()
            release(reqId)
        }
    }
}

private fun invalidErrorMessage() =
    ArriClientError(ErrorCode.INVALID_RESPONSE, message = "received an invalid ERROR message")
