import Foundation

/// Settings shared by every call a client makes
public struct ArriClientConfig: Sendable {
    /// The server's origin (e.g. `https://api.example.com`), plus any path a proxy in front of the
    /// server adds. Paths from the app definition are relative to it.
    public var baseURL: String?
    /// The transport every call uses unless it says otherwise: `http`, `ws`, or the name of one of
    /// `dispatchers`. Calls fail rather than switch to another transport if this one can't carry
    /// them.
    ///
    /// Leave it `nil` to let the app definition decide: each call uses the first of the server's
    /// transports, in the order it lists them, that this client can use and that carries the call's
    /// kind.
    public var transport: String?
    /// Computes the headers sent with every call. It runs again for each call (and each reconnect of
    /// an output stream), so it can return a fresh access token. If it throws, the call fails: with
    /// that error if it's an ``ArriClientError``, or else with `CONNECTION_ERROR` caused by it (so
    /// output streams retry it).
    public var headers: (@Sendable () async throws -> [String: String])?
    /// How long the built-in transports keep a connection open with no calls in progress: the
    /// WebSocket, and the HTTP logical connection that input and bidirectional streams use. The next
    /// call opens a new one. Defaults to 60 seconds. `.disabled` keeps connections open until
    /// ``ArriClientContext/close()``. Output streams count as calls in progress.
    public var idleTimeout: ArriTimeout?
    /// Dispatchers for transports other than the built-in ones, or built-in ones configured your way
    /// (e.g. `HttpDispatcher(httpClient: myClient)`, `WsDispatcher(url: ...)`). One with the same
    /// `transport` name as a built-in one replaces it. The built-in `http` and `ws` dispatchers are
    /// otherwise created when first needed, if the app definition lists them.
    public var dispatchers: [any ArriDispatcher]
    /// Called with every error a call fails with, before the call reports it. Not called for
    /// `CANCELLED`, which only comes from this client (the call or its task was cancelled, or the
    /// client closed), or for a lost connection an output stream reconnects after.
    public var onError: (@Sendable (ArriClientError) -> Void)?
    /// Reconnect output streams that lose their connection (`CONNECTION_ERROR`) or that the server
    /// can't continue for now (`UNAVAILABLE`). The stream is called again with the id of the last
    /// item received, and `headers` runs again. Input and bidirectional streams never reconnect.
    public var autoReconnect: Bool
    /// Fail unary calls and input streams that haven't finished in time with `TIMEOUT`, cancelling
    /// them. A call's own `timeout` overrides it. Output and bidirectional streams have no timeout.
    /// Defaults to no timeout.
    public var timeout: ArriTimeout?

    public init(
        baseURL: String? = nil,
        transport: String? = nil,
        headers: (@Sendable () async throws -> [String: String])? = nil,
        idleTimeout: ArriTimeout? = nil,
        dispatchers: [any ArriDispatcher] = [],
        onError: (@Sendable (ArriClientError) -> Void)? = nil,
        autoReconnect: Bool = true,
        timeout: ArriTimeout? = nil
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.headers = headers
        self.idleTimeout = idleTimeout
        self.dispatchers = dispatchers
        self.onError = onError
        self.autoReconnect = autoReconnect
        self.timeout = timeout
    }
}

/// Options for unary calls and input streams
public struct ArriCallOptions: Sendable {
    /// Merged over the client's headers
    public var headers: [String: String]
    /// Overrides the client's transport for this call
    public var transport: String?
    /// Overrides the client's `timeout`. `.disabled` turns the client's timeout off for this call. For
    /// an input stream the time runs until its result arrives.
    public var timeout: ArriTimeout?

    public init(headers: [String: String] = [:], transport: String? = nil, timeout: ArriTimeout? = nil) {
        self.headers = headers
        self.transport = transport
        self.timeout = timeout
    }
}

/// Options for output streams
public struct ArriOutStreamOptions: Sendable {
    /// Merged over the client's headers
    public var headers: [String: String]
    /// Overrides the client's transport for this call
    public var transport: String?
    /// Resume a stream after this item
    public var lastMsgId: String?
    /// Overrides the client's `autoReconnect` for this stream
    public var autoReconnect: Bool?
    /// The server started the stream. Called again each time the stream reconnects.
    public var onOpen: (@Sendable () -> Void)?

    public init(headers: [String: String] = [:], transport: String? = nil, lastMsgId: String? = nil, autoReconnect: Bool? = nil, onOpen: (@Sendable () -> Void)? = nil) {
        self.headers = headers
        self.transport = transport
        self.lastMsgId = lastMsgId
        self.autoReconnect = autoReconnect
        self.onOpen = onOpen
    }
}

/// Options for bidirectional streams
public struct ArriDuplexStreamOptions: Sendable {
    /// Merged over the client's headers
    public var headers: [String: String]
    /// Overrides the client's transport for this call
    public var transport: String?
    /// The server started the stream
    public var onOpen: (@Sendable () -> Void)?

    public init(headers: [String: String] = [:], transport: String? = nil, onOpen: (@Sendable () -> Void)? = nil) {
        self.headers = headers
        self.transport = transport
        self.onOpen = onOpen
    }
}

/// Which procedure a call is for
public struct ArriProcedure: Sendable {
    /// The procedure's full name, as the server knows it (e.g. `users.getUser`)
    public let rpcName: String
    /// HTTP: the procedure's path from the app definition
    public let httpPath: String?

    public init(rpcName: String, httpPath: String? = nil) {
        self.rpcName = rpcName
        self.httpPath = httpPath
    }
}

/// Holds what a generated client and its services share: configuration and connections. Calls are
/// made through it.
public final class ArriClientContext: @unchecked Sendable {
    public let config: ArriClientConfig
    public let clientVersion: String?
    /// The app definition's `transports`, in the server's order of preference
    public let transports: [ArriTransportDefinition]
    private let dispatchers: Locked<[String: any ArriDispatcher]>

    /// - Parameters:
    ///   - transports: The app definition's `transports`. They decide which transport each call uses
    ///     by default (see ``ArriClientConfig/transport``), and dispatchers read their entries in
    ///     ``ArriDispatcher/setup(_:)``. Only the built-in transports listed here are used: a call on
    ///     one the server doesn't list fails without connecting. Dispatchers passed in
    ///     `config.dispatchers` are always used.
    ///
    /// Throws an ``ArriClientSetupError`` if one of `config.dispatchers` can't be set up (e.g. it has
    /// no address), or if calls that don't name a transport couldn't use any.
    public init(config: ArriClientConfig, clientVersion: String?, transports: [ArriTransportDefinition]) throws {
        self.config = config
        self.clientVersion = clientVersion
        self.transports = transports
        var byName: [String: any ArriDispatcher] = [:]
        for dispatcher in config.dispatchers {
            byName[dispatcher.transport] = dispatcher
        }
        self.dispatchers = Locked(byName)
        for dispatcher in byName.values {
            try dispatcher.setup(dispatcherSetup(dispatcher.transport))
        }
        // Calls that don't name a transport need one. Without it no call could work, so fail here
        // rather than on every call
        guard let defaultTransport = config.transport ?? transports.map(\.name).first(where: canUse) else {
            throw ArriClientSetupError(noUsableTransport())
        }
        if let missing = missingDispatcher(defaultTransport) {
            throw ArriClientSetupError(missing)
        }
    }

    private func entry(_ transport: String) -> ArriTransportDefinition? {
        return transports.first(where: { $0.name == transport })
    }

    private func dispatcherSetup(_ transport: String) -> ArriDispatcherSetup {
        return ArriDispatcherSetup(entry: entry(transport), baseURL: config.baseURL, idleTimeout: config.idleTimeout)
    }

    /// The transport a call of `kind` uses: see ``ArriClientConfig/transport``. Throws if no transport
    /// can carry it.
    public func chooseTransport(_ kind: ArriRpcKind, rpcName: String, requested: String? = nil) throws -> String {
        if let explicit = requested ?? config.transport {
            if !carries(explicit, kind) {
                throw unsupportedKind(rpcName, explicit, kind)
            }
            return explicit
        }
        let usable = transports.map(\.name).filter(canUse)
        if let chosen = usable.first(where: { carries($0, kind) }) {
            return chosen
        }
        guard let first = usable.first else {
            throw ArriClientError(code: .unimplemented, message: noUsableTransport())
        }
        throw unsupportedKind(rpcName, first, kind)
    }

    /// The dispatcher for a transport, created when first needed. Defaults to the transport calls use
    /// when they don't say.
    public func dispatcher(_ transport: String? = nil) throws -> any ArriDispatcher {
        let name: String
        if let transport = transport ?? config.transport {
            name = transport
        } else {
            guard let first = transports.map(\.name).first(where: canUse) else {
                throw ArriClientError(code: .unimplemented, message: noUsableTransport())
            }
            name = first
        }
        if let existing = dispatchers.withLock({ $0[name] }) { return existing }
        if let missing = missingDispatcher(name) {
            throw ArriClientError(code: .unimplemented, message: missing)
        }
        let created: any ArriDispatcher = name == "http" ? HttpDispatcher() : WsDispatcher()
        try created.setup(dispatcherSetup(name))
        return dispatchers.withLock { d in
            if let existing = d[name] { return existing }
            d[name] = created
            return created
        }
    }

    /// Whether the server serves `kind` over `transport`, as far as the definition says. Transports it
    /// doesn't list aren't restricted here: ``dispatcher(_:)`` decides whether they can be used.
    private func carries(_ transport: String, _ kind: ArriRpcKind) -> Bool {
        guard let entry = entry(transport) else { return true }
        return entry.supportedKinds.contains(kind)
    }

    /// Why this client has no dispatcher for `transport` and can't create one, if it can't
    private func missingDispatcher(_ transport: String) -> String? {
        if dispatchers.withLock({ $0[transport] }) != nil { return nil }
        if transport != "http" && transport != "ws" {
            return "No dispatcher for transport \"\(transport)\". Pass one in the dispatchers option."
        }
        if entry(transport) == nil {
            let offered = transports.map { "\"\($0.name)\"" }
            return "The server doesn't offer the \"\(transport)\" transport. Its app definition lists \(offered.isEmpty ? "none" : offered.joined(separator: ", "))."
        }
        if config.baseURL == nil {
            return "The \"\(transport)\" transport needs a baseURL. Set baseURL, or pass a dispatcher for it in the dispatchers option."
        }
        return nil
    }

    /// Whether this client has, or can create, a dispatcher for `transport`
    private func canUse(_ transport: String) -> Bool {
        if dispatchers.withLock({ $0[transport] }) != nil { return true }
        if transport == "http" || transport == "ws" { return config.baseURL != nil }
        return false
    }

    private func unsupportedKind(_ rpcName: String, _ transport: String, _ kind: ArriRpcKind) -> ArriClientError {
        let available = transports.map(\.name).filter { carries($0, kind) }
        let quoted = available.map { "\"\($0)\"" }
        let alternatives: String
        switch quoted.count {
        case 0: alternatives = "None of the server's transports carry it."
        case 1, 2: alternatives = "It's available over \(quoted.joined(separator: " and "))."
        default: alternatives = "It's available over \(quoted.dropLast().joined(separator: ", ")) and \(quoted.last!)."
        }
        let data: JSON = [
            "transport": JSON(transport),
            "kind": JSON(kind.rawValue),
            "availableTransports": JSON(available.map { JSON($0) }),
        ]
        return ArriClientError(
            code: .unimplemented,
            message: "\"\(rpcName)\" is \(kind.descriptionForErrors), which the server doesn't serve over \"\(transport)\". \(alternatives)",
            data: data
        )
    }

    private func noUsableTransport() -> String {
        let offered = transports.map { "\"\($0.name)\"" }
        return offered.isEmpty
            ? "The server's app definition lists no transports"
            : "This client can't use any of the server's transports (\(offered.joined(separator: ", "))). Set baseURL, or pass a dispatcher for one of them in the dispatchers option."
    }

    /// Cancels every call in progress and closes connections. The client can still be used afterwards.
    public func close() async {
        let all = dispatchers.withLock { Array($0.values) }
        await withTaskGroup(of: Void.self) { group in
            for dispatcher in all {
                group.addTask { await dispatcher.close() }
            }
        }
    }

    // MARK: calls

    public func unary<TIn: ArriClientModel, TOut: ArriClientModel>(
        _ procedure: ArriProcedure,
        input: TIn,
        options: ArriCallOptions = ArriCallOptions()
    ) async throws -> TOut {
        let call = dispatch(.unary, procedure, headers: options.headers, transport: options.transport, lastMsgId: nil, body: encode(input))
        do {
            let body = try await withTaskCancellationHandler {
                try await withTimeout(options.timeout ?? config.timeout, call: call) {
                    try await readResult(of: call)
                }
            } onCancel: {
                call.cancel(reason: "the task was cancelled")
            }
            return TOut(JSONData: body ?? Data())
        } catch {
            let clientError = ArriClientError.from(error)
            if clientError.code != .cancelled { config.onError?(clientError) }
            throw clientError
        }
    }

    public func outStream<TIn: ArriClientModel, TOut: ArriClientModel>(
        _ procedure: ArriProcedure,
        input: TIn,
        options: ArriOutStreamOptions = ArriOutStreamOptions()
    ) -> ArriOutputStream<TOut> {
        let body = encode(input)
        let reader = StreamReader<TOut>(
            rpcName: procedure.rpcName,
            autoReconnect: options.autoReconnect ?? config.autoReconnect,
            onOpen: options.onOpen,
            onError: config.onError,
            start: { [self] lastMsgId in
                self.dispatch(.outStream, procedure, headers: options.headers, transport: options.transport, lastMsgId: lastMsgId ?? options.lastMsgId, body: body)
            }
        )
        return ArriOutputStream(reader: reader)
    }

    public func inStream<TIn: ArriClientModel, TOut: ArriClientModel>(
        _ procedure: ArriProcedure,
        options: ArriCallOptions = ArriCallOptions()
    ) -> ArriInputStreamCall<TIn, TOut> {
        let call = dispatch(.inStream, procedure, headers: options.headers, transport: options.transport, lastMsgId: nil, body: nil)
        return ArriInputStreamCall(call: call, timeout: options.timeout ?? config.timeout, onError: config.onError)
    }

    public func duplexStream<TIn: ArriClientModel, TOut: ArriClientModel>(
        _ procedure: ArriProcedure,
        options: ArriDuplexStreamOptions = ArriDuplexStreamOptions()
    ) -> ArriDuplexStreamCall<TIn, TOut> {
        let call = dispatch(.duplexStream, procedure, headers: options.headers, transport: options.transport, lastMsgId: nil, body: nil)
        let reader = StreamReader<TOut>(
            rpcName: procedure.rpcName,
            autoReconnect: false,
            onOpen: options.onOpen,
            onError: config.onError,
            start: { _ in call }
        )
        return ArriDuplexStreamCall(call: call, reader: reader)
    }

    /// Resolves the headers, then dispatches the call. Returns right away: the call is started in
    /// the background.
    private func dispatch(
        _ kind: ArriRpcKind,
        _ procedure: ArriProcedure,
        headers callHeaders: [String: String],
        transport: String?,
        lastMsgId: String?,
        body: Data?
    ) -> any ArriDispatchedCall {
        let dispatcher: any ArriDispatcher
        do {
            dispatcher = try self.dispatcher(chooseTransport(kind, rpcName: procedure.rpcName, requested: transport))
        } catch {
            // fails like any other call, whichever kind it is
            return ArriFailedCall(ArriClientError.from(error))
        }
        let headersFn = config.headers
        let clientVersion = self.clientVersion
        return DeferredCall {
            var headers = ArriHeaders()
            // anything but an ArriClientError becomes CONNECTION_ERROR
            let clientHeaders: [String: String]
            do {
                clientHeaders = try await headersFn?() ?? [:]
            } catch is CancellationError {
                throw ArriClientError.cancelled("the task was cancelled")
            } catch {
                throw ArriClientError.from(error)
            }
            do {
                for (key, value) in clientHeaders { try headers.set(key, value) }
                for (key, value) in callHeaders { try headers.set(key, value) }
            } catch {
                throw ArriClientError(code: .badRequest, message: "\(error)", cause: error)
            }
            return dispatcher.dispatch(ArriCallRequest(
                rpcName: procedure.rpcName,
                kind: kind,
                httpPath: procedure.httpPath,
                body: body,
                headers: headers,
                clientVersion: (clientVersion?.isEmpty ?? true) ? nil : clientVersion,
                lastMsgId: lastMsgId
            ))
        }
    }
}

func encode<T: ArriClientModel>(_ input: T) -> Data? {
    // models without fields (EmptyArriModel) encode to "", which means no body
    let json = input.toJSONString()
    return json.isEmpty ? nil : Data(json.utf8)
}

/// Reads a unary or input stream call's `OK`
private func readResult(of call: any ArriDispatchedCall) async throws -> Data? {
    while let response = try await call.nextResponse() {
        if case .ok(let msg) = response { return msg.body }
    }
    throw ArriClientError(code: .invalidResponse, message: "the call ended without a result")
}

/// Throws `TIMEOUT` and cancels `call` if `operation` hasn't finished in time
private func withTimeout(
    _ timeout: ArriTimeout?,
    call: any ArriDispatchedCall,
    onTimeout: (@Sendable (ArriClientError) -> Void)? = nil,
    _ operation: @escaping @Sendable () async throws -> Data?
) async throws -> Data? {
    guard let timeout = timeout, let ns = timeout.nanoseconds, case .milliseconds(let ms) = timeout else {
        return try await operation()
    }
    enum Outcome: Sendable {
        case finished(Data?)
        case timedOut
    }
    return try await withThrowingTaskGroup(of: Outcome.self) { group in
        group.addTask { .finished(try await operation()) }
        group.addTask {
            try await Task.sleep(nanoseconds: ns)
            return .timedOut
        }
        switch try await group.next()! {
        case .finished(let body):
            group.cancelAll()
            return body
        case .timedOut:
            let error = ArriClientError(code: .timeout, message: "the call did not finish within \(ms)ms")
            onTimeout?(error)
            call.cancel(reason: "timed out after \(ms)ms")
            group.cancelAll()
            throw error
        }
    }
}

/// A call that is still resolving its headers before it's dispatched
final class DeferredCall: ArriDispatchedCall, @unchecked Sendable {
    private struct State {
        var started: (any ArriDispatchedCall)?
        var cancelReason: String??
    }

    private let state = Locked(State())
    private var ready: Task<any ArriDispatchedCall, Error>!

    init(_ start: @escaping @Sendable () async throws -> any ArriDispatchedCall) {
        ready = Task { [state] in
            let call = try await start()
            let cancelReason = state.withLock { s -> String?? in
                s.started = call
                return s.cancelReason
            }
            if let reason = cancelReason { call.cancel(reason: reason) }
            return call
        }
    }

    private func started() async throws -> any ArriDispatchedCall {
        do {
            return try await ready.value
        } catch {
            throw ArriClientError.from(error)
        }
    }

    func nextResponse() async throws -> ArriCallResponse? {
        return try await started().nextResponse()
    }

    func send(_ body: Data) async throws {
        try await started().send(body)
    }

    func end() async throws {
        try await started().end()
    }

    func cancel(reason: String?) {
        let started = state.withLock { s -> (any ArriDispatchedCall)? in
            if s.started == nil && s.cancelReason == nil { s.cancelReason = .some(reason) }
            return s.started
        }
        started?.cancel(reason: reason)
    }
}

/// Errors an output stream reconnects after
private let reconnectErrorCodes: Set<ArriErrorCode> = [.connectionError, .unavailable]
private let reconnectInitialDelayMs = 100.0
private let reconnectMaxDelayMs = 5_000.0

/// How long to wait before reconnect attempt `attempt` (1 for the first). Doubles each time, with
/// jitter so clients that lost the same server don't all come back at once.
func reconnectDelayMs(_ attempt: Int) -> Double {
    let delay = min(reconnectInitialDelayMs * pow(2, Double(attempt - 1)), reconnectMaxDelayMs)
    return delay / 2 + Double.random(in: 0...1) * delay / 2
}

/// Reads a stream's outputs, reconnecting when allowed
final class StreamReader<TOut: ArriClientModel>: @unchecked Sendable {
    private struct State {
        var call: any ArriDispatchedCall
        var lastMsgId: String?
        var isCancelledLocally = false
        var isFinished = false
        var isIterating = false
        var failedAttempts = 0
        /// The wait before a reconnect, which `cancel` ends early
        var waiting: Task<Void, Never>?
    }

    let rpcName: String
    private let autoReconnect: Bool
    private let onOpen: (@Sendable () -> Void)?
    private let onError: (@Sendable (ArriClientError) -> Void)?
    private let start: @Sendable (_ lastMsgId: String?) -> any ArriDispatchedCall
    private let state: Locked<State>

    init(
        rpcName: String,
        autoReconnect: Bool,
        onOpen: (@Sendable () -> Void)?,
        onError: (@Sendable (ArriClientError) -> Void)?,
        start: @escaping @Sendable (_ lastMsgId: String?) -> any ArriDispatchedCall
    ) {
        self.rpcName = rpcName
        self.autoReconnect = autoReconnect
        self.onOpen = onOpen
        self.onError = onError
        self.start = start
        self.state = Locked(State(call: start(nil)))
    }

    var lastMsgId: String? { state.withLock { $0.lastMsgId } }

    func claimIteration() {
        let wasIterating = state.withLock { s -> Bool in
            let was = s.isIterating
            s.isIterating = true
            return was
        }
        precondition(!wasIterating, "An Arri stream can only be iterated once")
    }

    func cancel(reason: String?) {
        let (call, waiting) = state.withLock { s -> ((any ArriDispatchedCall)?, Task<Void, Never>?) in
            if s.isFinished { return (nil, nil) }
            s.isCancelledLocally = true
            return (s.call, s.waiting)
        }
        call?.cancel(reason: reason)
        waiting?.cancel()
    }

    /// Called when the consumer stops iterating early (e.g. `break`)
    func stoppedReading() {
        if state.withLock({ !$0.isFinished }) {
            cancel(reason: "stopped reading the stream")
        }
    }

    func next() async throws -> TOut? {
        return try await withTaskCancellationHandler {
            try await read()
        } onCancel: {
            self.cancel(reason: "the task was cancelled")
        }
    }

    private func finish() {
        state.withLock { $0.isFinished = true }
    }

    private func read() async throws -> TOut? {
        while true {
            let (call, isFinished) = state.withLock { ($0.call, $0.isFinished) }
            if isFinished { return nil }
            do {
                guard let response = try await call.nextResponse() else {
                    finish()
                    return nil
                }
                switch response {
                case .streamStart:
                    state.withLock { $0.failedAttempts = 0 }
                    onOpen?()
                case .streamData(let msg):
                    if let msgId = msg.msgId {
                        state.withLock { $0.lastMsgId = msgId }
                    }
                    return TOut(JSONData: msg.body ?? Data())
                case .ok:
                    break
                }
            } catch {
                let clientError = ArriClientError.from(error)
                if state.withLock({ $0.isCancelledLocally }) {
                    finish()
                    return nil
                }
                if !autoReconnect || !reconnectErrorCodes.contains(clientError.code) {
                    finish()
                    call.cancel(reason: clientError.message)
                    if clientError.code != .cancelled { onError?(clientError) }
                    throw clientError
                }
                let attempt = state.withLock { s -> Int in
                    s.failedAttempts += 1
                    return s.failedAttempts
                }
                let delayNs = UInt64(reconnectDelayMs(attempt) * 1_000_000)
                let waiting = Task { _ = try? await Task.sleep(nanoseconds: delayNs) }
                let cancelledDuringWait = state.withLock { s -> Bool in
                    s.waiting = waiting
                    return s.isCancelledLocally
                }
                if cancelledDuringWait { waiting.cancel() }
                await waiting.value
                let next = state.withLock { s -> Bool in
                    s.waiting = nil
                    return !s.isCancelledLocally
                }
                if !next {
                    finish()
                    return nil
                }
                let lastMsgId = self.lastMsgId
                let newCall = start(lastMsgId)
                state.withLock { $0.call = newCall }
            }
        }
    }
}

/// Stops the stream when the last copy of an iterator goes away before the stream is over
private final class IterationGuard: @unchecked Sendable {
    let onDeinit: () -> Void
    init(onDeinit: @escaping () -> Void) { self.onDeinit = onDeinit }
    deinit { onDeinit() }
}

/// A stream of outputs. Iterate it with `for try await`. It can be iterated once.
///
/// Breaking out of the loop, cancelling the task that iterates it, or calling ``cancel()`` cancels the
/// call, and ends the stream quietly (iteration returns `nil` rather than throwing). Any other
/// failure throws an ``ArriClientError``.
public final class ArriOutputStream<TOut: ArriClientModel>: AsyncSequence, @unchecked Sendable {
    public typealias Element = TOut
    let reader: StreamReader<TOut>

    init(reader: StreamReader<TOut>) {
        self.reader = reader
    }

    /// The id of the last item received. Pass it as `lastMsgId` to resume.
    public var lastMsgId: String? { reader.lastMsgId }

    public func cancel(reason: String? = nil) {
        reader.cancel(reason: reason)
    }

    public struct AsyncIterator: AsyncIteratorProtocol {
        let reader: StreamReader<TOut>
        let guardToken: AnyObject

        public mutating func next() async throws -> TOut? {
            return try await reader.next()
        }
    }

    public func makeAsyncIterator() -> AsyncIterator {
        reader.claimIteration()
        let reader = self.reader
        return AsyncIterator(reader: reader, guardToken: IterationGuard { reader.stoppedReading() })
    }
}

/// A call with a stream of inputs and one output
public final class ArriInputStreamCall<TIn: ArriClientModel, TOut: ArriClientModel>: @unchecked Sendable {
    private let call: any ArriDispatchedCall
    private let resultTask: Task<TOut, Error>
    private let resultIsSettled = Locked(false)
    /// The dispatcher only knows the call was cancelled. send() throws TIMEOUT, like the result.
    private let timeoutError = Locked<ArriClientError?>(nil)

    init(call: any ArriDispatchedCall, timeout: ArriTimeout?, onError: (@Sendable (ArriClientError) -> Void)?) {
        self.call = call
        let timeoutError = self.timeoutError
        let resultIsSettled = self.resultIsSettled
        resultTask = Task {
            defer { resultIsSettled.withLock { $0 = true } }
            do {
                let body = try await withTimeout(timeout, call: call, onTimeout: { error in timeoutError.withLock { $0 = error } }) {
                    try await readResult(of: call)
                }
                return TOut(JSONData: body ?? Data())
            } catch {
                let clientError = ArriClientError.from(error)
                if clientError.code != .cancelled { onError?(clientError) }
                throw clientError
            }
        }
    }

    /// Sends one item. Returns once it has been handed to the transport.
    public func send(_ item: TIn) async throws {
        do {
            try await withTaskCancellationHandler {
                try await call.send(encode(item) ?? Data())
            } onCancel: {
                call.cancel(reason: "the task was cancelled")
            }
        } catch {
            throw timeoutError.current ?? ArriClientError.from(error)
        }
    }

    /// Sends every item of `items`, in order. Doesn't end the input: call ``end()`` after.
    public func send<Items: AsyncSequence>(contentsOf items: Items) async throws where Items.Element == TIn {
        for try await item in items {
            try await send(item)
        }
    }

    /// Finishes the input and waits for the output
    public func end() async throws -> TOut {
        do {
            try await call.end()
        } catch {
            // If the server already responded (e.g. it stopped reading early), that response is the
            // answer
            if resultIsSettled.current { return try await self.result }
            throw timeoutError.current ?? ArriClientError.from(error)
        }
        return try await self.result
    }

    /// The output. The server may respond before the input is finished.
    public var result: TOut {
        get async throws {
            let resultTask = self.resultTask
            let call = self.call
            return try await withTaskCancellationHandler {
                try await resultTask.value
            } onCancel: {
                call.cancel(reason: "the task was cancelled")
            }
        }
    }

    public func cancel(reason: String? = nil) {
        call.cancel(reason: reason)
    }
}

/// A call with a stream of inputs and a stream of outputs. Iterate it for the outputs, like an
/// ``ArriOutputStream``.
public final class ArriDuplexStreamCall<TIn: ArriClientModel, TOut: ArriClientModel>: AsyncSequence, @unchecked Sendable {
    public typealias Element = TOut
    private let call: any ArriDispatchedCall
    private let reader: StreamReader<TOut>

    init(call: any ArriDispatchedCall, reader: StreamReader<TOut>) {
        self.call = call
        self.reader = reader
    }

    public var lastMsgId: String? { reader.lastMsgId }

    /// Sends one item. Returns once it has been handed to the transport.
    public func send(_ item: TIn) async throws {
        let call = self.call
        try await withTaskCancellationHandler {
            try await call.send(encode(item) ?? Data())
        } onCancel: {
            call.cancel(reason: "the task was cancelled")
        }
    }

    /// Sends every item of `items`, in order. Doesn't end the input: call ``end()`` after.
    public func send<Items: AsyncSequence>(contentsOf items: Items) async throws where Items.Element == TIn {
        for try await item in items {
            try await send(item)
        }
    }

    /// Finishes the input. Outputs may keep arriving.
    public func end() async throws {
        try await call.end()
    }

    public func cancel(reason: String? = nil) {
        reader.cancel(reason: reason)
    }

    public func makeAsyncIterator() -> ArriOutputStream<TOut>.AsyncIterator {
        reader.claimIteration()
        let reader = self.reader
        return ArriOutputStream<TOut>.AsyncIterator(reader: reader, guardToken: IterationGuard { reader.stoppedReading() })
    }
}
