import XCTest
import ArriClient
@testable import TestClientSwift

extension TransportTests {
    func testRpcWithNoInput() async throws {
        let result = try await client.tests.nested.emptyParamsRequest()
        XCTAssertEqual(result.message, "ok")
    }

    func testRpcWithNoOutput() async throws {
        try await client.tests.nested.emptyResponseRequest(DefaultPayload(message: "ok"))
    }

    // MARK: errors

    func testServerErrorsKeepTheirCodeMessageAndData() async throws {
        let error = await expectClientError(.notFound) {
            try await client.tests.sendError(SendErrorParams(code: "NOT_FOUND", message: "Book not found", data: JSON(["bookId": "1"])))
        }
        XCTAssertEqual(error?.message, "Book not found")
        XCTAssertEqual(error?.data, JSON(["bookId": "1"]))
        if isHttp { XCTAssertEqual(error?.httpStatus, 404) }
    }

    func testCodesThatAreNotErrorCodesAreRejectedAsInvalidInput() async throws {
        let error = await expectClientError(.invalidInput) {
            try await client.tests.sendError(SendErrorParams(code: "MY_CUSTOM_ERROR", message: "custom", data: nil))
        }
        XCTAssertEqual(error?.message, "MY_CUSTOM_ERROR is not a valid error code")
    }

    func testMissingAuthHeaderFailsInMiddlewareAndFiresOnError() async throws {
        let errors = Shared<[ArriClientError]>([])
        let unauthenticated = try makeClient(transport: transport, headers: nil, onError: { error in
            errors.update { $0.append(error) }
        })
        await expectClientError(.unauthenticated) {
            try await unauthenticated.tests.sendObject(everyTypeInput())
        }
        await unauthenticated.close()
        XCTAssertEqual(errors.value.map(\.code), [.unauthenticated])
    }

    func testCancellingTheTaskThrowsCancelled() async throws {
        let client = self.client
        let task = Task { try await client.tests.sendObject(everyTypeInput()) }
        task.cancel()
        await expectClientError(.cancelled) { try await task.value }
    }

    // MARK: cancellation reaches the server

    func testAHandlerThatFinishesIsReportedAsCompleted() async throws {
        let (trackingId, headers) = tracked()
        let call = client.tests.uploadUntilCancelled(options: ArriCallOptions(headers: headers))
        try await call.send(UploadUntilCancelledItem(index: 0))
        try await call.send(UploadUntilCancelledItem(index: 1))
        let result = try await call.end()
        XCTAssertEqual(result.count, 2)
        try await waitForCallStatus(trackingId, .completed)
    }

    func testBreakingOutOfAnOutputStreamStopsItsHandler() async throws {
        let (trackingId, headers) = tracked()
        var count = 0
        for try await _ in client.tests.streamUntilCancelled(options: ArriOutStreamOptions(headers: headers)) {
            count += 1
            if count == 3 { break }
        }
        try await waitForCallStatus(trackingId, .aborted)
    }

    func testCancelStopsAnInputStreamHandler() async throws {
        let (trackingId, headers) = tracked()
        let call = client.tests.uploadUntilCancelled(options: ArriCallOptions(headers: headers))
        try await call.send(UploadUntilCancelledItem(index: 0))
        try await waitForCallStatus(trackingId, .running)
        call.cancel()
        await expectClientError(.cancelled) { try await call.result }
        try await waitForCallStatus(trackingId, .aborted)
    }

    func testCancellingTheReadingTaskStopsADuplexStreamHandler() async throws {
        let (trackingId, headers) = tracked()
        let call = client.tests.echoUntilCancelled(options: ArriDuplexStreamOptions(headers: headers))
        try await call.send(EchoUntilCancelledItem(index: 7))
        let firstItem = Shared<UInt32?>(nil)
        let reading = Task {
            for try await item in call {
                firstItem.update { $0 = $0 ?? item.index }
            }
        }
        let deadline = Date().addingTimeInterval(2)
        while firstItem.value == nil && Date() < deadline { await sleep(ms: 10) }
        XCTAssertEqual(firstItem.value, 7)
        reading.cancel()
        // a local cancel ends the stream quietly
        try await reading.value
        try await waitForCallStatus(trackingId, .aborted)
    }

    func testClosingTheClientStopsEveryHandler() async throws {
        let closingClient = try makeClient(transport: transport)
        let outStream = tracked()
        let inStream = tracked()
        let duplex = tracked()
        let stream = closingClient.tests.streamUntilCancelled(options: ArriOutStreamOptions(headers: outStream.headers))
        let reading = Task {
            for try await _ in stream {
                // keep reading
            }
        }
        let upload = closingClient.tests.uploadUntilCancelled(options: ArriCallOptions(headers: inStream.headers))
        try await upload.send(UploadUntilCancelledItem(index: 0))
        let echo = closingClient.tests.echoUntilCancelled(options: ArriDuplexStreamOptions(headers: duplex.headers))
        try await echo.send(EchoUntilCancelledItem(index: 0))
        for id in [outStream.trackingId, inStream.trackingId, duplex.trackingId] {
            try await waitForCallStatus(id, .running)
        }
        await closingClient.close()
        _ = try? await reading.value
        for id in [outStream.trackingId, inStream.trackingId, duplex.trackingId] {
            try await waitForCallStatus(id, .aborted)
        }
    }

    // MARK: timeouts

    func testAUnaryCallThatTakesTooLongTimesOutAndStopsOnTheServer() async throws {
        let (trackingId, headers) = tracked()
        await expectClientError(.timeout) {
            try await client.tests.waitUntilCancelled(options: ArriCallOptions(headers: headers, timeout: .milliseconds(100)))
        }
        try await waitForCallStatus(trackingId, .aborted)
    }

    func testACallsTimeoutOverridesTheClients() async throws {
        let timedClient = try makeClient(transport: transport, timeout: .milliseconds(100))
        await expectClientError(.timeout) {
            try await timedClient.tests.waitUntilCancelled(options: ArriCallOptions(headers: tracked().headers))
        }
        // calls that finish in time are unaffected
        let result = try await timedClient.tests.nested.emptyParamsRequest()
        XCTAssertEqual(result.message, "ok")
        // .disabled turns the client's timeout off for one call
        let (trackingId, headers) = tracked()
        let untimed = Task {
            try await timedClient.tests.waitUntilCancelled(options: ArriCallOptions(headers: headers, timeout: .disabled))
        }
        await sleep(ms: 250)
        try await waitForCallStatus(trackingId, .running)
        untimed.cancel()
        await expectClientError(.cancelled) { try await untimed.value }
        await timedClient.close()
    }

    func testAnInputStreamTimesOutIfItsResultHasNotArrived() async throws {
        let (trackingId, headers) = tracked()
        let call = client.tests.uploadUntilCancelled(options: ArriCallOptions(headers: headers, timeout: .milliseconds(200)))
        try await call.send(UploadUntilCancelledItem(index: 0))
        // never ended
        await expectClientError(.timeout) { try await call.result }
        try await waitForCallStatus(trackingId, .aborted)
    }

    // MARK: errors partway through a stream

    func testOutputStreamErrorPartway() async throws {
        var indexes: [UInt8] = []
        let error = await expectClientError(.failedPrecondition) {
            for try await item in client.tests.streamThenFail(StreamThenFailParams(itemCount: 3)) {
                indexes.append(item.index)
            }
        }
        // not a reconnectable error, so the items arrive once
        XCTAssertEqual(indexes, [0, 1, 2])
        XCTAssertEqual(error?.message, "failed partway through the stream")
        XCTAssertEqual(error?.data, JSON(["sent": 3]))
    }

    func testInputStreamErrorWhileTheClientIsStillSending() async throws {
        let call = client.tests.uploadThenFail()
        for (index, fail) in [(0, false), (1, true), (2, false), (3, false)] {
            // sends after the failure may succeed or fail
            try? await call.send(FailingStreamItem(index: UInt32(index), fail: fail))
        }
        let error = await expectClientError(.failedPrecondition) { try await call.result }
        XCTAssertEqual(error?.data, JSON(["index": 1]))
        // once the call has failed, sending gets the same error
        let sendError = await expectClientError(.failedPrecondition) {
            try await call.send(FailingStreamItem(index: 4, fail: false))
        }
        XCTAssertEqual(sendError?.message, error?.message)
        XCTAssertEqual(sendError?.data, error?.data)
    }

    func testSendingAfterEndFailsWithStreamClosed() async throws {
        let call = client.tests.uploadThenFail()
        try await call.send(FailingStreamItem(index: 0, fail: false))
        let result = try await call.end()
        XCTAssertEqual(result.count, 1)
        let error = await expectClientError(.streamClosed) {
            try await call.send(FailingStreamItem(index: 1, fail: false))
        }
        XCTAssertEqual(error?.message, "send() was called after end()")
    }

    func testDuplexStreamErrorWhileTheClientIsStillSending() async throws {
        let call = client.tests.echoThenFail()
        for (index, fail) in [(0, false), (1, false), (2, true), (3, false)] {
            try? await call.send(FailingStreamItem(index: UInt32(index), fail: fail))
        }
        var echoed: [UInt32] = []
        let error = await expectClientError(.failedPrecondition) {
            for try await item in call { echoed.append(item.index) }
        }
        XCTAssertEqual(echoed, [0, 1])
        XCTAssertEqual(error?.data, JSON(["index": 2]))
    }

    // MARK: concurrency

    func testManyCallsOfEveryKindAtOnce() async throws {
        let client = self.client
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<20 {
                group.addTask {
                    let result = try await client.tests.sendObject(everyTypeInput(string: "call \(i)"))
                    XCTAssertEqual(result.string, "call \(i)")
                }
            }
            for _ in 0..<5 {
                group.addTask {
                    var count = 0
                    for try await _ in client.tests.streamTenEventsThenEnd() { count += 1 }
                    XCTAssertEqual(count, 10)
                }
            }
            for i in 0..<5 {
                group.addTask {
                    let call = client.tests.uploadChatMessages()
                    for j in 0...i {
                        try await call.send(chatMessage("\(i)-\(j)"))
                    }
                    let result = try await call.end()
                    XCTAssertEqual(result.count, UInt32(i + 1))
                }
            }
            for i in 0..<5 {
                group.addTask {
                    let call = client.tests.echoObjectStream()
                    let sent = (0..<3).map { everyTypeInput(string: "\(i)-\($0)") }
                    let reading = Task { () -> [String] in
                        var received: [String] = []
                        for try await item in call { received.append(item.string) }
                        return received
                    }
                    for item in sent { try await call.send(item) }
                    try await call.end()
                    let received = try await reading.value
                    XCTAssertEqual(received, sent.map(\.string))
                }
            }
            try await group.waitForAll()
        }
    }

    func testCallsShareTheConnectionTheTransportDefines() async throws {
        let client = self.client
        let ids = try await withThrowingTaskGroup(of: String.self) { group -> Set<String> in
            for _ in 0..<3 {
                group.addTask { try await client.tests.callInfo().connectionId }
            }
            var ids = Set<String>()
            for try await id in group { ids.insert(id) }
            return ids
        }
        // every call on a WebSocket shares it, and each plain HTTP call is its own connection
        XCTAssertEqual(ids.count, isHttp ? 3 : 1)
    }

    // MARK: headers

    func testCustomHeadersClientVersionAndTransportReachTheServer() async throws {
        let info = try await client.tests.callInfo(options: ArriCallOptions(headers: [
            "x-custom-header": "hello",
            "X-Mixed-Case": "World",
        ]))
        XCTAssertEqual(info.transport, transport)
        XCTAssertEqual(info.clientVersion, "10")
        XCTAssertEqual(info.headers["x-test-header"], "test")
        XCTAssertEqual(info.headers["x-custom-header"], "hello")
        // header names are case-insensitive and arrive lowercased
        XCTAssertEqual(info.headers["x-mixed-case"], "World")
    }

    func testCallHeadersOverrideClientHeaders() async throws {
        let info = try await client.tests.callInfo(options: ArriCallOptions(headers: ["x-test-header": "override"]))
        XCTAssertEqual(info.headers["x-test-header"], "override")
    }

    func testHeadersCanBeComputedAsynchronously() async throws {
        let asyncClient = try TestClient(ArriClientConfig(
            baseURL: baseURL,
            transport: transport,
            headers: {
                await sleep(ms: 50)
                return defaultHeaders
            }
        ))
        let result = try await asyncClient.tests.nested.emptyParamsRequest()
        await asyncClient.close()
        XCTAssertEqual(result.message, "ok")
    }

    func testCallHeadersAreMergedOverClientHeaders() async throws {
        let headerless = try makeClient(transport: transport, headers: nil)
        let result = try await headerless.tests.nested.emptyParamsRequest(options: ArriCallOptions(headers: defaultHeaders))
        await headerless.close()
        XCTAssertEqual(result.message, "ok")
    }

    // MARK: output streams

    func testIterateUntilTheServerEndsTheStream() async throws {
        var messages: [ChatMessage] = []
        for try await message in client.tests.streamTenEventsThenEnd() {
            messages.append(message)
        }
        XCTAssertEqual(messages.count, 10)
    }

    func testOnOpenFiresBeforeTheItems() async throws {
        let events = Shared<[String]>([])
        for try await _ in client.tests.streamTenEventsThenEnd(options: ArriOutStreamOptions(onOpen: {
            events.update { $0.append("open") }
        })) {
            events.update { $0.append("message") }
        }
        XCTAssertEqual(events.value, ["open"] + Array(repeating: "message", count: 10))
    }

    func testBreakingOutOfTheLoopCancelsAnEndlessStream() async throws {
        var count = 0
        for try await message in client.tests.streamMessages(ChatMessageParams(channelId: "1")) {
            switch message {
            case .text(let msg): XCTAssertEqual(msg.channelId, "1")
            case .image(let msg): XCTAssertEqual(msg.channelId, "1")
            case .url(let msg): XCTAssertEqual(msg.channelId, "1")
            }
            count += 1
            if count >= 12 { break }
        }
        XCTAssertEqual(count, 12)
    }

    func testCancelEndsAStreamQuietly() async throws {
        let stream = client.tests.streamMessages(ChatMessageParams(channelId: "1"))
        var count = 0
        for try await _ in stream {
            count += 1
            if count == 5 { stream.cancel() }
        }
        XCTAssertEqual(count, 5)
    }

    func testLargeMessages() async throws {
        let start = Date()
        var count = 0
        for try await message in client.tests.streamLargeObjects() {
            XCTAssertEqual(message.objects.count, 10000)
            count += 1
            if count >= 3 { break }
        }
        XCTAssertEqual(count, 3)
        print("[\(transport)] 3 large messages took \(Int(Date().timeIntervalSince(start) * 1000))ms")
    }

    func testStreamErrorsAreThrownByTheIterator() async throws {
        let unauthenticated = try makeClient(transport: transport, headers: nil)
        await expectClientError(.unauthenticated) {
            for try await _ in unauthenticated.tests.streamTenEventsThenEnd() {
                // nothing
            }
        }
        await unauthenticated.close()
    }

    func testAnonymousInputAndOutputTypes() async throws {
        var count = 0
        for try await user in client.users.watchUser(UsersWatchUserInput(userId: "12345")) {
            XCTAssertEqual(user.id, "12345")
            XCTAssertNotEqual(user.createdAt, Date(timeIntervalSince1970: 0))
            count += 1
        }
        XCTAssertEqual(count, 10)
    }

    // MARK: output stream resilience

    func testReconnectsWhenTheServerCannotContinueTheStream() async throws {
        let opens = Shared(0)
        let stream = client.tests.streamAutoReconnect(AutoReconnectParams(messageCount: 10), options: ArriOutStreamOptions(onOpen: {
            opens.update { $0 += 1 }
        }))
        var counts: [UInt8] = []
        for try await message in stream {
            counts.append(message.count)
            if counts.count == 30 { stream.cancel() }
        }
        XCTAssertEqual(opens.value, 3)
        // each connection starts the count over
        XCTAssertEqual(Array(counts.prefix(11)), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 1])
    }

    func testReconnectsWithNewCredentials() async throws {
        let dynamicClient = try TestClient(ArriClientConfig(
            baseURL: baseURL,
            transport: transport,
            headers: { ["x-test-header": UUID().uuidString] }
        ))
        let opens = Shared(0)
        let stream = dynamicClient.tests.streamRetryWithNewCredentials(options: ArriOutStreamOptions(onOpen: {
            opens.update { $0 += 1 }
        }))
        var messageCount = 0
        for try await _ in stream {
            messageCount += 1
            if messageCount == 40 { stream.cancel() }
        }
        await dynamicClient.close()
        XCTAssertEqual(messageCount, 40)
        XCTAssertEqual(opens.value, 4)
    }

    func testReusingExpiredCredentialsFailsTheReconnect() async throws {
        let staticClient = try makeClient(transport: transport, headers: ["x-test-header": UUID().uuidString])
        var messageCount = 0
        await expectClientError(.permissionDenied) {
            for try await _ in staticClient.tests.streamRetryWithNewCredentials() {
                messageCount += 1
            }
        }
        await staticClient.close()
        XCTAssertEqual(messageCount, 10)
    }

    func testResumesAfterTheLastItemItReceived() async throws {
        let opens = Shared(0)
        let stream = client.tests.streamResumable(StreamResumableParams(total: 20, perConnection: 5), options: ArriOutStreamOptions(onOpen: {
            opens.update { $0 += 1 }
        }))
        var indexes: [UInt16] = []
        for try await item in stream { indexes.append(item.index) }
        XCTAssertEqual(indexes, Array(0..<20))
        XCTAssertEqual(opens.value, 4)
        XCTAssertEqual(stream.lastMsgId, "19")
    }

    func testAStreamCanResumeFromAKnownId() async throws {
        var indexes: [UInt16] = []
        for try await item in client.tests.streamResumable(StreamResumableParams(total: 5, perConnection: 5), options: ArriOutStreamOptions(lastMsgId: "2")) {
            indexes.append(item.index)
        }
        XCTAssertEqual(indexes, [3, 4])
    }

    func testAutoReconnectFalseThrowsTheError() async throws {
        var counts: [UInt8] = []
        await expectClientError(.unavailable) {
            for try await message in client.tests.streamAutoReconnect(AutoReconnectParams(messageCount: 5), options: ArriOutStreamOptions(autoReconnect: false)) {
                counts.append(message.count)
            }
        }
        XCTAssertEqual(counts, [1, 2, 3, 4, 5])
    }

    func testHeartbeatsKeepAnIdleStreamOpen() async throws {
        // the server sends heartbeats every 500ms, and clients give up after 1000ms of silence
        let opens = Shared(0)
        var indexes: [UInt8] = []
        for try await item in client.tests.streamWithPause(StreamWithPauseParams(pauseMs: 1600), options: ArriOutStreamOptions(onOpen: {
            opens.update { $0 += 1 }
        })) {
            indexes.append(item.index)
        }
        XCTAssertEqual(indexes, [0, 1])
        XCTAssertEqual(opens.value, 1)
    }

    // MARK: input streams

    func testSendItemsThenEnd() async throws {
        let call = client.tests.uploadChatMessages()
        let sent = [chatMessage("a"), chatMessage("b"), chatMessage("c")]
        for message in sent {
            try await call.send(message)
        }
        let result = try await call.end()
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.messages, sent)
    }

    func testSendAnAsyncSequenceOfItems() async throws {
        let call = client.tests.uploadChatMessages()
        let sent = [chatMessage("a"), chatMessage("b")]
        let items = AsyncStream<ChatMessage> { continuation in
            for message in sent { continuation.yield(message) }
            continuation.finish()
        }
        try await call.send(contentsOf: items)
        let result = try await call.end()
        XCTAssertEqual(result.messages, sent)
    }

    func testEmptyInputStream() async throws {
        let result = try await client.tests.uploadChatMessages().end()
        XCTAssertEqual(result, UploadChatMessagesResult(count: 0, messages: []))
    }

    func testCancelThrowsCancelledFromTheResult() async throws {
        let call = client.tests.uploadChatMessages()
        try await call.send(chatMessage("a"))
        call.cancel()
        await expectClientError(.cancelled) { try await call.result }
    }

    // MARK: duplex streams

    func testEchoesEveryItemInOrder() async throws {
        let call = client.tests.echoObjectStream()
        let sent = (0..<5).map { everyTypeInput(string: "item \($0)", int64: Int64($0)) }
        let reading = Task { () -> [ObjectWithEveryType] in
            var received: [ObjectWithEveryType] = []
            for try await item in call { received.append(item) }
            return received
        }
        for item in sent {
            try await call.send(item)
        }
        try await call.end()
        let received = try await reading.value
        XCTAssertEqual(received, sent)
    }

    func testBreakingOutOfADuplexStreamEndsItQuietly() async throws {
        let call = client.tests.echoObjectStream()
        let input = everyTypeInput()
        try await call.send(input)
        for try await item in call {
            XCTAssertEqual(item.string, input.string)
            break
        }
    }
}
