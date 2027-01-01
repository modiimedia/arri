import Foundation

/// The kinds of procedure. See "Overview" in the Arri RPC spec.
public enum ArriRpcKind: String, Sendable, CaseIterable {
    /// One input, one output
    case unary = "unary"
    /// One input, a stream of outputs
    case outStream = "out_stream"
    /// A stream of inputs, one output
    case inStream = "in_stream"
    /// A stream of inputs and a stream of outputs
    case duplexStream = "duplex_stream"

    public var hasInputStream: Bool { self == .inStream || self == .duplexStream }
    public var hasOutputStream: Bool { self == .outStream || self == .duplexStream }

    var descriptionForErrors: String {
        switch self {
        case .unary: return "a unary procedure"
        case .outStream: return "an output stream"
        case .inStream: return "an input stream"
        case .duplexStream: return "a bidirectional stream"
        }
    }
}

/// A timeout or limit that can be turned off. Options of this type are optional: leaving one out
/// (`nil`) means its default, which each option documents.
public enum ArriTimeout: Sendable, Equatable {
    case milliseconds(Int)
    /// No timeout
    case disabled

    /// The timeout in nanoseconds, or `nil` when it's disabled or not above zero
    var nanoseconds: UInt64? {
        switch self {
        case .milliseconds(let ms): return ms > 0 ? UInt64(ms) * 1_000_000 : nil
        case .disabled: return nil
        }
    }
}

/// One entry of the app definition's `transports`: a transport the server offers, with the settings
/// its adapter published (e.g. the WebSocket `path`).
public struct ArriTransportDefinition: @unchecked Sendable {
    /// Matches the server's transport adapter and the client's dispatcher (e.g. `http`, `ws`)
    public let name: String
    /// The whole entry, as the app definition has it
    public let entry: JSON
    /// The kinds the server serves over this transport. Kinds this client doesn't know are left out,
    /// and an entry without `supportedKinds` carries nothing.
    public let supportedKinds: [ArriRpcKind]

    public init(name: String, entry: JSON) {
        self.name = name
        self.entry = entry
        self.supportedKinds = (entry["supportedKinds"].array ?? []).compactMap { ArriRpcKind(rawValue: $0.string ?? "") }
    }

    /// Reads the entry from a JSON string, as generated clients store it
    public init(name: String, json: String) {
        self.init(name: name, entry: (try? JSON(data: Data(json.utf8))) ?? JSON())
    }

    /// A string setting of the entry, e.g. `string("prefix")` for HTTP
    public func string(_ key: String) -> String? {
        return entry[key].string
    }
}

/// What an ``ArriClientContext`` hands each of its dispatchers in ``ArriDispatcher/setup(_:)``
public struct ArriDispatcherSetup: Sendable {
    /// This transport's entry in the app definition's `transports`, or `nil` when the definition
    /// doesn't list it
    public let entry: ArriTransportDefinition?
    /// ``ArriClientConfig/baseURL``: where the server is
    public let baseURL: String?
    /// ``ArriClientConfig/idleTimeout``, for dispatchers that keep connections open. Use it when the
    /// dispatcher's own option is left out.
    public let idleTimeout: ArriTimeout?

    public init(entry: ArriTransportDefinition?, baseURL: String?, idleTimeout: ArriTimeout?) {
        self.entry = entry
        self.baseURL = baseURL
        self.idleTimeout = idleTimeout
    }
}

/// Everything a dispatcher needs to start a call. Bodies are bytes: dispatchers never encode or
/// decode.
public struct ArriCallRequest: Sendable {
    public var rpcName: String
    public var kind: ArriRpcKind
    /// HTTP: the procedure's path from the app definition, prefix included, relative to the base
    /// URL. When `nil` the HTTP dispatcher derives one from `rpcName`.
    public var httpPath: String?
    /// The INVOCATION body: the encoded input of a unary or output stream call. Calls with a stream
    /// input send their items with ``ArriDispatchedCall/send(_:)`` instead.
    public var body: Data?
    /// The content type of `body`, and of every input stream item. `nil` means `application/json`.
    public var contentType: String?
    /// The content type to receive. `nil` means `contentType`.
    public var accept: String?
    /// Custom headers. These are Arri headers, so they mean the same on every transport.
    public var headers: ArriHeaders
    public var clientVersion: String?
    /// The id of the last stream item received, to resume an output stream
    public var lastMsgId: String?

    public init(rpcName: String, kind: ArriRpcKind, httpPath: String? = nil, body: Data? = nil, contentType: String? = nil, accept: String? = nil, headers: ArriHeaders = ArriHeaders(), clientVersion: String? = nil, lastMsgId: String? = nil) {
        self.rpcName = rpcName
        self.kind = kind
        self.httpPath = httpPath
        self.body = body
        self.contentType = contentType
        self.accept = accept
        self.headers = headers
        self.clientVersion = clientVersion
        self.lastMsgId = lastMsgId
    }
}

/// The messages the server sends for one call, in order:
///
/// - unary and input stream calls: one `ok`
/// - output and bidirectional streams: `streamStart`, then any number of `streamData`
public enum ArriCallResponse: Sendable {
    case ok(ArriOkMessage)
    case streamStart(ArriStreamStartMessage)
    case streamData(ArriStreamDataMessage)
}

/// A call a dispatcher has started
public protocol ArriDispatchedCall: AnyObject, Sendable {
    /// The server's next message for the call. `nil` once the call is over: after `ok`, or after the
    /// server's `STREAM_END`. Throws an ``ArriClientError`` if the call fails (an `ERROR` from the
    /// server, a lost connection, a cancel). Only one task may read a call's responses.
    func nextResponse() async throws -> ArriCallResponse?
    /// Sends one input stream item. Returns once the transport has accepted it. Items are delivered in
    /// the order `send` is called.
    ///
    /// Throws an ``ArriClientError``. Once the call is over it throws the error the call failed with,
    /// or `STREAM_CLOSED` if the server finished it. After ``end()`` it throws `STREAM_CLOSED`.
    func send(_ body: Data) async throws
    /// Finishes the input stream. Does nothing if it was already ended. Once the call is over it
    /// throws like ``send(_:)``.
    func end() async throws
    /// Abandons the call. Reading its responses then throws `CANCELLED`. Does nothing once the call
    /// has ended.
    func cancel(reason: String?)
}

/// Carries calls over one transport. The client side of a server's transport adapter.
public protocol ArriDispatcher: AnyObject, Sendable {
    /// Matches the server's transport adapter name (e.g. `http`, `ws`)
    var transport: String { get }
    /// Called by each ``ArriClientContext`` the dispatcher is given to, when the context is created
    /// and before any call. Options passed to the dispatcher itself should win over these.
    ///
    /// Throw if the dispatcher can't work with what it's given (e.g. no address), so the mistake shows
    /// when the client is created rather than on the first call.
    func setup(_ setup: ArriDispatcherSetup) throws
    func dispatch(_ request: ArriCallRequest) -> any ArriDispatchedCall
    /// Cancels every call in progress and releases connections. The dispatcher can still be used
    /// afterwards; it reconnects on the next call.
    func close() async
}

/// The responses of one call: the dispatcher pushes them, and the call's reader reads them with
/// ``next()``. Dispatchers, including custom ones, can use it to implement
/// ``ArriDispatchedCall/nextResponse()``.
///
/// Once it's finished or failed, further pushes are ignored. Items pushed before then are still read
/// first.
public final class ArriCallResponses: @unchecked Sendable {
    private enum State {
        case open
        case finished
        case failed(ArriClientError)
    }

    private let lock = NSLock()
    private var items: [ArriCallResponse] = []
    private var head = 0
    private var state = State.open
    private var waiter: CheckedContinuation<ArriCallResponse?, Error>?

    public init() {}

    public var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        if case .open = state { return true }
        return false
    }

    /// The error it failed with, if it did
    public var failure: ArriClientError? {
        lock.lock()
        defer { lock.unlock() }
        if case .failed(let error) = state { return error }
        return nil
    }

    public func push(_ item: ArriCallResponse) {
        lock.lock()
        guard case .open = state else {
            lock.unlock()
            return
        }
        if let waiter = waiter {
            self.waiter = nil
            lock.unlock()
            waiter.resume(returning: item)
            return
        }
        items.append(item)
        lock.unlock()
    }

    /// The call is over
    public func finish() {
        settle(.finished)
    }

    /// The call failed. Returns whether this was the first time it finished or failed.
    @discardableResult
    public func fail(_ error: ArriClientError) -> Bool {
        return settle(.failed(error))
    }

    @discardableResult
    private func settle(_ newState: State) -> Bool {
        lock.lock()
        guard case .open = state else {
            lock.unlock()
            return false
        }
        state = newState
        let waiter = head == items.count ? self.waiter : nil
        if waiter != nil { self.waiter = nil }
        lock.unlock()
        if let waiter = waiter {
            switch newState {
            case .failed(let error): waiter.resume(throwing: error)
            default: waiter.resume(returning: nil)
            }
        }
        return true
    }

    /// The next response, or `nil` once finished. Throws the error it failed with.
    public func next() async throws -> ArriCallResponse? {
        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if head < items.count {
                let item = items[head]
                head += 1
                if head > 64 && head * 2 > items.count {
                    items.removeFirst(head)
                    head = 0
                }
                lock.unlock()
                continuation.resume(returning: item)
                return
            }
            switch state {
            case .finished:
                lock.unlock()
                continuation.resume(returning: nil)
            case .failed(let error):
                lock.unlock()
                continuation.resume(throwing: error)
            case .open:
                precondition(waiter == nil, "Only one task may read a call's responses")
                waiter = continuation
                lock.unlock()
            }
        }
    }

    /// What `send()` and `end()` throw once the call is over: the error it failed with, or
    /// `STREAM_CLOSED` if the server finished it
    public func callOverError() -> ArriClientError {
        return failure ?? ArriClientError.serverFinished()
    }
}

/// A call that failed before anything was sent, e.g. because no transport can carry it
public final class ArriFailedCall: ArriDispatchedCall {
    public let error: ArriClientError
    public init(_ error: ArriClientError) { self.error = error }
    public func nextResponse() async throws -> ArriCallResponse? { throw error }
    public func send(_ body: Data) async throws { throw error }
    public func end() async throws {}
    public func cancel(reason: String?) {}
}

/// A small lock-protected value
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    @discardableResult
    func withLock<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
    var current: Value { withLock { $0 } }
}

func trimTrailingSlashes(_ value: String) -> String {
    var result = Substring(value)
    while result.hasSuffix("/") { result = result.dropLast() }
    return String(result)
}
