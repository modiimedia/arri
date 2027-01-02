package com.arrirpc.client

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import java.io.File
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.test.fail

/**
 * Runs the shared message fixtures in /tests/test-files/messages. See the README there.
 */
class MessageFixturesTest {
    private val testFilesDir = File(System.getProperty("arri.testFilesDir") ?: "../../../tests/test-files")
    private val manifest = Json.parseToJsonElement(File(testFilesDir, "Messages.json").readText()).jsonObject
    private val valid = manifest["valid"]!!.jsonArray.map { it.jsonObject }
    private val invalid = manifest["invalid"]!!.jsonArray.map { it.jsonObject }

    private fun readFixture(fixture: JsonObject) = File(testFilesDir, fixture.string("file")!!).readBytes()

    private fun JsonObject.string(key: String) = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

    /** The message a fixture's manifest entry describes */
    private fun messageFromManifest(input: JsonObject): ArriMessage {
        val headers = ArriHeaders()
        for (pair in (input["headers"] as? JsonArray).orEmpty()) {
            headers.append(pair.jsonArray[0].jsonPrimitive.content, pair.jsonArray[1].jsonPrimitive.content)
        }
        val body = input.string("body")?.ifEmpty { null }?.encodeToByteArray()
            ?: input.string("bodyBase64")?.let { Base64.getDecoder().decode(it) }
        val interval = (input["heartbeatInterval"] as? JsonPrimitive)?.long
        val reqId = input.string("reqId")
        return when (val type = input.string("type")) {
            "INVOCATION" -> InvocationMessage(
                rpcName = input.string("rpcName")!!,
                reqId = reqId!!,
                contentType = input.string("contentType"),
                accept = input.string("accept"),
                clientVersion = input.string("clientVersion"),
                lastMsgId = input.string("lastMsgId"),
                headers = headers,
                body = body,
            )

            "OK" -> OkMessage(reqId!!, input.string("contentType"), headers, body)
            "ERROR" -> ErrorMessage(reqId, input.string("contentType"), headers, body)
            "STREAM_START" -> StreamStartMessage(reqId!!, input.string("contentType"), headers)
            "STREAM_DATA" -> StreamDataMessage(reqId!!, input.string("msgId"), body)
            "STREAM_END" -> StreamEndMessage(reqId!!, input.string("reason"))
            "CANCEL" -> CancelMessage(reqId!!, input.string("reason"))
            "CONNECTION_START" -> ConnectionStartMessage(interval)
            "HEARTBEAT" -> HeartbeatMessage(interval)
            "GOAWAY" -> GoAwayMessage(input.string("reason"))
            else -> fail("unknown message type $type")
        }
    }

    @Test
    fun `the manifest lists every fixture once`() {
        val listed = (valid + invalid).map { it.string("file")!! }.sorted()
        val onDisk = File(testFilesDir, "messages").list()!!.filter { it.endsWith(".arrimsg") }.map { "messages/$it" }.sorted()
        assertEquals(onDisk, listed)
    }

    @Test
    fun `every message type has a canonical fixture`() {
        val covered = valid.filter { (it["canonical"] as? JsonPrimitive)?.boolean == true }
            .map { it["message"]!!.jsonObject.string("type") }.toSet()
        val types = listOf(
            "INVOCATION", "OK", "ERROR", "STREAM_START", "STREAM_DATA", "STREAM_END", "CANCEL",
            "CONNECTION_START", "HEARTBEAT", "GOAWAY",
        )
        for (type in types) assertTrue(type in covered, "no canonical fixture for $type")
    }

    @Test
    fun `valid fixtures`() {
        assertTrue(valid.isNotEmpty())
        for (fixture in valid) {
            val name = fixture.string("name")
            val input = readFixture(fixture)
            val expected = messageFromManifest(fixture["message"]!!.jsonObject)
            val parsed = try {
                parseMessage(input)
            } catch (e: MessageParseException) {
                fail("$name failed to parse: ${e.message}")
            }
            assertEquals(expected, parsed, "$name parsed differently")
            if ((fixture["canonical"] as? JsonPrimitive)?.boolean == true) {
                assertContentEquals(input, expected.encode(), "$name encoded differently")
            } else {
                val canonical = parsed.encode()
                assertFalse(canonical.contentEquals(input), "$name should re-encode differently")
                val reparsed = parseMessage(canonical)
                assertEquals(expected, reparsed, "$name re-parsed differently")
                assertContentEquals(canonical, reparsed.encode(), "$name canonical encoding isn't stable")
            }
            val expectedReqId = fixture["message"]!!.jsonObject.string("reqId")
            val isClient = expected is ClientMessage
            val clientResult = runCatching { ArriMessage.parseClient(input) }
            assertEquals(isClient, clientResult.isSuccess, "$name parseClient")
            (clientResult.exceptionOrNull() as? MessageParseException)?.let { assertEquals(expectedReqId, it.reqId, "$name parseClient req-id") }
            val isServer = expected is ServerMessage
            val serverResult = runCatching { ArriMessage.parseServer(input) }
            assertEquals(isServer, serverResult.isSuccess, "$name parseServer")
            (serverResult.exceptionOrNull() as? MessageParseException)?.let { assertEquals(expectedReqId, it.reqId, "$name parseServer req-id") }

            val headEnd = input.indices.first { input[it] == '\n'.code.toByte() && input.getOrNull(it + 1) == '\n'.code.toByte() }
            for (i in 0..headEnd + 1) {
                assertFailsWith<MessageParseException>("$name parsed when truncated to $i bytes") {
                    parseMessage(input.copyOfRange(0, i))
                }
            }
        }
    }

    @Test
    fun `invalid fixtures`() {
        assertTrue(invalid.isNotEmpty())
        val parsers = mapOf<String, (ByteArray) -> Any>(
            "parseMessage" to ::parseMessage,
            "parseClient" to ArriMessage::parseClient,
            "parseServer" to ArriMessage::parseServer,
        )
        for (fixture in invalid) {
            val name = fixture.string("name")
            val input = readFixture(fixture)
            for ((parserName, parse) in parsers) {
                val error = assertFailsWith<MessageParseException>("$parserName accepted $name") { parse(input) }
                assertTrue(!error.message.isNullOrEmpty(), "$parserName returned an empty message for $name")
                assertEquals(fixture.string("reqId"), error.reqId, "$parserName recovered the wrong req-id for $name")
            }
        }
    }
}
