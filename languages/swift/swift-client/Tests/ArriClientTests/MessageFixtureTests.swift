import XCTest
@testable import ArriClient

/// Runs every fixture in tests/test-files/Messages.json
final class MessageFixtureTests: XCTestCase {
    static let testFilesDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("../../../../../tests/test-files")
        .standardizedFileURL

    struct Fixture {
        let name: String
        let file: String
        let canonical: Bool
        let message: JSON
        let reqId: String?
    }

    func manifest() throws -> (valid: [Fixture], invalid: [Fixture]) {
        let data = try Data(contentsOf: Self.testFilesDir.appendingPathComponent("Messages.json"))
        let json = try JSON(data: data)
        func fixtures(_ key: String) -> [Fixture] {
            return (json[key]?.array ?? []).map {
                Fixture(name: ($0["name"]?.string ?? ""), file: ($0["file"]?.string ?? ""), canonical: ($0["canonical"]?.bool ?? false), message: $0["message"] ?? .null, reqId: $0["reqId"]?.string)
            }
        }
        return (fixtures("valid"), fixtures("invalid"))
    }

    func read(_ file: String) throws -> Data {
        return try Data(contentsOf: Self.testFilesDir.appendingPathComponent(file))
    }

    /// The message a fixture's manifest entry describes
    func message(from json: JSON) throws -> ArriMessage {
        var headers = ArriHeaders()
        for pair in json["headers"]?.array ?? [] {
            try headers.append(pair[0]?.string ?? "", pair[1]?.string ?? "")
        }
        var body: Data?
        if let text = json["body"]?.string, !text.isEmpty { body = Data(text.utf8) }
        if let base64 = json["bodyBase64"]?.string { body = Data(base64Encoded: base64) }
        let interval = json["heartbeatInterval"]?.uint64
        let reqId = json["reqId"]?.string
        switch (json["type"]?.string ?? "") {
        case "INVOCATION":
            return .invocation(ArriInvocationMessage(rpcName: (json["rpcName"]?.string ?? ""), reqId: reqId ?? "", contentType: json["contentType"]?.string, accept: json["accept"]?.string, clientVersion: json["clientVersion"]?.string, lastMsgId: json["lastMsgId"]?.string, headers: headers, body: body))
        case "OK":
            return .ok(ArriOkMessage(reqId: reqId ?? "", contentType: json["contentType"]?.string, headers: headers, body: body))
        case "ERROR":
            return .error(ArriErrorMessage(reqId: reqId, contentType: json["contentType"]?.string, headers: headers, body: body))
        case "STREAM_START":
            return .streamStart(ArriStreamStartMessage(reqId: reqId ?? "", contentType: json["contentType"]?.string, headers: headers))
        case "STREAM_DATA":
            return .streamData(ArriStreamDataMessage(reqId: reqId ?? "", msgId: json["msgId"]?.string, body: body))
        case "STREAM_END":
            return .streamEnd(ArriStreamEndMessage(reqId: reqId ?? "", reason: json["reason"]?.string))
        case "CANCEL":
            return .cancel(ArriCancelMessage(reqId: reqId ?? "", reason: json["reason"]?.string))
        case "CONNECTION_START":
            return .connectionStart(heartbeatIntervalMs: interval)
        case "HEARTBEAT":
            return .heartbeat(heartbeatIntervalMs: interval)
        case "GOAWAY":
            return .goAway(reason: json["reason"]?.string)
        default:
            throw NSError(domain: "unknown message type \(json["type"] ?? .null)", code: 0)
        }
    }

    func testManifestListsEveryFixtureOnce() throws {
        let (valid, invalid) = try manifest()
        let listed = (valid + invalid).map(\.file).sorted()
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: Self.testFilesDir.appendingPathComponent("messages").path)
            .filter { $0.hasSuffix(".arrimsg") }
            .map { "messages/\($0)" }
            .sorted()
        XCTAssertEqual(listed, onDisk)
    }

    func testEveryMessageTypeHasACanonicalFixture() throws {
        let (valid, _) = try manifest()
        let covered = Set(valid.filter(\.canonical).map { ($0.message["type"]?.string ?? "") })
        for type in ArriMessageType.allCases {
            XCTAssert(covered.contains(type.rawValue), "no canonical fixture for \(type.rawValue)")
        }
    }

    func testValidFixtures() throws {
        let (valid, _) = try manifest()
        XCTAssertFalse(valid.isEmpty)
        for fixture in valid {
            let input = try read(fixture.file)
            let expected = try message(from: fixture.message)
            let parsed: ArriMessage
            switch ArriMessage.parse(input) {
            case .success(let value): parsed = value
            case .failure(let error):
                XCTFail("\(fixture.name): failed to parse: \(error.message)")
                continue
            }
            XCTAssertEqual(parsed, expected, fixture.name)
            let canonical = try expected.encode()
            if fixture.canonical {
                XCTAssertEqual(canonical, input, "\(fixture.name): encoding differs from the fixture")
            } else {
                XCTAssertNotEqual(canonical, input, "\(fixture.name): expected a non-canonical fixture to re-encode differently")
                guard case .success(let reparsed) = ArriMessage.parse(canonical) else {
                    XCTFail("\(fixture.name): canonical encoding failed to parse")
                    continue
                }
                XCTAssertEqual(reparsed, expected, fixture.name)
                XCTAssertEqual(try reparsed.encode(), canonical, "\(fixture.name): canonical encoding is not stable")
            }

            let isClient = ArriMessageType.clientTypes.contains(expected.type)
            switch ArriMessage.parseClientMessage(input) {
            case .success: XCTAssert(isClient, "\(fixture.name): parseClientMessage accepted a server message")
            case .failure(let error):
                XCTAssertFalse(isClient, "\(fixture.name): parseClientMessage rejected a client message")
                XCTAssertEqual(error.reqId, fixture.message["reqId"]?.string, fixture.name)
            }
            let isServer = ArriMessageType.serverTypes.contains(expected.type)
            switch ArriMessage.parseServerMessage(input) {
            case .success: XCTAssert(isServer, "\(fixture.name): parseServerMessage accepted a client message")
            case .failure(let error):
                XCTAssertFalse(isServer, "\(fixture.name): parseServerMessage rejected a server message")
                XCTAssertEqual(error.reqId, fixture.message["reqId"]?.string, fixture.name)
            }

            let bytes = [UInt8](input)
            var headEnd = 0
            while headEnd < bytes.count - 1 && !(bytes[headEnd] == 0x0a && bytes[headEnd + 1] == 0x0a) { headEnd += 1 }
            for length in 0...(headEnd + 1) {
                if case .success = ArriMessage.parse(Data(bytes[0..<length])) {
                    XCTFail("\(fixture.name): parsed when truncated to \(length) bytes")
                }
            }
        }
    }

    func testInvalidFixtures() throws {
        let (_, invalid) = try manifest()
        XCTAssertFalse(invalid.isEmpty)
        let parsers: [(String, (Data) -> Result<ArriMessage, ArriMessageParseError>)] = [
            ("parse", ArriMessage.parse),
            ("parseClientMessage", ArriMessage.parseClientMessage),
            ("parseServerMessage", ArriMessage.parseServerMessage),
        ]
        for fixture in invalid {
            let input = try read(fixture.file)
            for (name, parse) in parsers {
                switch parse(input) {
                case .success:
                    XCTFail("\(fixture.name): \(name) accepted an invalid message")
                case .failure(let error):
                    XCTAssertFalse(error.message.isEmpty, "\(fixture.name): \(name) returned an empty message")
                    XCTAssertEqual(error.reqId, fixture.reqId, "\(fixture.name): \(name) recovered the wrong req-id")
                }
            }
        }
    }

    func testEncodingRejectsInvalidValues() {
        XCTAssertThrowsError(try ArriMessage.invocation(ArriInvocationMessage(rpcName: "has space", reqId: "1")).encode())
        XCTAssertThrowsError(try ArriMessage.ok(ArriOkMessage(reqId: "")).encode())
        XCTAssertThrowsError(try ArriMessage.cancel(ArriCancelMessage(reqId: "a b")).encode())
        XCTAssertNoThrow(try ArriMessage.error(ArriErrorMessage()).encode())
    }
}

final class HeaderTests: XCTestCase {
    func testKeysAreLowercasedAndValuesTrimmed() throws {
        var headers = ArriHeaders()
        try headers.set("X-Foo", "  bar\t")
        XCTAssertEqual(headers.get("x-foo"), "bar")
        XCTAssertEqual(headers.get("X-FOO"), "bar")
        try headers.append("x-foo", "baz")
        XCTAssertEqual(headers.get("x-foo"), "bar, baz")
        try headers.set("x-foo", "qux")
        XCTAssertEqual(Array(headers.map(\.key)), ["x-foo"])
    }

    func testRejectsReservedBindingAndInvalidHeaders() {
        var headers = ArriHeaders()
        XCTAssertThrowsError(try headers.set("req-id", "1"))
        XCTAssertThrowsError(try headers.set("Content-Type", "text/plain"))
        XCTAssertThrowsError(try headers.set("arri-connection-id", "1"))
        XCTAssertThrowsError(try headers.set("x foo", "1"))
        XCTAssertThrowsError(try headers.set("x-foo", "caf\u{e9}"))
        XCTAssertTrue(headers.isEmpty)
    }
}

final class ErrorTests: XCTestCase {
    func testReadsErrorBodies() {
        let body = Data(#"{"code":"NOT_FOUND","message":"User not found","type":"USER_NOT_FOUND","data":{"userId":"1"}}"#.utf8)
        let error = ArriClientError.fromBody(body, httpStatus: 404)
        XCTAssertEqual(error?.code, .notFound)
        XCTAssertEqual(error?.message, "User not found")
        XCTAssertEqual(error?.type, "USER_NOT_FOUND")
        XCTAssertEqual(error?.data?["userId"]?.string, "1")
        XCTAssertEqual(error?.httpStatus, 404)
        XCTAssertNil(ArriClientError.fromBody(Data("<html>".utf8)))
        XCTAssertNil(ArriClientError.fromBody(Data(#"{"message":"no code"}"#.utf8)))
        // codes this client doesn't know are kept as they are
        XCTAssertEqual(ArriClientError.fromBody(Data(#"{"code":"SOMETHING_NEW","message":""}"#.utf8))?.code.rawValue, "SOMETHING_NEW")
    }

    func testMapsHttpStatuses() {
        XCTAssertEqual(ArriClientError.codeFromHttpStatus(401), .unauthenticated)
        XCTAssertEqual(ArriClientError.codeFromHttpStatus(502), .unavailable)
        XCTAssertEqual(ArriClientError.codeFromHttpStatus(503), .unavailable)
        XCTAssertEqual(ArriClientError.codeFromHttpStatus(504), .timeout)
        XCTAssertEqual(ArriClientError.codeFromHttpStatus(418), .unknown)
    }

    func testDefaultRpcPaths() {
        XCTAssertEqual(arriDefaultRpcPath("users.getUser"), "/users/get-user")
        XCTAssertEqual(arriDefaultRpcPath("tests.nested.emptyParamsRequest"), "/tests/nested/empty-params-request")
        XCTAssertEqual(arriDefaultRpcPath("sendObject"), "/send-object")
        XCTAssertEqual(arriDefaultRpcPath("a.HTTPServer"), "/a/http-server")
        XCTAssertEqual(arriDefaultRpcPath("a.snake_case"), "/a/snake-case")
    }
}
