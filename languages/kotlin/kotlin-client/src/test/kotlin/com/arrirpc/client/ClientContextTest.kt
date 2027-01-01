package com.arrirpc.client

import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertSame
import kotlin.test.assertTrue

private const val EVERY_KIND = """["unary","out_stream","in_stream","duplex_stream"]"""

/** Answers every call with [respond]: responses to push, or an error to fail with */
private class FakeDispatcher(
    override val transport: String = "fake",
    val respond: (CallRequest) -> Any,
) : RpcDispatcher {
    val requests = mutableListOf<CallRequest>()

    override fun dispatch(request: CallRequest): DispatchedCall {
        requests.add(request)
        val channel = Channel<CallResponse>(Channel.UNLIMITED)
        when (val response = respond(request)) {
            is ArriClientError -> channel.close(response)
            is List<*> -> {
                for (msg in response) channel.trySend(msg as CallResponse)
                channel.close()
            }
        }
        return object : DispatchedCall {
            override val responses: ReceiveChannel<CallResponse> = channel
            override suspend fun send(body: ByteArray) {}
            override suspend fun end() {}
            override fun cancel(reason: String?) {
                channel.close(cancelledError(reason))
            }
        }
    }

    override suspend fun close() {}
}

private val stringCodec = ProcedureCodec<String, String>(
    rpcName = "tests.echo",
    httpPath = "/tests/echo",
    encodeInput = { it.encodeToByteArray() },
    decodeOutput = { it?.decodeToString() ?: "" },
)

private fun transports(json: String) = TransportDefinitions.fromJson(json)

private fun context(
    dispatcher: FakeDispatcher,
    headers: (suspend () -> Map<String, String>)? = null,
    onError: ((ArriClientError) -> Unit)? = null,
) = ArriClientContext(
    ArriClientConfig(dispatchers = listOf(dispatcher), headers = headers, onError = onError),
    clientVersion = null,
    transports = transports("""{"fake":{"supportedKinds":$EVERY_KIND}}"""),
)

private suspend fun ArriClientContext.echo(transport: String? = null) =
    unary(stringCodec, "hi", headers = emptyMap(), timeout = null, transport = transport)

class ClientContextTest {
    private fun assertCreationFails(message: String, config: ArriClientConfig, definition: String) {
        val error = assertFailsWith<IllegalArgumentException> {
            ArriClientContext(config, clientVersion = null, transports = transports(definition))
        }
        assertEquals(message, error.message)
    }

    @Test
    fun `a client that can't use any transport fails when it's created`() {
        val http = """{"http":{"supportedKinds":$EVERY_KIND}}"""
        assertCreationFails(
            "This client can't use any of the server's transports (\"http\"). Set baseUrl, or pass a dispatcher for one of them in the dispatchers option.",
            ArriClientConfig(),
            http,
        )
        assertCreationFails(
            "The server's app definition lists no transports",
            ArriClientConfig(baseUrl = "http://localhost:1"),
            "{}",
        )
        assertCreationFails(
            "The \"http\" transport needs a baseUrl. Set baseUrl, or pass a dispatcher for it in the dispatchers option.",
            ArriClientConfig(transport = "http"),
            http,
        )
        assertCreationFails(
            "The server doesn't offer the \"ws\" transport. Its app definition lists \"http\".",
            ArriClientConfig(baseUrl = "http://localhost:1", transport = "ws"),
            http,
        )
        assertCreationFails(
            "No dispatcher for transport \"tcp\". Pass one in the dispatchers option.",
            ArriClientConfig(baseUrl = "http://localhost:1", transport = "tcp"),
            http,
        )
    }

    @Test
    fun `a call on a transport this client can't use fails with UNIMPLEMENTED`() = runBlocking {
        val ctx = context(FakeDispatcher { listOf(OkMessage("1")) })
        val error = assertFailsWith<ArriClientError> { ctx.echo(transport = "tcp") }
        assertEquals(ErrorCode.UNIMPLEMENTED, error.code)
        assertEquals("No dispatcher for transport \"tcp\". Pass one in the dispatchers option.", error.message)
    }

    @Test
    fun `CANCELLED never reaches onError`() = runBlocking {
        val errors = mutableListOf<String>()
        var code = ErrorCode.CANCELLED
        val ctx = context(FakeDispatcher { ArriClientError(code) }, onError = { errors.add(it.code) })
        assertEquals(ErrorCode.CANCELLED, assertFailsWith<ArriClientError> { ctx.echo() }.code)
        val stream = ctx.outStream(stringCodec, "hi", emptyMap(), null, null, autoReconnect = true, onOpen = null)
        assertEquals(ErrorCode.CANCELLED, assertFailsWith<ArriClientError> { stream.toList() }.code)
        assertEquals(emptyList(), errors)
        code = ErrorCode.NOT_FOUND
        assertFailsWith<ArriClientError> { ctx.echo() }
        assertEquals(listOf(ErrorCode.NOT_FOUND), errors)
    }

    @Test
    fun `a headers function that throws fails the call with CONNECTION_ERROR`() = runBlocking {
        val errors = mutableListOf<ArriClientError>()
        val cause = IllegalStateException("no token")
        val dispatcher = FakeDispatcher { listOf(OkMessage("1", body = "bye".encodeToByteArray())) }
        val ctx = context(dispatcher, headers = { throw cause }, onError = { errors.add(it) })
        val error = assertFailsWith<ArriClientError> { ctx.echo() }
        assertEquals(ErrorCode.CONNECTION_ERROR, error.code)
        assertEquals("no token", error.message)
        assertSame(cause, error.cause)
        assertEquals(listOf(error), errors)
        assertTrue(dispatcher.requests.isEmpty())
        // An ArriClientError picks its own code
        val unauthorized = context(dispatcher, headers = { throw ArriClientError(ErrorCode.UNAUTHENTICATED) })
        assertEquals(ErrorCode.UNAUTHENTICATED, assertFailsWith<ArriClientError> { unauthorized.echo() }.code)
    }

    @Test
    fun `an output stream reconnects after its headers function fails`() = runBlocking {
        var attempts = 0
        val dispatcher = FakeDispatcher {
            listOf(StreamStartMessage("1"), StreamDataMessage("1", body = "item".encodeToByteArray()))
        }
        val ctx = context(dispatcher, headers = {
            if (++attempts == 1) throw IllegalStateException("token refresh failed")
            mapOf("authorization" to "Bearer 2")
        })
        val items = ctx.outStream(stringCodec, "hi", emptyMap(), null, null, autoReconnect = true, onOpen = null).toList()
        assertEquals(listOf("item"), items)
        assertEquals(2, attempts)
        assertEquals("Bearer 2", dispatcher.requests.single().headers["authorization"])
    }
}
