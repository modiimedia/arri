import Foundation

public struct ArriSseEvent: Sendable, Equatable {
    public var event: String?
    public var id: String?
    public var data: Data

    public init(event: String? = nil, id: String? = nil, data: Data) {
        self.event = event
        self.id = id
        self.data = data
    }
}

/// An incremental Server-Sent Events parser. Follows the WHATWG parsing rules: `\n`, `\r\n` and `\r`
/// all end a line, lines starting with `:` are comments, and an event is only dispatched if it has a
/// `data` line.
///
/// Each byte is looked at once: feeding a chunk only scans that chunk, and only the unfinished last
/// line is kept between chunks, so large events cost time linear in their size.
public struct ArriSseParser {
    private var line: [UInt8] = []
    /// The last chunk ended with `\r`, so a `\n` at the start of the next one belongs to it
    private var skipLeadingLineFeed = false
    private var event: String?
    private var id: String?
    private var data: [UInt8] = []
    private var hasData = false

    public init() {}

    /// Parses the next chunk of the stream, returning the events it completed
    public mutating func feed<Bytes: Collection>(_ chunk: Bytes) -> [ArriSseEvent] where Bytes.Element == UInt8 {
        var events: [ArriSseEvent] = []
        let handled: Void? = chunk.withContiguousStorageIfAvailable { buffer in
            self.feedBuffer(buffer, into: &events)
        }
        if handled == nil {
            Array(chunk).withUnsafeBufferPointer { buffer in
                self.feedBuffer(buffer, into: &events)
            }
        }
        return events
    }


    private mutating func feedBuffer(_ buffer: UnsafeBufferPointer<UInt8>, into events: inout [ArriSseEvent]) {
        var start = 0
        let count = buffer.count
        if skipLeadingLineFeed {
            skipLeadingLineFeed = false
            if count > 0 && buffer[0] == 0x0a { start = 1 }
        }
        var i = start
        while i < count {
            let b = buffer[i]
            if b != 0x0a && b != 0x0d {
                i += 1
                continue
            }
            let segment = buffer[start..<i]
            if line.isEmpty {
                processLine(segment, into: &events)
            } else {
                line.append(contentsOf: segment)
                let complete = line
                line = []
                complete.withUnsafeBufferPointer { processLine($0[...], into: &events) }
            }
            i += 1
            if b == 0x0d {
                if i < count {
                    if buffer[i] == 0x0a { i += 1 }
                } else {
                    skipLeadingLineFeed = true
                }
            }
            start = i
        }
        if start < count {
            line.append(contentsOf: buffer[start..<count])
        }
    }

    private mutating func processLine(_ line: Slice<UnsafeBufferPointer<UInt8>>, into events: inout [ArriSseEvent]) {
        if line.isEmpty {
            if hasData {
                events.append(ArriSseEvent(event: event, id: id, data: Data(data)))
            }
            event = nil
            data = []
            hasData = false
            return
        }
        if line.first == 0x3a { return }
        let colon = line.firstIndex(of: 0x3a)
        let field = line[line.startIndex..<(colon ?? line.endIndex)]
        var valueStart = colon.map { line.index(after: $0) } ?? line.endIndex
        if valueStart < line.endIndex && line[valueStart] == 0x20 {
            valueStart = line.index(after: valueStart)
        }
        let value = line[valueStart..<line.endIndex]
        if field.elementsEqual("data".utf8) {
            if hasData { data.append(0x0a) }
            data.append(contentsOf: value)
            hasData = true
        } else if field.elementsEqual("event".utf8) {
            event = String(decoding: value, as: UTF8.self)
        } else if field.elementsEqual("id".utf8) {
            if !value.contains(0) { id = String(decoding: value, as: UTF8.self) }
        }
    }
}
