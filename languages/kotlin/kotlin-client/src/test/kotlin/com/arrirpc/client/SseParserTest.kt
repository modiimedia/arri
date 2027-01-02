package com.arrirpc.client

import kotlin.test.Test
import kotlin.test.assertEquals

class SseParserTest {
    private fun SseEvent.summary() = Triple(event, id, data.decodeToString())

    private fun parseInChunks(input: String, chunkSize: Int): List<Triple<String?, String?, String>> {
        val parser = SseParser()
        val bytes = input.encodeToByteArray()
        val events = mutableListOf<SseEvent>()
        var i = 0
        while (i < bytes.size) {
            val chunk = bytes.copyOfRange(i, minOf(i + chunkSize, bytes.size))
            events.addAll(parser.feed(chunk))
            i += chunkSize
        }
        return events.map { it.summary() }
    }

    private val stream = "id: 1\ndata: hello\n\n" +
        ": a comment\n\n" +
        "event: STREAM_END\r\ndata: bye\r\n\r\n" +
        "data: line 1\rdata: line 2\r\r" +
        "event: HEARTBEAT\n\n" +
        "data\n\n"

    private val expected = listOf(
        Triple(null, "1", "hello"),
        Triple("STREAM_END", "1", "bye"),
        Triple(null, "1", "line 1\nline 2"),
        Triple(null, "1", ""),
    )

    @Test
    fun parsesEveryLineEnding() {
        assertEquals(expected, parseInChunks(stream, stream.length))
    }

    @Test
    fun parsesEveryChunkSize() {
        // splitting in the middle of lines, fields and \r\n pairs must not change the result
        for (size in 1..16) assertEquals(expected, parseInChunks(stream, size), "chunk size $size")
    }

    @Test
    fun keepsMultiByteCharactersSplitAcrossChunks() {
        assertEquals(listOf(Triple(null, null, "héllo 👋")), parseInChunks("data: héllo 👋\n\n", 1))
    }

    @Test
    fun onlyStripsOneSpaceAfterTheColon() {
        assertEquals(listOf(Triple(null, null, " x")), parseInChunks("data:  x\n\n", 64))
    }
}
