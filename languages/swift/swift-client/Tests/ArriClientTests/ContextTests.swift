import XCTest
@testable import ArriClient

/// A dispatcher that answers each call with the next script in line
final class ScriptedDispatcher: ArriDispatcher, @unchecked Sendable {
    typealias Script = @Sendable (ArriCallRequest, ArriCallResponses) -> Void

    let transport: String
    private let scripts: Locked<[Script]>
    let requests = Locked<[ArriCallRequest]>([])
    let sent = Locked<[Data]>([])

    init(transport: String = "http", _ scripts: [Script]) {
        self.transport = transport
        self.scripts = Locked(scripts)
    }

    func setup(_ setup: ArriDispatcherSetup) throws {}

    func dispatch(_ request: ArriCallRequest) -> any ArriDispatchedCall {
        requests.withLock { $0.append(request) }
        let script = scripts.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        let call = ScriptedCall(dispatcher: self)
        if let script = script {
            script(request, call.responses)
        } else {
            call.responses.fail(ArriClientError(code: .internal, message: "no script left"))
        }
        return call
    }

    func close() async {}
}

final class ScriptedCall: ArriDispatchedCall, @unchecked Sendable {
    let responses = ArriCallResponses()
    let dispatcher: ScriptedDispatcher
    init(dispatcher: ScriptedDispatcher) { self.dispatcher = dispatcher }
    func nextResponse() async throws -> ArriCallResponse? { try await responses.next() }
    func send(_ body: Data) async throws { dispatcher.sent.withLock { $0.append(body) } }
    func end() async throws {}
    func cancel(reason: String?) {
        responses.fail(ArriClientError.cancelled(reason))
    }
}

/// Starts a stream, sends items with ids `ids`, then runs `ending`
func streamScript(_ ids: [String], then ending: @escaping @Sendable (ArriCallResponses) -> Void) -> ScriptedDispatcher.Script {
    return { request, responses in
        responses.push(.streamStart(ArriStreamStartMessage(reqId: "1")))
        for id in ids {
            responses.push(.streamData(ArriStreamDataMessage(reqId: "1", msgId: id, body: nil)))
        }
        ending(responses)
    }
}

let everyKindTransports = [
    ArriTransportDefinition(name: "http", json: #"{"prefix":"","supportedKinds":["unary","out_stream","in_stream","duplex_stream"]}"#),
    ArriTransportDefinition(name: "ws", json: #"{"path":"/ws","supportedKinds":["unary","out_stream","in_stream","duplex_stream"]}"#),
]

func makeContext(_ dispatcher: ScriptedDispatcher, transports: [ArriTransportDefinition] = everyKindTransports, headers: (@Sendable () async -> [String: String])? = nil) throws -> ArriClientContext {
    return try ArriClientContext(
        config: ArriClientConfig(headers: headers, dispatchers: [dispatcher]),
        clientVersion: "1",
        transports: transports
    )
}

let procedure = ArriProcedure(rpcName: "watch", httpPath: "/watch")

final class ContextTests: XCTestCase {
    func testOutputStreamsReconnectOnConnectionErrorsWithTheLastMsgIdAndFreshHeaders() async throws {
        let dispatcher = ScriptedDispatcher([
            streamScript(["1", "2"]) { $0.fail(ArriClientError(code: .connectionError, message: "dropped")) },
            streamScript(["3"]) { $0.fail(ArriClientError(code: .unavailable, message: "restarting")) },
            streamScript(["4"]) { $0.finish() },
        ])
        let headerCalls = Locked(0)
        let context = try makeContext(dispatcher, headers: {
            let n = headerCalls.withLock { n -> Int in n += 1; return n }
            return ["x-attempt": "\(n)"]
        })
        let opens = Locked(0)
        let stream: ArriOutputStream<EmptyArriModel> = context.outStream(procedure, input: EmptyArriModel(), options: ArriOutStreamOptions(onOpen: {
            opens.withLock { $0 += 1 }
        }))
        var count = 0
        for try await _ in stream { count += 1 }
        XCTAssertEqual(count, 4)
        XCTAssertEqual(opens.current, 3)
        XCTAssertEqual(stream.lastMsgId, "4")
        let requests = dispatcher.requests.current
        XCTAssertEqual(requests.map(\.lastMsgId), [nil, "2", "3"])
        XCTAssertEqual(requests.map { $0.headers.get("x-attempt") }, ["1", "2", "3"])
    }

    func testOutputStreamsDoNotReconnectOnOtherErrors() async throws {
        let dispatcher = ScriptedDispatcher([
            streamScript(["1"]) { $0.fail(ArriClientError(code: .permissionDenied, message: "no")) },
        ])
        let context = try makeContext(dispatcher)
        let stream: ArriOutputStream<EmptyArriModel> = context.outStream(procedure, input: EmptyArriModel(), options: ArriOutStreamOptions())
        var count = 0
        do {
            for try await _ in stream { count += 1 }
            XCTFail("expected an error")
        } catch let error as ArriClientError {
            XCTAssertEqual(error.code, .permissionDenied)
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(dispatcher.requests.current.count, 1)
    }

    func testDuplexStreamsNeverReconnect() async throws {
        let dispatcher = ScriptedDispatcher([
            streamScript(["1"]) { $0.fail(ArriClientError(code: .connectionError, message: "dropped")) },
        ])
        let context = try makeContext(dispatcher)
        let call: ArriDuplexStreamCall<EmptyArriModel, EmptyArriModel> = context.duplexStream(procedure, options: ArriDuplexStreamOptions())
        var count = 0
        do {
            for try await _ in call { count += 1 }
            XCTFail("expected an error")
        } catch let error as ArriClientError {
            XCTAssertEqual(error.code, .connectionError)
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(dispatcher.requests.current.count, 1)
    }

    func testInputStreamsNeverReconnect() async throws {
        let dispatcher = ScriptedDispatcher([
            { _, responses in
                responses.push(.streamStart(ArriStreamStartMessage(reqId: "1")))
                responses.fail(ArriClientError(code: .connectionError, message: "dropped"))
            },
        ])
        let context = try makeContext(dispatcher)
        let call: ArriInputStreamCall<EmptyArriModel, EmptyArriModel> = context.inStream(procedure, options: ArriCallOptions())
        do {
            _ = try await call.result
            XCTFail("expected an error")
        } catch let error as ArriClientError {
            XCTAssertEqual(error.code, .connectionError)
        }
        XCTAssertEqual(dispatcher.requests.current.count, 1)
    }

    func testTheFirstTransportCarryingTheKindIsTheDefault() throws {
        let transports = [
            ArriTransportDefinition(name: "http", json: #"{"supportedKinds":["unary","out_stream"]}"#),
            ArriTransportDefinition(name: "ws", json: #"{"supportedKinds":["unary","out_stream","in_stream","duplex_stream"]}"#),
        ]
        let context = try ArriClientContext(
            config: ArriClientConfig(dispatchers: [ScriptedDispatcher(transport: "http", []), ScriptedDispatcher(transport: "ws", [])]),
            clientVersion: nil,
            transports: transports
        )
        XCTAssertEqual(try context.chooseTransport(.unary, rpcName: "a"), "http")
        XCTAssertEqual(try context.chooseTransport(.duplexStream, rpcName: "a"), "ws")
        XCTAssertEqual(try context.chooseTransport(.unary, rpcName: "a", requested: "ws"), "ws")
    }

    func testAnExplicitTransportThatCannotCarryTheKindIsUnimplemented() throws {
        let transports = [
            ArriTransportDefinition(name: "http", json: #"{"supportedKinds":["unary","out_stream"]}"#),
            ArriTransportDefinition(name: "ws", json: #"{"supportedKinds":["unary","out_stream","in_stream","duplex_stream"]}"#),
        ]
        let context = try ArriClientContext(
            config: ArriClientConfig(transport: "http", dispatchers: [ScriptedDispatcher(transport: "http", []), ScriptedDispatcher(transport: "ws", [])]),
            clientVersion: nil,
            transports: transports
        )
        XCTAssertThrowsError(try context.chooseTransport(.duplexStream, rpcName: "chat")) { error in
            let error = error as! ArriClientError
            XCTAssertEqual(error.code, .unimplemented)
            XCTAssertEqual(error.message, "\"chat\" is a bidirectional stream, which the server doesn't serve over \"http\". It's available over \"ws\".")
            XCTAssertEqual(error.data, JSON(["transport": "http", "kind": "duplex_stream", "availableTransports": ["ws"]]))
        }
    }

    func testCallsTimeOut() async throws {
        let dispatcher = ScriptedDispatcher([{ _, _ in }])
        let context = try makeContext(dispatcher)
        do {
            let _: EmptyArriModel = try await context.unary(procedure, input: EmptyArriModel(), options: ArriCallOptions(timeout: .milliseconds(50)))
            XCTFail("expected an error")
        } catch let error as ArriClientError {
            XCTAssertEqual(error.code, .timeout)
        }
    }
}

final class TimerTests: XCTestCase {
    func testTheWatchdogFiresAfterTwoSilentIntervals() async throws {
        let firedAfter = Locked<UInt64?>(nil)
        let watchdog = HeartbeatWatchdog { ms in firedAfter.withLock { $0 = ms } }
        let start = Date()
        watchdog.start(intervalMs: 50)
        while firedAfter.current == nil && Date().timeIntervalSince(start) < 2 {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(firedAfter.current, 100)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.1)
    }

    func testTouchingTheWatchdogKeepsItQuiet() async throws {
        let fired = Locked(false)
        let watchdog = HeartbeatWatchdog { _ in fired.withLock { $0 = true } }
        // touched well within the 400ms it waits, so busy machines don't trip it
        watchdog.start(intervalMs: 200)
        for _ in 0..<10 {
            try await Task.sleep(nanoseconds: 50_000_000)
            watchdog.touch()
        }
        XCTAssertFalse(fired.current)
        watchdog.stop()
    }

    func testIdleTimeoutOptions() {
        XCTAssertEqual(IdleTimer.timeoutMs(nil), arriDefaultIdleTimeoutMs)
        XCTAssertNil(IdleTimer.timeoutMs(.disabled))
        XCTAssertEqual(IdleTimer.timeoutMs(.milliseconds(5)), 5)
    }
}
