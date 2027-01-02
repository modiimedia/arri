import XCTest
import ArriClient
@testable import TestClientSwift

// ARRI_TEST_PORT lets the tests run against a server on another port
let testPort = ProcessInfo.processInfo.environment["ARRI_TEST_PORT"] ?? "2020"
let baseURL = "http://127.0.0.1:\(testPort)"
let defaultHeaders = ["x-test-header": "test"]
let testDate = Date(timeIntervalSince1970: 500000)

/// A value shared with `@Sendable` callbacks
final class Shared<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    init(_ value: Value) { _value = value }
    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return _value
    }
    func update<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&_value)
    }
}

func sleep(ms: UInt64) async {
    try? await Task.sleep(nanoseconds: ms * 1_000_000)
}

/// Runs `body` and checks that it throws an ArriClientError with `code`
@discardableResult
func expectClientError<T>(
    _ code: ArriErrorCode,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: () async throws -> T
) async -> ArriClientError? {
    do {
        _ = try await body()
        XCTFail("expected a \(code) error", file: file, line: line)
        return nil
    } catch let error as ArriClientError {
        XCTAssertEqual(error.code, code, "\(error)", file: file, line: line)
        return error
    } catch {
        XCTFail("expected an ArriClientError but got \(error)", file: file, line: line)
        return nil
    }
}

func makeClient(
    transport: String?,
    headers: [String: String]? = defaultHeaders,
    timeout: ArriTimeout? = nil,
    dispatchers: [any ArriDispatcher] = [],
    onError: (@Sendable (ArriClientError) -> Void)? = nil
) throws -> TestClient {
    return try TestClient(ArriClientConfig(
        baseURL: baseURL,
        transport: transport,
        headers: headers.map { value in { @Sendable in value } },
        dispatchers: dispatchers,
        onError: onError,
        timeout: timeout
    ))
}

func chatMessage(_ text: String) -> ChatMessage {
    return .text(ChatMessageText(id: UUID().uuidString, channelId: "1", userId: UUID().uuidString, date: testDate, text: text))
}

func everyTypeInput(string: String = "hello world", int64: Int64 = 150000) -> ObjectWithEveryType {
    return ObjectWithEveryType(
        any: JSON(["blah": "blah", "blah2": "blah2", "blah3": true]),
        boolean: true,
        string: string,
        timestamp: testDate,
        float32: 1.5,
        float64: 2.5,
        int8: 10,
        uint8: 10,
        int16: 150,
        uint16: 150,
        int32: -1555,
        uint32: 1555,
        int64: int64,
        uint64: 1500000,
        enumerator: .b,
        array: [true, false, false],
        object: ObjectWithEveryTypeObject(string: "hello object", boolean: true, timestamp: testDate),
        record: ["A": 1, "B": 0, "\"C\"\t": 4],
        unionExternal: .array(["foo", "bar", "baz"]),
        unionInternal: .circle(ObjectWithEveryTypeUnionInternalCircle(radius: 15.5)),
        unionAdjacent: .boolean(true),
        nestedObject: ObjectWithEveryTypeNestedObject(
            id: "d1",
            timestamp: testDate,
            data: ObjectWithEveryTypeNestedObjectData(
                id: "d2",
                timestamp: testDate,
                data: ObjectWithEveryTypeNestedObjectDataData(id: "d3", timestamp: testDate)
            )
        ),
        nestedArray: [
            [ObjectWithEveryTypeNestedArrayElementElement(id: "b", timestamp: testDate)],
            [
                ObjectWithEveryTypeNestedArrayElementElement(id: "b", timestamp: testDate),
                ObjectWithEveryTypeNestedArrayElementElement(id: "c", timestamp: testDate),
            ],
        ]
    )
}

/// Tests that run once per transport. Subclasses pick the transport.
class TransportTestCase: XCTestCase {
    class var transportName: String? { nil }

    override class var defaultTestSuite: XCTestSuite {
        // the base class only holds the tests
        if transportName == nil { return XCTestSuite(name: "\(self)") }
        return super.defaultTestSuite
    }

    var transport: String { Self.transportName! }
    var isHttp: Bool { transport == "http" }

    private var _client: TestClient?
    var client: TestClient {
        if let client = _client { return client }
        let client = try! makeClient(transport: transport)
        _client = client
        return client
    }

    override func tearDown() async throws {
        await _client?.close()
        _client = nil
    }

    func tracked() -> (trackingId: String, headers: [String: String]) {
        let trackingId = UUID().uuidString
        return (trackingId, ["x-tracking-id": trackingId])
    }

    /// Polls the server until a tracked call's handler reaches `expected`
    func waitForCallStatus(_ trackingId: String, _ expected: GetCallStatusResponseStatus, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(2)
        var status = GetCallStatusResponseStatus.unknown
        while Date() < deadline {
            status = try await client.tests.getCallStatus(GetCallStatusParams(trackingId: trackingId)).status
            if status == expected { return }
            await sleep(ms: 20)
        }
        XCTAssertEqual(status, expected, file: file, line: line)
    }
}

final class HttpTransportTests: TransportTests {
    override class var transportName: String? { "http" }
}

final class WsTransportTests: TransportTests {
    override class var transportName: String? { "ws" }
}
