import XCTest
import ArriClient
@testable import TestClientSwift

/// Sends a raw HTTP request, for checks the generated client doesn't make
func rawRequest(
    _ path: String,
    method: String = "POST",
    headers: [String: String] = [:],
    body: String? = nil
) async throws -> (status: Int, headers: [String: String], body: Data) {
    var request = URLRequest(url: URL(string: "\(baseURL)\(path)")!)
    request.httpMethod = method
    for (key, value) in headers {
        request.setValue(value, forHTTPHeaderField: key)
    }
    request.httpBody = body?.data(using: .utf8)
    let (data, response) = try await URLSession.shared.data(for: request)
    let http = response as! HTTPURLResponse
    var responseHeaders: [String: String] = [:]
    for (key, value) in http.allHeaderFields {
        responseHeaders["\(key)".lowercased()] = "\(value)"
    }
    return (http.statusCode, responseHeaders, data)
}

final class ClientTests: XCTestCase {
    func testAnExpiredLogicalConnectionIsReplaced() async throws {
        let httpClient = try makeClient(transport: "http")
        func upload() async throws -> UInt32 {
            let call = httpClient.tests.uploadChatMessages()
            try await call.send(chatMessage("a"))
            return try await call.end().count
        }
        let first = try await upload()
        XCTAssertEqual(first, 1)
        // the test server closes idle logical connections after 1000ms
        await sleep(ms: 1500)
        let second = try await upload()
        XCTAssertEqual(second, 1)
        await httpClient.close()
    }

    func testALogicalConnectionCannotBeUsedBySomeoneElse() async throws {
        let connect = try await rawRequest("/rpcs/arri/connect", headers: defaultHeaders)
        XCTAssertEqual(connect.status, 200)
        let connectionId = try JSON(data: connect.body)["connectionId"]?.string ?? ""
        func call(_ testHeader: String) async throws -> (status: Int, headers: [String: String], body: Data) {
            return try await rawRequest("/rpcs/tests/send-object", headers: [
                "x-test-header": testHeader,
                "arri-connection-id": connectionId,
                "req-id": UUID().uuidString,
                "content-type": "application/json",
            ], body: "{}")
        }
        // the test server identifies requesters by x-test-header
        let res = try await call("someone-else")
        XCTAssertEqual(res.status, 404)
        let body = try JSON(data: res.body)
        XCTAssertEqual(body["code"]?.string, "NOT_FOUND")
        XCTAssertEqual(body["type"]?.string, "UNKNOWN_CONNECTION")
        // the opener can still use it. The body is invalid, so it fails after the identity check
        let opener = try await call(defaultHeaders["x-test-header"]!)
        XCTAssertEqual(opener.status, 400)
    }

    func testEnumTypesResolveProperly() {
        XCTAssertEqual(ObjectWithEveryTypeEnumerator(serialValue: "B"), .b)
        XCTAssertEqual(ObjectWithEveryTypeEnumerator.b.serialValue(), "B")
    }

    func testATransportCanBeChosenPerCall() async throws {
        let client = try makeClient(transport: nil)
        let input = everyTypeInput()
        async let overHttp = client.tests.sendObject(input)
        async let overWs = client.tests.sendObject(input, options: ArriCallOptions(transport: "ws"))
        let results = try await (overHttp, overWs)
        XCTAssertEqual(results.0, input)
        XCTAssertEqual(results.1, input)
        // the first transport in the app definition is the default
        let info = try await client.tests.callInfo()
        XCTAssertEqual(info.transport, "http")
        let wsInfo = try await client.tests.callInfo(options: ArriCallOptions(transport: "ws"))
        XCTAssertEqual(wsInfo.transport, "ws")
        await client.close()
    }

    func testATransportTheServerDoesNotServeIsUnimplemented() async throws {
        let client = try makeClient(transport: nil)
        let error = await expectClientError(.unimplemented) {
            try await client.tests.sendObject(everyTypeInput(), options: ArriCallOptions(transport: "tcp"))
        }
        XCTAssertEqual(error?.message, "No dispatcher for transport \"tcp\". Pass one in the dispatchers option.")
        await client.close()
    }

    func testSendingAnInvalidBodyReturnsInvalidInput() async throws {
        let res = try await rawRequest("/rpcs/tests/send-object", headers: defaultHeaders.merging(["content-type": "application/json"]) { $1 })
        XCTAssertEqual(res.status, 400)
        let body = try JSON(data: res.body)
        XCTAssertEqual(body["code"]?.string, "INVALID_INPUT")
        XCTAssertNotNil(body["message"]?.string)
    }

    func testArriDescribeReturnsTheAppDefinition() async throws {
        let res = try await rawRequest("/rpcs/arri/describe", headers: defaultHeaders)
        XCTAssertEqual(res.status, 200)
        let def = try JSON(data: res.body)
        XCTAssertEqual(def["schemaVersion"]?.string, "0.1.0")
        XCTAssertEqual(def["info"]?["version"]?.string, "10")
        let everyKind: JSON = ["unary", "out_stream", "in_stream", "duplex_stream"]
        XCTAssertEqual(def["transports"], JSON([
            "http": ["prefix": "/rpcs", "supportedKinds": everyKind],
            "ws": ["path": "/rpcs/arri/ws", "supportedKinds": everyKind],
        ]))
        XCTAssertEqual(def["procedures"]?["tests.sendObject"]?["httpPath"]?.string, "/rpcs/tests/send-object")
        // the generated client carries the same transports, in the same order
        XCTAssertEqual(TestClient.transports.map(\.name), ["http", "ws"])
        for transport in TestClient.transports {
            XCTAssertEqual(transport.entry, def["transports"]?[transport.name])
        }
    }
}

final class BrowserOriginTests: XCTestCase {
    // the only origin the test server allows
    let allowedOrigin = "https://allowed.arri.test"
    let otherOrigin = "https://other.arri.test"

    func preflight(_ origin: String) async throws -> (status: Int, headers: [String: String], body: Data) {
        return try await rawRequest("/rpcs/tests/send-object", method: "OPTIONS", headers: [
            "origin": origin,
            "access-control-request-method": "POST",
            "access-control-request-headers": "content-type, x-test-header",
        ])
    }

    func testPreflightRequestsFromAllowedOriginsAreAnswered() async throws {
        let res = try await preflight(allowedOrigin)
        XCTAssertEqual(res.status, 204)
        XCTAssertEqual(res.headers["access-control-allow-origin"], allowedOrigin)
        XCTAssertEqual(res.headers["access-control-allow-methods"], "POST")
        XCTAssertTrue(res.headers["access-control-allow-headers"]?.contains("x-test-header") == true)
    }

    func testCallsFromOtherOriginsAreRejected() async throws {
        let res = try await preflight(otherOrigin)
        XCTAssertNil(res.headers["access-control-allow-origin"])
        // text/plain, so a browser would send it without a preflight
        let call = try await rawRequest("/rpcs/tests/send-object", headers: defaultHeaders.merging([
            "origin": otherOrigin,
            "content-type": "text/plain",
        ]) { $1 }, body: "{}")
        XCTAssertEqual(call.status, 403)
        XCTAssertEqual(try JSON(data: call.body)["code"]?.string, "PERMISSION_DENIED")
        XCTAssertNil(call.headers["access-control-allow-origin"])
    }

    func testCallsFromTheServersOwnOriginAreAccepted() async throws {
        let res = try await rawRequest("/rpcs/tests/nested/empty-params-request", headers: defaultHeaders.merging(["origin": baseURL]) { $1 })
        XCTAssertEqual(res.status, 200)
    }

    func testResponsesToAllowedOriginsCarryCorsHeadersErrorsIncluded() async throws {
        // the content type fetch() gives a string body
        let res = try await rawRequest("/rpcs/tests/send-object", headers: [
            "origin": allowedOrigin,
            "content-type": "text/plain;charset=UTF-8",
        ], body: "{}")
        // no x-test-header, so the middleware rejects it
        XCTAssertEqual(res.status, 401)
        XCTAssertEqual(res.headers["access-control-allow-origin"], allowedOrigin)
        XCTAssertTrue(res.headers["access-control-expose-headers"]?.contains("heartbeat-interval") == true)
        XCTAssertTrue(res.headers["access-control-expose-headers"]?.contains("x-request-id") == true)
    }

    /// Opens a socket and reports 101 when the upgrade is accepted, or the status it was rejected with
    func upgradeStatus(_ origin: String?) async -> Int {
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(testPort)/rpcs/arri/ws")!)
        request.setValue("test", forHTTPHeaderField: "x-test-header")
        if let origin = origin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
        }
        let task = URLSession.shared.webSocketTask(with: request)
        task.resume()
        // the server opens every socket with CONNECTION_START
        _ = try? await task.receive()
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        task.cancel(with: .normalClosure, reason: nil)
        return status
    }

    func testOnlyAllowedOriginsCanOpenASocket() async throws {
        let allowed = await upgradeStatus(allowedOrigin)
        XCTAssertEqual(allowed, 101)
        let other = await upgradeStatus(otherOrigin)
        XCTAssertEqual(other, 403)
        // the server's own origin
        let own = await upgradeStatus(baseURL)
        XCTAssertEqual(own, 101)
        // requests without an Origin don't come from browsers
        let none = await upgradeStatus(nil)
        XCTAssertEqual(none, 101)
    }
}

final class RejectedWebSocketTests: XCTestCase {
    func rejectedClient(_ code: String) throws -> TestClient {
        return try makeClient(transport: "ws", dispatchers: [
            WsDispatcher(url: "ws://127.0.0.1:\(testPort)/rpcs/arri/ws?reject-connection=\(code)"),
        ])
    }

    func testCallsFailWithTheServersError() async throws {
        for code in ["UNAUTHENTICATED", "PERMISSION_DENIED"] {
            let rejected = try rejectedClient(code)
            let error = await expectClientError(ArriErrorCode(rawValue: code)) {
                try await rejected.tests.nested.emptyParamsRequest()
            }
            XCTAssertEqual(error?.message, "connection rejected with \(code)")
            await rejected.close()
        }
    }

    func testOutputStreamsDoNotReconnectAfterARejection() async throws {
        let rejected = try rejectedClient("UNAUTHENTICATED")
        let opens = Shared(0)
        let stream = rejected.tests.streamMessages(ChatMessageParams(channelId: "1"), options: ArriOutStreamOptions(onOpen: {
            opens.update { $0 += 1 }
        }))
        await expectClientError(.unauthenticated) {
            for try await _ in stream {
                // nothing arrives
            }
        }
        XCTAssertEqual(opens.value, 0)
        await rejected.close()
    }
}

/// A dispatcher of your own can stand in for a first-party one
final class CustomDispatcherTests: XCTestCase {
    /// Counts the calls it forwards to the first-party HTTP dispatcher
    final class CountingDispatcher: ArriDispatcher, @unchecked Sendable {
        let inner = HttpDispatcher()
        let count = Shared(0)
        var transport: String { inner.transport }
        func setup(_ setup: ArriDispatcherSetup) throws { try inner.setup(setup) }
        func dispatch(_ request: ArriCallRequest) -> any ArriDispatchedCall {
            count.update { $0 += 1 }
            return inner.dispatch(request)
        }
        func close() async { await inner.close() }
    }

    func testCustomDispatchersReplaceTheFirstPartyOneForTheirTransport() async throws {
        let dispatcher = CountingDispatcher()
        let client = try makeClient(transport: "http", dispatchers: [dispatcher])
        let result = try await client.tests.nested.emptyParamsRequest()
        XCTAssertEqual(result.message, "ok")
        var items = 0
        for try await _ in client.tests.streamTenEventsThenEnd() { items += 1 }
        XCTAssertEqual(items, 10)
        XCTAssertEqual(dispatcher.count.value, 2)
        await client.close()
    }
}
