import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The WebSocket subprotocol for this protocol version. See the WebSocket binding spec.
public let arriWebSocketSubprotocol = "arrirpc.\(arriProtocolVersion)"

/// Where servers accept WebSocket upgrades unless the app definition says otherwise
public let arriDefaultWebSocketPath = "/arri/ws"

/// Sends calls over WebSockets as described in the WebSocket binding spec. Every call shares one
/// socket, opened on the first call and closed once it has had no calls for its idle timeout. After
/// a GOAWAY, new calls open a new socket while calls in progress finish on the old one.
///
/// Uses `URLSessionWebSocketTask`. Custom headers are sent with each call's INVOCATION, not on the
/// handshake.
public final class WsDispatcher: ArriDispatcher, @unchecked Sendable {
    public let transport: String
    private let session: URLSession
    private let ownsSession: Bool
    private let optionURL: String?
    private let optionIdleTimeout: ArriTimeout?

    private struct State {
        var url: String?
        var isSetUp = false
        var idleTimeoutMs: Int?
        var current: WsSocket?
        var sockets: [ObjectIdentifier: WsSocket] = [:]
    }

    private let state = Locked(State())

    /// - Parameters:
    ///   - url: The full URL of the server's WebSocket endpoint, e.g. `wss://api.example.com/arri/ws`.
    ///     Defaults to the client's `baseURL` with a `ws://` or `wss://` scheme, plus the app
    ///     definition's `transports.ws.path` (`/arri/ws` if it has none). Required when the
    ///     dispatcher is used on its own.
    ///   - urlSession: The session sockets are opened with. Defaults to one the dispatcher creates.
    ///   - name: The transport's name, matching the server's WebSocket adapter
    ///   - idleTimeout: How long the socket stays open with no calls in progress. Defaults to the
    ///     client's `idleTimeout`, or 60 seconds. `.disabled` keeps it open until ``close()``.
    public init(
        url: String? = nil,
        urlSession: URLSession? = nil,
        name: String = "ws",
        idleTimeout: ArriTimeout? = nil
    ) {
        self.transport = name
        self.optionURL = url
        self.optionIdleTimeout = idleTimeout
        self.ownsSession = urlSession == nil
        self.session = urlSession ?? URLSession(configuration: .default)
        state.withLock { s in
            s.url = url
            s.idleTimeoutMs = IdleTimer.timeoutMs(idleTimeout)
        }
    }

    deinit {
        if ownsSession { session.invalidateAndCancel() }
    }

    public func setup(_ setup: ArriDispatcherSetup) throws {
        var url = optionURL
        if url == nil, let baseURL = setup.baseURL {
            var base = trimTrailingSlashes(baseURL)
            if base.lowercased().hasPrefix("https://") {
                base = "wss://" + base.dropFirst("https://".count)
            } else if base.lowercased().hasPrefix("http://") {
                base = "ws://" + base.dropFirst("http://".count)
            }
            url = base + (setup.entry?.string("path") ?? arriDefaultWebSocketPath)
        }
        guard let resolved = url else {
            throw ArriClientError(code: .unimplemented, message: "The \(transport) transport needs a url, or a baseURL to derive it from")
        }
        try state.withLock { s in
            if s.isSetUp {
                if s.url != resolved {
                    throw ArriClientError(code: .unimplemented, message: "This \(transport) dispatcher is already set up for \(s.url ?? ""), so it can't also be used for \(resolved). Give each client its own dispatcher.")
                }
                return
            }
            s.isSetUp = true
            s.url = resolved
            if optionIdleTimeout == nil {
                s.idleTimeoutMs = IdleTimer.timeoutMs(setup.idleTimeout)
            }
        }
    }

    public func dispatch(_ request: ArriCallRequest) -> any ArriDispatchedCall {
        guard let socket = socket() else {
            return ArriFailedCall(ArriClientError(code: .unimplemented, message: "The \(transport) transport needs a url. Pass one, or pass the dispatcher to a client that has a baseURL."))
        }
        let reqId = socket.allocateReqId()
        let call = WsCall(reqId: reqId, request: request, socket: socket)
        socket.track(reqId, call)
        call.sendOrFail(.invocation(ArriInvocationMessage(
            rpcName: request.rpcName,
            reqId: reqId,
            contentType: request.contentType,
            accept: request.accept,
            clientVersion: request.clientVersion,
            lastMsgId: request.lastMsgId,
            headers: request.headers,
            body: request.kind.hasInputStream ? nil : request.body
        )))
        if request.kind.hasInputStream {
            call.sendOrFail(.streamStart(ArriStreamStartMessage(reqId: reqId, contentType: request.contentType ?? arriDefaultContentType)))
        }
        return call
    }

    public func close() async {
        let sockets = state.withLock { Array($0.sockets.values) }
        for socket in sockets {
            for call in socket.activeCalls() {
                call.cancel(reason: "dispatcher closed")
            }
            socket.close()
        }
    }

    private func socket() -> WsSocket? {
        return state.withLock { s -> WsSocket? in
            if let current = s.current, current.isUsable { return current }
            guard let urlString = s.url, let url = URL(string: urlString) else { return nil }
            let socket = WsSocket(url: url, session: session, idleTimeoutMs: s.idleTimeoutMs) { [weak self] closed in
                self?.state.withLock { s in
                    s.sockets.removeValue(forKey: ObjectIdentifier(closed))
                    if s.current === closed { s.current = nil }
                }
            }
            s.sockets[ObjectIdentifier(socket)] = socket
            s.current = socket
            socket.open()
            return socket
        }
    }
}

/// One WebSocket and the calls on it
final class WsSocket: @unchecked Sendable {
    private struct State {
        var calls: [String: WsCall] = [:]
        var isGoingAway = false
        var isClosed = false
        var nextReqId = 1
        /// A connection-level ERROR that was the last message received. If the socket closes right
        /// after one, the server rejected the connection, and its calls fail with that error.
        var rejection: ArriClientError?
    }

    private let state = Locked(State())
    private let task: URLSessionWebSocketTask
    private let onClosed: @Sendable (WsSocket) -> Void
    private var watchdog: HeartbeatWatchdog!
    private var idleTimer: IdleTimer!

    init(url: URL, session: URLSession, idleTimeoutMs: Int?, onClosed: @escaping @Sendable (WsSocket) -> Void) {
        self.onClosed = onClosed
        self.task = session.webSocketTask(with: url, protocols: [arriWebSocketSubprotocol])
        // calls can carry large messages. Servers set their own limits.
        self.task.maximumMessageSize = Int(Int32.max)
        self.watchdog = HeartbeatWatchdog { [weak self] silentForMs in
            self?.close(code: .normalClosure, reason: "nothing received for \(silentForMs)ms, more than \(arriMissedHeartbeatsBeforeDead) heartbeat intervals")
        }
        self.idleTimer = IdleTimer(timeoutMs: idleTimeoutMs) { [weak self] idleForMs in
            guard let self = self else { return }
            if self.state.withLock({ $0.calls.isEmpty }) {
                self.close(code: .normalClosure, reason: "no calls for \(idleForMs)ms")
            }
        }
    }

    func open() {
        task.resume()
        receiveNext()
    }

    var isUsable: Bool {
        return state.withLock { !$0.isClosed && !$0.isGoingAway }
    }

    var isClosed: Bool {
        return state.withLock { $0.isClosed }
    }

    func allocateReqId() -> String {
        return state.withLock { s in
            let id = s.nextReqId
            s.nextReqId += 1
            return String(id)
        }
    }

    func activeCalls() -> [WsCall] {
        return state.withLock { Array($0.calls.values) }
    }

    /// A call has started on this socket
    func track(_ reqId: String, _ call: WsCall) {
        state.withLock { $0.calls[reqId] = call }
        idleTimer.stop()
    }

    /// Queues a message right away, so messages go out in the order this is called. `completion`
    /// gets `CONNECTION_ERROR` if it couldn't be sent.
    func enqueue(_ message: ArriMessage, completion: @escaping @Sendable (ArriClientError?) -> Void) {
        let data: Data
        do {
            data = try message.encode()
        } catch {
            completion(ArriClientError(code: .badRequest, message: "\(error)", cause: error))
            return
        }
        if isClosed {
            completion(ArriClientError(code: .connectionError, message: "WebSocket is closed"))
            return
        }
        task.send(.data(data)) { error in
            if let error = error {
                completion(ArriClientError(code: .connectionError, message: "could not send over the WebSocket: \(error.localizedDescription)", cause: error))
            } else {
                completion(nil)
            }
        }
    }

    func send(_ message: ArriMessage) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            enqueue(message) { error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// The call is over. Closes the socket if it's draining after a GOAWAY, and otherwise starts the
    /// idle timeout once no calls are left.
    func release(_ reqId: String) {
        let action = state.withLock { s -> Int in
            guard s.calls.removeValue(forKey: reqId) != nil, s.calls.isEmpty else { return 0 }
            return s.isGoingAway ? 1 : 2
        }
        switch action {
        case 1: close()
        case 2: idleTimer.start()
        default: break
        }
    }

    func close(code: URLSessionWebSocketTask.CloseCode = .normalClosure, reason: String = "client closed the connection") {
        if isClosed { return }
        task.cancel(with: code, reason: Data(reason.utf8.prefix(123)))
        handleClosed(ArriClientError(code: .connectionError, message: reason))
    }

    private func handleClosed(_ error: ArriClientError) {
        let calls = state.withLock { s -> [WsCall]? in
            if s.isClosed { return nil }
            s.isClosed = true
            let calls = Array(s.calls.values)
            s.calls.removeAll()
            return calls
        }
        guard let closedCalls = calls else { return }
        watchdog.stop()
        idleTimer.stop()
        for call in closedCalls {
            call.responses.fail(error)
        }
        onClosed(self)
    }

    private func receiveNext() {
        task.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .data(let data):
                    self.handleMessage(data)
                case .string(let text):
                    self.handleMessage(Data(text.utf8))
                @unknown default:
                    break
                }
                if !self.isClosed { self.receiveNext() }
            case .failure(let error):
                self.handleClosed(self.closedError(error))
            }
        }
    }

    /// Why the socket closed: the server's rejection, the handshake's status, or the close code
    private func closedError(_ error: Error) -> ArriClientError {
        if let rejection = state.withLock({ $0.rejection }) {
            return rejection
        }
        if let response = task.response as? HTTPURLResponse, response.statusCode != 101 {
            return ArriClientError(
                code: ArriClientError.codeFromHttpStatus(response.statusCode),
                message: "the WebSocket handshake failed with status \(response.statusCode)",
                httpStatus: response.statusCode,
                cause: error
            )
        }
        let closeCode = task.closeCode.rawValue
        let reason = task.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
        var data: JSON = ["closeCode": JSON(closeCode)]
        data["closeReason"] = JSON(reason)
        return ArriClientError(
            code: .connectionError,
            message: closeCode == 0
                ? "WebSocket closed: \(error.localizedDescription)"
                : "WebSocket closed (code \(closeCode))\(reason.isEmpty ? "" : ": \(reason)")",
            data: data,
            cause: error
        )
    }

    private func handleMessage(_ data: Data) {
        watchdog.touch()
        let parsed = ArriMessage.parseServerMessage(data)
        let message: ArriMessage
        switch parsed {
        case .failure(let error):
            // The server sent something unreadable. Its call (if we can tell) can't continue.
            if let reqId = error.reqId {
                finish(reqId, error: ArriClientError(code: .invalidResponse, message: error.message))
            }
            return
        case .success(let value):
            message = value
        }
        var rejection: ArriClientError?
        if case .error(let msg) = message, msg.reqId == nil {
            rejection = ArriClientError.fromBody(msg.body) ?? ArriClientError(code: .invalidResponse, message: "received an invalid ERROR message")
        }
        state.withLock { $0.rejection = rejection }
        route(message)
    }

    private func route(_ message: ArriMessage) {
        switch message {
        case .goAway:
            let isIdle = state.withLock { s -> Bool in
                s.isGoingAway = true
                return s.calls.isEmpty
            }
            if isIdle { close() }
        case .connectionStart(let interval):
            watchdog.start(intervalMs: interval)
        case .heartbeat:
            break
        case .error(let msg):
            // Without a req-id it's about the connection, not a call. If the socket closes next, it's
            // why (see `rejection`)
            guard let reqId = msg.reqId else { return }
            finish(reqId, error: ArriClientError.fromBody(msg.body) ?? ArriClientError(code: .invalidResponse, message: "received an invalid ERROR message"))
        case .ok(let msg):
            call(msg.reqId)?.responses.push(.ok(msg))
            finish(msg.reqId, error: nil)
        case .streamStart(let msg):
            call(msg.reqId)?.responses.push(.streamStart(msg))
        case .streamData(let msg):
            call(msg.reqId)?.responses.push(.streamData(msg))
        case .streamEnd(let msg):
            finish(msg.reqId, error: nil)
        case .invocation, .cancel:
            // parseServerMessage rejects these
            break
        }
    }

    private func call(_ reqId: String) -> WsCall? {
        return state.withLock { $0.calls[reqId] }
    }

    private func finish(_ reqId: String, error: ArriClientError?) {
        guard let call = call(reqId) else { return }
        if let error = error {
            call.responses.fail(error)
        } else {
            call.responses.finish()
        }
        release(reqId)
    }
}

final class WsCall: ArriDispatchedCall, @unchecked Sendable {
    let responses = ArriCallResponses()
    let reqId: String
    let request: ArriCallRequest
    private let socket: WsSocket
    private let isEnded = Locked(false)

    init(reqId: String, request: ArriCallRequest, socket: WsSocket) {
        self.reqId = reqId
        self.request = request
        self.socket = socket
    }

    /// Sends a message that starts the call, failing the call if it can't be sent
    func sendOrFail(_ message: ArriMessage) {
        let responses = self.responses
        socket.enqueue(message) { error in
            if let error = error { responses.fail(error) }
        }
    }

    func nextResponse() async throws -> ArriCallResponse? {
        return try await responses.next()
    }

    func send(_ body: Data) async throws {
        if isEnded.current { throw ArriClientError.sendAfterEnd() }
        try await sendInput(.streamData(ArriStreamDataMessage(reqId: reqId, body: body)))
    }

    func end() async throws {
        let wasEnded = isEnded.withLock { ended -> Bool in
            let was = ended
            ended = true
            return was
        }
        if wasEnded { return }
        try await sendInput(.streamEnd(ArriStreamEndMessage(reqId: reqId)))
    }

    private func sendInput(_ message: ArriMessage) async throws {
        if !request.kind.hasInputStream {
            throw ArriClientError(code: .badRequest, message: "\"\(request.rpcName)\" does not take a stream of inputs")
        }
        if !responses.isOpen { throw responses.callOverError() }
        do {
            try await socket.send(message)
        } catch let error as ArriClientError {
            responses.fail(error)
            throw error
        }
    }

    func cancel(reason: String?) {
        guard responses.fail(ArriClientError.cancelled(reason)) else { return }
        socket.release(reqId)
        if !socket.isClosed {
            socket.enqueue(.cancel(ArriCancelMessage(reqId: reqId, reason: reason))) { _ in }
        }
    }
}
