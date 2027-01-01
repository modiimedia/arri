import Foundation
import AsyncHTTPClient
import NIOCore
import NIOHTTP1

private let connectionIdHeader = "arri-connection-id"
private let sequenceHeader = "arri-seq"

/// Headers HTTP manages itself. Never copied from response headers into Arri headers.
private let protectedHttpHeaders: Set<String> = [
    "connection",
    "content-encoding",
    "content-length",
    "content-type",
    "expect",
    "host",
    "keep-alive",
    "last-event-id",
    "proxy-authenticate",
    "proxy-authorization",
    "proxy-connection",
    "te",
    "trailer",
    "transfer-encoding",
    "upgrade",
    "cache-control",
    "x-accel-buffering",
    "date",
    "vary",
]

/// The HTTP binding's default rpc path: `users.getUser` → `/users/get-user`
public func arriDefaultRpcPath(_ rpcName: String) -> String {
    let parts = rpcName.split(separator: ".", omittingEmptySubsequences: false).map { part -> String in
        let kebab = kebabCase(String(part))
        return String(kebab.unicodeScalars.filter { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "-", "_", "~": return true
            default: return false
            }
        }.map(Character.init))
    }
    return "/" + parts.joined(separator: "/")
}

/// `getUser` → `get-user`, `HTTPServer` → `http-server`, `snake_case` → `snake-case`
func kebabCase(_ input: String) -> String {
    var words: [String] = []
    var current = ""
    let chars = Array(input)
    for (i, char) in chars.enumerated() {
        if char == "_" || char == "-" || char == " " || char == "/" {
            if !current.isEmpty { words.append(current) }
            current = ""
            continue
        }
        if char.isUppercase, !current.isEmpty {
            let previous = chars[i - 1]
            let nextIsLower = i + 1 < chars.count && chars[i + 1].isLowercase
            if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
                words.append(current)
                current = ""
            }
        }
        current.append(char)
    }
    if !current.isEmpty { words.append(current) }
    return words.map { $0.lowercased() }.joined(separator: "-")
}

/// Sends calls over HTTP as described in the HTTP binding spec.
///
/// - Unary calls and output streams are a single `POST`. Output streams arrive as Server-Sent Events.
/// - Input and bidirectional streams are split calls on a logical connection, which this dispatcher
///   opens when it first needs one, closes once it has had no split calls for its idle timeout, and
///   reopens if it expires.
///
/// Requests go through AsyncHTTPClient, so this works on Linux as well as Apple platforms.
public final class HttpDispatcher: ArriDispatcher, @unchecked Sendable {
    /// The HTTPClient dispatchers use unless given one. It's never shut down, and allows many
    /// connections per host, since every open output stream and split call holds one.
    public static let sharedHTTPClient: HTTPClient = {
        var configuration = HTTPClient.Configuration()
        configuration.connectionPool = .init(idleTimeout: .seconds(60), concurrentHTTP1ConnectionsPerHostSoftLimit: 256)
        return HTTPClient(eventLoopGroup: HTTPClient.defaultEventLoopGroup, configuration: configuration)
    }()

    public let transport: String
    private let httpClient: HTTPClient
    private let rpcPath: @Sendable (String) -> String
    private let optionBaseURL: String?
    private let optionPrefix: String?
    private let optionIdleTimeout: ArriTimeout?

    private struct State {
        var baseURL: String?
        var prefix: String = ""
        var isSetUp = false
        var idleTimer: IdleTimer?
        var activeCalls: [ObjectIdentifier: any ArriDispatchedCall] = [:]
        var logicalConnection: Task<String, Error>?
        /// The custom headers of the request that opened the logical connection. Sent again when
        /// disconnecting, since servers may bind a logical connection to whoever opened it.
        var logicalConnectionHeaders = ArriHeaders()
        /// Never reused, as split calls require
        var nextReqId = 1
        var splitCallsInProgress = 0
    }

    private let state = Locked(State())

    /// - Parameters:
    ///   - baseURL: The server's origin, plus any path a proxy in front of it adds. Procedure paths
    ///     from the app definition are relative to it. Defaults to the client's `baseURL`; required
    ///     when the dispatcher is used on its own.
    ///   - prefix: The server's HTTP adapter prefix. The binding's endpoints live under it
    ///     (`{prefix}/arri/connect`, ...), and so do paths derived from rpc names when a call has no
    ///     `httpPath`. Defaults to the app definition's `transports.http.prefix`, or `""`.
    ///   - httpClient: Defaults to ``sharedHTTPClient``. You own one you pass in, and shut it down.
    ///   - rpcPath: Maps an rpc name to its path when a call has no `httpPath`. Must match the
    ///     server's. Defaults to ``arriDefaultRpcPath(_:)``.
    ///   - name: The transport's name, matching the server's HTTP adapter
    ///   - idleTimeout: How long the logical connection that split calls use stays open with no split
    ///     calls in progress. Defaults to the client's `idleTimeout`, or 60 seconds. `.disabled` keeps
    ///     it until ``close()``, or until the server forgets it.
    public init(
        baseURL: String? = nil,
        prefix: String? = nil,
        httpClient: HTTPClient? = nil,
        rpcPath: (@Sendable (String) -> String)? = nil,
        name: String = "http",
        idleTimeout: ArriTimeout? = nil
    ) {
        self.transport = name
        self.httpClient = httpClient ?? HttpDispatcher.sharedHTTPClient
        self.rpcPath = rpcPath ?? { arriDefaultRpcPath($0) }
        self.optionBaseURL = baseURL.map(trimTrailingSlashes)
        self.optionPrefix = prefix.map(trimTrailingSlashes)
        self.optionIdleTimeout = idleTimeout
        state.withLock { s in
            s.baseURL = self.optionBaseURL
            s.prefix = self.optionPrefix ?? ""
        }
        if idleTimeout != nil {
            state.withLock { $0.idleTimer = self.makeIdleTimer(idleTimeout) }
        }
    }

    private func makeIdleTimer(_ option: ArriTimeout?) -> IdleTimer {
        return IdleTimer(timeoutMs: IdleTimer.timeoutMs(option)) { [weak self] _ in
            guard let self = self else { return }
            let isIdle = self.state.withLock { $0.splitCallsInProgress == 0 }
            if isIdle { Task { await self.disconnect() } }
        }
    }

    public func setup(_ setup: ArriDispatcherSetup) throws {
        guard let base = optionBaseURL ?? setup.baseURL.map(trimTrailingSlashes) else {
            throw ArriClientError(code: .unimplemented, message: "The \(transport) transport needs a baseURL")
        }
        let prefix = optionPrefix ?? trimTrailingSlashes(setup.entry?.string("prefix") ?? "")
        try state.withLock { s in
            if s.isSetUp {
                if s.baseURL != base || s.prefix != prefix {
                    throw ArriClientError(code: .unimplemented, message: "This \(transport) dispatcher is already set up for \(s.baseURL ?? "")\(s.prefix), so it can't also be used for \(base)\(prefix). Give each client its own dispatcher.")
                }
                return
            }
            s.isSetUp = true
            s.baseURL = base
            s.prefix = prefix
            if optionIdleTimeout == nil {
                s.idleTimer?.stop()
                s.idleTimer = makeIdleTimer(setup.idleTimeout)
            }
        }
    }

    public func dispatch(_ request: ArriCallRequest) -> any ArriDispatchedCall {
        guard state.withLock({ $0.baseURL }) != nil else {
            return ArriFailedCall(ArriClientError(code: .unimplemented, message: "The \(transport) transport needs a baseURL. Pass one, or pass the dispatcher to a client that has one."))
        }
        return request.kind.hasInputStream ? dispatchSplitCall(request) : dispatchSingleCall(request)
    }

    public func close() async {
        let (calls, timer) = state.withLock { s in (Array(s.activeCalls.values), s.idleTimer) }
        for call in calls {
            call.cancel(reason: "dispatcher closed")
        }
        timer?.stop()
        await disconnect()
    }

    fileprivate func track(_ call: any ArriDispatchedCall) {
        state.withLock { $0.activeCalls[ObjectIdentifier(call)] = call }
    }

    fileprivate func untrack(_ call: any ArriDispatchedCall) {
        state.withLock { _ = $0.activeCalls.removeValue(forKey: ObjectIdentifier(call)) }
    }

    /// Ends the logical connection, if there is one. The next split call opens a new one.
    private func disconnect() async {
        let (connection, headers) = state.withLock { s -> (Task<String, Error>?, ArriHeaders) in
            let connection = s.logicalConnection
            s.logicalConnection = nil
            return (connection, s.logicalConnectionHeaders)
        }
        guard let connection = connection, let connectionId = try? await connection.value else { return }
        var request = HTTPClientRequest(url: bindingUrl("/arri/disconnect"))
        request.method = .POST
        for (key, value) in headers {
            request.headers.add(name: key, value: value)
        }
        request.headers.replaceOrAdd(name: connectionIdHeader, value: connectionId)
        // the server forgets idle connections anyway
        _ = try? await httpClient.execute(request, deadline: .now() + .seconds(10))
    }

    // MARK: single calls

    /// Unary calls and output streams: one request carries the call
    private func dispatchSingleCall(_ request: ArriCallRequest) -> any ArriDispatchedCall {
        let call = HttpSingleCall(rpcName: request.rpcName, dispatcher: self)
        track(call)
        var httpRequest = HTTPClientRequest(url: rpcUrl(request))
        httpRequest.method = .POST
        httpRequest.headers = callHeaders(request)
        if let body = request.body, !body.isEmpty {
            httpRequest.headers.replaceOrAdd(name: "content-type", value: request.contentType ?? arriDefaultContentType)
            httpRequest.body = .bytes(ByteBuffer(bytes: body))
        }
        let client = httpClient
        let task = Task {
            do {
                let response = try await client.execute(httpRequest, deadline: .distantFuture)
                try await self.readResponse(request, response, call.responses, abort: { call.abort() })
            } catch {
                call.responses.fail(ArriClientError.from(error))
            }
            self.untrack(call)
        }
        call.setTask(task)
        return call
    }

    // MARK: split calls

    /// Input and bidirectional streams: the call is started by one request, which receives the
    /// output, and its input is sent as separate requests on a logical connection.
    private func dispatchSplitCall(_ request: ArriCallRequest) -> any ArriDispatchedCall {
        let reqId = state.withLock { s -> String in
            let id = s.nextReqId
            s.nextReqId += 1
            s.splitCallsInProgress += 1
            s.idleTimer?.stop()
            return String(id)
        }
        let call = HttpSplitCall(reqId: reqId, request: request, dispatcher: self)
        track(call)
        call.startTask = Task { try await self.startSplitCall(request, call: call, isRetry: false) }
        let startTask = call.startTask!
        Task {
            do {
                try await startTask.value
            } catch {
                call.responses.fail(ArriClientError.from(error))
                call.done()
            }
        }
        return call
    }

    /// Starts the call and sends STREAM_START. Returns once the server has accepted STREAM_START,
    /// which also proves the logical connection is alive. If it expired, nothing has run yet, so the
    /// call is started again on a new connection.
    private func startSplitCall(_ request: ArriCallRequest, call: HttpSplitCall, isRetry: Bool) async throws {
        let connection = connect(request)
        let connectionId = try await connection.value
        call.connectionId.withLock { $0 = connectionId }
        if !call.responses.isOpen { throw call.responses.callOverError() }
        var httpRequest = HTTPClientRequest(url: rpcUrl(request))
        httpRequest.method = .POST
        httpRequest.headers = callHeaders(request)
        httpRequest.headers.replaceOrAdd(name: connectionIdHeader, value: connectionId)
        httpRequest.headers.replaceOrAdd(name: "req-id", value: call.reqId)
        let client = httpClient
        // don't wait for the output request: its response may not come until the call ends
        let output = Task { try await client.execute(httpRequest, deadline: .distantFuture) }
        call.setOutputTask(output)
        if !call.responses.isOpen {
            output.cancel()
            throw call.responses.callOverError()
        }
        do {
            try await sendInputMessage(
                .streamStart(ArriStreamStartMessage(reqId: call.reqId, contentType: request.contentType ?? arriDefaultContentType)),
                seq: 0,
                connectionId: connectionId,
                request: request
            )
        } catch let error as ArriClientError {
            if !isRetry && error.type == "UNKNOWN_CONNECTION" {
                output.cancel()
                state.withLock { s in
                    if s.logicalConnection == connection { s.logicalConnection = nil }
                }
                return try await startSplitCall(request, call: call, isRetry: true)
            }
            if error.code == .notFound {
                // The call ended before it got its input, e.g. middleware rejected it. The output
                // request has the reason, and it's already complete.
                do {
                    let response = try await output.value
                    try await readResponse(request, response, call.responses, abort: { output.cancel() })
                } catch {
                    call.responses.fail(ArriClientError.from(error))
                }
            }
            output.cancel()
            throw error
        }
        let reader = Task {
            do {
                let response = try await output.value
                try await self.readResponse(request, response, call.responses, abort: { call.abortOutput() })
            } catch {
                call.responses.fail(ArriClientError.from(error))
            }
            call.done()
        }
        call.setReaderTask(reader)
        if !call.responses.isOpen { call.abortOutput() }
    }

    fileprivate func sendInputMessage(_ message: ArriMessage, seq: Int?, connectionId: String, request: ArriCallRequest) async throws {
        var httpRequest = HTTPClientRequest(url: bindingUrl("/arri/messages"))
        httpRequest.method = .POST
        httpRequest.headers = callHeaders(request)
        httpRequest.headers.replaceOrAdd(name: connectionIdHeader, value: connectionId)
        if let seq = seq {
            httpRequest.headers.replaceOrAdd(name: sequenceHeader, value: String(seq))
        }
        let encoded: Data
        do {
            encoded = try message.encode()
        } catch {
            throw ArriClientError(code: .badRequest, message: "\(error)", cause: error)
        }
        httpRequest.body = .bytes(ByteBuffer(bytes: encoded))
        let response: HTTPClientResponse
        do {
            response = try await httpClient.execute(httpRequest, deadline: .distantFuture)
        } catch {
            throw ArriClientError.from(error)
        }
        if response.status.code != 204 {
            throw await readError(response)
        }
        _ = try? await response.body.collect(upTo: 1024 * 1024)
    }

    fileprivate func splitCallDone() {
        state.withLock { s in
            s.splitCallsInProgress -= 1
            if s.splitCallsInProgress == 0 { s.idleTimer?.start() }
        }
    }

    private func connect(_ request: ArriCallRequest) -> Task<String, Error> {
        return state.withLock { s -> Task<String, Error> in
            if let existing = s.logicalConnection { return existing }
            s.logicalConnectionHeaders = request.headers
            var httpRequest = HTTPClientRequest(url: bindingUrl(prefix: s.prefix, baseURL: s.baseURL ?? "", "/arri/connect"))
            httpRequest.method = .POST
            httpRequest.headers = callHeaders(request)
            let client = httpClient
            let task = Task<String, Error> {
                let response: HTTPClientResponse
                do {
                    response = try await client.execute(httpRequest, deadline: .now() + .seconds(30))
                } catch {
                    throw ArriClientError.from(error)
                }
                if response.status.code < 200 || response.status.code >= 300 {
                    throw await readError(response)
                }
                let body = try await response.body.collect(upTo: 1024 * 1024)
                guard let json = try? JSON(data: Data(buffer: body)), let id = json["connectionId"].string else {
                    throw ArriClientError(code: .invalidResponse, message: "connect response has no connectionId")
                }
                return id
            }
            s.logicalConnection = task
            Task { [weak self] in
                if (try? await task.value) == nil {
                    self?.state.withLock { s in
                        if s.logicalConnection == task { s.logicalConnection = nil }
                    }
                }
            }
            return task
        }
    }

    // MARK: responses

    /// Turns the response that carries a call's output into messages
    private func readResponse(
        _ request: ArriCallRequest,
        _ response: HTTPClientResponse,
        _ responses: ArriCallResponses,
        abort: @escaping @Sendable () -> Void
    ) async throws {
        let status = Int(response.status.code)
        if status < 200 || status >= 300 {
            responses.fail(await readError(response))
            return
        }
        let contentType = response.headers.first(name: "content-type") ?? ""
        let isEventStream = mediaType(contentType) == "text/event-stream"
        if !request.kind.hasOutputStream {
            if isEventStream {
                responses.fail(ArriClientError(code: .invalidResponse, message: "expected a single response for \"\(request.rpcName)\" but got an event stream"))
                return
            }
            let body = try await response.body.collect(upTo: Int.max)
            responses.push(.ok(ArriOkMessage(
                reqId: "",
                contentType: contentType.isEmpty ? nil : contentType,
                headers: arriHeaders(from: response.headers),
                body: body.readableBytes > 0 ? Data(buffer: body) : nil
            )))
            responses.finish()
            return
        }
        if !isEventStream {
            responses.fail(ArriClientError(code: .invalidResponse, message: "expected an event stream for \"\(request.rpcName)\" but got \"\(contentType)\"", httpStatus: status))
            return
        }
        responses.push(.streamStart(ArriStreamStartMessage(reqId: "", headers: arriHeaders(from: response.headers))))
        let watchdog = HeartbeatWatchdog { silentForMs in
            responses.fail(ArriClientError(code: .connectionError, message: "nothing received for \(silentForMs)ms, more than \(arriMissedHeartbeatsBeforeDead) heartbeat intervals"))
            abort()
        }
        watchdog.start(intervalMs: response.headers.first(name: "heartbeat-interval").flatMap { UInt64($0) })
        defer { watchdog.stop() }
        var parser = ArriSseParser()
        for try await chunk in response.body {
            if !responses.isOpen { return }
            watchdog.touch()
            for event in parser.feed(chunk.readableBytesView) {
                switch event.event {
                case nil, "", "message":
                    responses.push(.streamData(ArriStreamDataMessage(reqId: "", msgId: event.id, body: event.data)))
                case "STREAM_END":
                    responses.finish()
                    return
                case "ERROR":
                    responses.fail(ArriClientError.fromBody(event.data) ?? ArriClientError(
                        code: .invalidResponse,
                        message: "received an invalid ERROR event",
                        responseBody: String(decoding: event.data, as: UTF8.self)
                    ))
                    return
                default:
                    // HEARTBEAT, and events this client doesn't know
                    break
                }
            }
        }
        responses.fail(ArriClientError(code: .connectionError, message: "the stream ended before STREAM_END"))
    }

    private func callHeaders(_ request: ArriCallRequest) -> HTTPHeaders {
        var headers = HTTPHeaders()
        for (key, value) in request.headers {
            headers.replaceOrAdd(name: key, value: value)
        }
        if let version = request.clientVersion, !version.isEmpty {
            headers.replaceOrAdd(name: "client-version", value: version)
        }
        if let lastMsgId = request.lastMsgId, !lastMsgId.isEmpty {
            headers.replaceOrAdd(name: "last-event-id", value: lastMsgId)
        }
        let accept = request.accept ?? request.contentType
        if request.kind.hasOutputStream {
            headers.replaceOrAdd(name: "accept", value: accept.map { "text/event-stream, \($0)" } ?? "text/event-stream")
        } else if let accept = accept {
            headers.replaceOrAdd(name: "accept", value: accept)
        }
        return headers
    }

    private func rpcUrl(_ request: ArriCallRequest) -> String {
        let (base, prefix) = state.withLock { ($0.baseURL ?? "", $0.prefix) }
        return base + (request.httpPath ?? prefix + rpcPath(request.rpcName))
    }

    /// One of the binding's own endpoints, e.g. `/arri/connect`
    private func bindingUrl(_ path: String) -> String {
        let (base, prefix) = state.withLock { ($0.baseURL ?? "", $0.prefix) }
        return bindingUrl(prefix: prefix, baseURL: base, path)
    }

    private func bindingUrl(prefix: String, baseURL: String, _ path: String) -> String {
        return baseURL + prefix + path
    }
}

private func readError(_ response: HTTPClientResponse) async -> ArriClientError {
    let status = Int(response.status.code)
    let body = (try? await response.body.collect(upTo: 4 * 1024 * 1024)).map { Data(buffer: $0) }
    if let error = ArriClientError.fromBody(body, httpStatus: status) {
        return error
    }
    return ArriClientError(
        code: ArriClientError.codeFromHttpStatus(status),
        message: "\(status) \(response.status.reasonPhrase)".trimmingCharacters(in: .whitespaces),
        httpStatus: status,
        responseBody: body.map { String(decoding: $0, as: UTF8.self) }
    )
}

private func arriHeaders(from headers: HTTPHeaders) -> ArriHeaders {
    var result = ArriHeaders()
    for (name, value) in headers {
        let key = name.lowercased()
        if protectedHttpHeaders.contains(key) || isArriReservedHeader(key) || isArriBindingHeader(key) {
            continue
        }
        // headers that aren't representable as Arri headers are left out
        try? result.append(key, value)
    }
    return result
}

private func mediaType(_ contentType: String) -> String {
    return (contentType.split(separator: ";").first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
}

private extension Data {
    init(buffer: ByteBuffer) {
        self = buffer.withUnsafeReadableBytes { Data($0) }
    }
}

/// A unary call or output stream: one request
private final class HttpSingleCall: ArriDispatchedCall, @unchecked Sendable {
    let responses = ArriCallResponses()
    let rpcName: String
    private weak var dispatcher: HttpDispatcher?
    private let task = Locked<Task<Void, Never>?>(nil)

    init(rpcName: String, dispatcher: HttpDispatcher) {
        self.rpcName = rpcName
        self.dispatcher = dispatcher
    }

    func setTask(_ task: Task<Void, Never>) {
        self.task.withLock { $0 = task }
    }

    func abort() {
        task.current?.cancel()
    }

    func nextResponse() async throws -> ArriCallResponse? {
        return try await responses.next()
    }

    func send(_ body: Data) async throws {
        throw notAnInputStream(rpcName)
    }

    func end() async throws {
        throw notAnInputStream(rpcName)
    }

    func cancel(reason: String?) {
        guard responses.fail(ArriClientError.cancelled(reason)) else { return }
        abort()
        dispatcher?.untrack(self)
    }
}

/// An input or bidirectional stream: a split call
private final class HttpSplitCall: ArriDispatchedCall, @unchecked Sendable {
    let responses = ArriCallResponses()
    let reqId: String
    let request: ArriCallRequest
    let connectionId = Locked<String?>(nil)
    var startTask: Task<Void, Error>?
    private weak var dispatcher: HttpDispatcher?
    private struct State {
        /// STREAM_START is always 0
        var nextSeq = 1
        var isEnded = false
        var isDone = false
        var output: Task<HTTPClientResponse, Error>?
        var reader: Task<Void, Never>?
    }
    private let state = Locked(State())

    init(reqId: String, request: ArriCallRequest, dispatcher: HttpDispatcher) {
        self.reqId = reqId
        self.request = request
        self.dispatcher = dispatcher
    }

    func setOutputTask(_ task: Task<HTTPClientResponse, Error>) {
        state.withLock { $0.output = task }
    }

    func setReaderTask(_ task: Task<Void, Never>) {
        state.withLock { $0.reader = task }
    }

    func abortOutput() {
        let (output, reader) = state.withLock { ($0.output, $0.reader) }
        output?.cancel()
        reader?.cancel()
    }

    /// The call is over, however it ended
    func done() {
        let wasDone = state.withLock { s -> Bool in
            let wasDone = s.isDone
            s.isDone = true
            return wasDone
        }
        if wasDone { return }
        dispatcher?.untrack(self)
        dispatcher?.splitCallDone()
    }

    func nextResponse() async throws -> ArriCallResponse? {
        return try await responses.next()
    }

    func send(_ body: Data) async throws {
        let seq = try state.withLock { s -> Int in
            if s.isEnded { throw ArriClientError.sendAfterEnd() }
            let seq = s.nextSeq
            s.nextSeq += 1
            return seq
        }
        try await enqueue(.streamData(ArriStreamDataMessage(reqId: reqId, body: body)), seq: seq)
    }

    func end() async throws {
        let seq = state.withLock { s -> Int? in
            if s.isEnded { return nil }
            s.isEnded = true
            let seq = s.nextSeq
            s.nextSeq += 1
            return seq
        }
        guard let seq = seq else { return }
        try await enqueue(.streamEnd(ArriStreamEndMessage(reqId: reqId)), seq: seq)
    }

    /// Sequence numbers are assigned in the order send() is called. The requests themselves go out
    /// concurrently once the call has started, and the server puts them back in order.
    private func enqueue(_ message: ArriMessage, seq: Int) async throws {
        do {
            try await startTask?.value
        } catch {
            // the call failed to start, so the responses have the reason
            throw responses.callOverError()
        }
        if !responses.isOpen { throw responses.callOverError() }
        guard let dispatcher = dispatcher, let connectionId = connectionId.current else {
            throw responses.callOverError()
        }
        try await dispatcher.sendInputMessage(message, seq: seq, connectionId: connectionId, request: request)
    }

    func cancel(reason: String?) {
        guard responses.fail(ArriClientError.cancelled(reason)) else { return }
        startTask?.cancel()
        abortOutput()
        done()
        if let connectionId = connectionId.current, let dispatcher = dispatcher {
            let message = ArriMessage.cancel(ArriCancelMessage(reqId: reqId, reason: reason))
            let request = self.request
            Task {
                try? await dispatcher.sendInputMessage(message, seq: nil, connectionId: connectionId, request: request)
            }
        }
    }
}

private func notAnInputStream(_ rpcName: String) -> ArriClientError {
    return ArriClientError(code: .badRequest, message: "\"\(rpcName)\" does not take a stream of inputs")
}
