package com.arrirpc.client

import java.io.ByteArrayOutputStream

/** One Server-Sent Event. [data] is the event's `data` lines joined with `\n`. */
class SseEvent(val event: String?, val id: String?, val data: ByteArray) {
    override fun toString() = "SseEvent(event=$event, id=$id, data=${data.decodeToString()})"
}

/**
 * Parses a Server-Sent Events stream fed to it in chunks of any size. Follows the WHATWG parsing
 * rules: `\n`, `\r\n` and `\r` all end a line, lines starting with `:` are comments, and an event
 * is only dispatched if it has a `data` line. Data is kept as bytes, so large items aren't decoded
 * twice.
 */
class SseParser {
    private val line = ByteArrayOutputStream()
    private var lastWasCr = false
    private var event: String? = null
    private var id: String? = null
    private val data = ByteArrayOutputStream()
    private var hasData = false

    /** Parses the next chunk, and returns the events it completed */
    fun feed(chunk: ByteArray, length: Int = chunk.size): List<SseEvent> {
        val events = mutableListOf<SseEvent>()
        var start = 0
        var i = 0
        while (i < length) {
            val b = chunk[i]
            if (lastWasCr) {
                lastWasCr = false
                if (b == LF) {
                    // the second half of a \r\n
                    i++
                    start = i
                    continue
                }
            }
            if (b == LF || b == CR) {
                line.write(chunk, start, i - start)
                processLine(line.toByteArray(), events)
                line.reset()
                lastWasCr = b == CR
                i++
                start = i
                continue
            }
            i++
        }
        line.write(chunk, start, length - start)
        return events
    }

    private fun processLine(bytes: ByteArray, events: MutableList<SseEvent>) {
        if (bytes.isEmpty()) {
            if (hasData) events.add(SseEvent(event, id, data.toByteArray()))
            event = null
            data.reset()
            hasData = false
            return
        }
        if (bytes[0] == COLON) return
        val colon = bytes.indexOf(COLON)
        val field = String(bytes, 0, if (colon == -1) bytes.size else colon, Charsets.UTF_8)
        var valueStart = if (colon == -1) bytes.size else colon + 1
        if (valueStart < bytes.size && bytes[valueStart] == SPACE) valueStart++
        when (field) {
            "event" -> event = String(bytes, valueStart, bytes.size - valueStart, Charsets.UTF_8)
            "data" -> {
                if (hasData) data.write(LF.toInt())
                data.write(bytes, valueStart, bytes.size - valueStart)
                hasData = true
            }

            "id" -> {
                val value = String(bytes, valueStart, bytes.size - valueStart, Charsets.UTF_8)
                if (!value.contains('\u0000')) id = value
            }
        }
    }

    private companion object {
        const val LF = '\n'.code.toByte()
        const val CR = '\r'.code.toByte()
        const val COLON = ':'.code.toByte()
        const val SPACE = ' '.code.toByte()
    }
}
