import XCTest
@testable import ArriClient

final class SseTests: XCTestCase {
    func parse(_ chunks: [String]) -> [ArriSseEvent] {
        var parser = ArriSseParser()
        return chunks.flatMap { parser.feed(Array($0.utf8)) }
    }

    func event(_ data: String, event: String? = nil, id: String? = nil) -> ArriSseEvent {
        return ArriSseEvent(event: event, id: id, data: Data(data.utf8))
    }

    func testParsesEvents() {
        let events = parse(["id: 1\ndata: hello world\n\nevent: STREAM_END\ndata: done\n\n"])
        XCTAssertEqual(events, [event("hello world", id: "1"), event("done", event: "STREAM_END", id: "1")])
    }

    func testEveryLineEnding() {
        XCTAssertEqual(parse(["data: a\r\n\r\ndata: b\r\rdata: c\n\n"]), [event("a"), event("b"), event("c")])
    }

    func testLineEndingsSplitAcrossChunks() {
        // "\r" at the end of one chunk and "\n" at the start of the next are one line ending
        XCTAssertEqual(parse(["data: a\r", "\n\r", "\n"]), [event("a")])
        XCTAssertEqual(parse(["da", "ta: hel", "lo\n", "\n"]), [event("hello")])
    }

    func testCommentsAndEventsWithoutData() {
        XCTAssertEqual(parse([":\n\nhello world\n\nid: 5\n\nevent: HEARTBEAT\ndata:\n\n"]), [event("", event: "HEARTBEAT", id: "5")])
    }

    func testMultipleDataLinesAreJoined() {
        XCTAssertEqual(parse(["data: a\ndata: b\ndata\n\n"]), [event("a\nb\n")])
    }

    func testOnlyOneLeadingSpaceIsRemoved() {
        XCTAssertEqual(parse(["data:  a \ndata:b\n\n"]), [event(" a \nb")])
    }

    func testUnfinishedEventsAreDropped() {
        XCTAssertEqual(parse(["data: a\n"]), [])
    }

    /// The parser only looks at each byte once, so a large event split into many small chunks is fast
    func testLargeEventsTakeLinearTime() {
        let payload = String(repeating: "x", count: 8 * 1024 * 1024)
        let stream = Array("data: \(payload)\n\n".utf8)
        var parser = ArriSseParser()
        var events: [ArriSseEvent] = []
        let start = Date()
        var offset = 0
        while offset < stream.count {
            let end = min(offset + 4096, stream.count)
            events += parser.feed(stream[offset..<end])
            offset = end
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.data.count, payload.utf8.count)
        // a quadratic parser takes minutes here
        XCTAssertLessThan(elapsed, 2, "parsing 8 MB in 4 KB chunks took \(elapsed)s")
    }
}
