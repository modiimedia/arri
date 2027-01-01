import Foundation

/// The version of the wire protocol. Only the major version is sent over the wire.
public let arriProtocolVersion = "0"
/// The start of the first line of every message
public let arriProtocolPrefix = "ARRIRPC/\(arriProtocolVersion)"
/// The content type of any message that doesn't say otherwise
public let arriDefaultContentType = "application/json"
/// The longest a request id may be
public let arriMaxReqIdLength = 128

public enum ArriMessageType: String, Sendable, CaseIterable {
    case invocation = "INVOCATION"
    case ok = "OK"
    case error = "ERROR"
    case streamStart = "STREAM_START"
    case streamData = "STREAM_DATA"
    case streamEnd = "STREAM_END"
    case cancel = "CANCEL"
    case connectionStart = "CONNECTION_START"
    case heartbeat = "HEARTBEAT"
    case goAway = "GOAWAY"

    /// The message types clients send
    public static let clientTypes: [ArriMessageType] = [.invocation, .streamStart, .streamData, .streamEnd, .cancel]
    /// The message types servers send
    public static let serverTypes: [ArriMessageType] = [.ok, .error, .streamStart, .streamData, .streamEnd, .connectionStart, .heartbeat, .goAway]
}

/// Starts a call. (Client → Server) When the procedure's input is a stream it has no body.
public struct ArriInvocationMessage: Sendable, Equatable {
    public var rpcName: String
    public var reqId: String
    /// The content type of `body`. `nil` means `application/json`.
    public var contentType: String?
    /// The content type the client wants to receive. `nil` means `contentType`.
    public var accept: String?
    public var clientVersion: String?
    /// The id of the last stream item the client received, to resume an output stream
    public var lastMsgId: String?
    public var headers: ArriHeaders
    public var body: Data?
    public init(rpcName: String, reqId: String, contentType: String? = nil, accept: String? = nil, clientVersion: String? = nil, lastMsgId: String? = nil, headers: ArriHeaders = ArriHeaders(), body: Data? = nil) {
        self.rpcName = rpcName
        self.reqId = reqId
        self.contentType = contentType
        self.accept = accept
        self.clientVersion = clientVersion
        self.lastMsgId = lastMsgId
        self.headers = headers
        self.body = body
    }
}

/// The result of a call whose output isn't a stream. (Server → Client)
public struct ArriOkMessage: Sendable, Equatable {
    public var reqId: String
    public var contentType: String?
    public var headers: ArriHeaders
    public var body: Data?
    public init(reqId: String, contentType: String? = nil, headers: ArriHeaders = ArriHeaders(), body: Data? = nil) {
        self.reqId = reqId
        self.contentType = contentType
        self.headers = headers
        self.body = body
    }
}

/// The call failed. Without a `reqId` it's a connection-level error. (Server → Client)
public struct ArriErrorMessage: Sendable, Equatable {
    public var reqId: String?
    public var contentType: String?
    public var headers: ArriHeaders
    public var body: Data?
    public init(reqId: String? = nil, contentType: String? = nil, headers: ArriHeaders = ArriHeaders(), body: Data? = nil) {
        self.reqId = reqId
        self.contentType = contentType
        self.headers = headers
        self.body = body
    }
}

/// Starts a stream and declares the content type of its items. (Both directions)
public struct ArriStreamStartMessage: Sendable, Equatable {
    public var reqId: String
    public var contentType: String?
    public var headers: ArriHeaders
    public init(reqId: String, contentType: String? = nil, headers: ArriHeaders = ArriHeaders()) {
        self.reqId = reqId
        self.contentType = contentType
        self.headers = headers
    }
}

/// A single stream item. (Both directions)
public struct ArriStreamDataMessage: Sendable, Equatable {
    public var reqId: String
    public var msgId: String?
    public var body: Data?
    public init(reqId: String, msgId: String? = nil, body: Data? = nil) {
        self.reqId = reqId
        self.msgId = msgId
        self.body = body
    }
}

/// From the client: it's done sending input. From the server: the call is complete.
public struct ArriStreamEndMessage: Sendable, Equatable {
    public var reqId: String
    public var reason: String?
    public init(reqId: String, reason: String? = nil) {
        self.reqId = reqId
        self.reason = reason
    }
}

/// The client is abandoning the call. (Client → Server)
public struct ArriCancelMessage: Sendable, Equatable {
    public var reqId: String
    public var reason: String?
    public init(reqId: String, reason: String? = nil) {
        self.reqId = reqId
        self.reason = reason
    }
}

/// An Arri message. See "Message Types" in the Arri RPC spec.
public enum ArriMessage: Sendable, Equatable {
    case invocation(ArriInvocationMessage)
    case ok(ArriOkMessage)
    case error(ArriErrorMessage)
    case streamStart(ArriStreamStartMessage)
    case streamData(ArriStreamDataMessage)
    case streamEnd(ArriStreamEndMessage)
    case cancel(ArriCancelMessage)
    /// Sent once when a connection opens. `heartbeatIntervalMs` is `nil` if the server doesn't send heartbeats.
    case connectionStart(heartbeatIntervalMs: UInt64?)
    case heartbeat(heartbeatIntervalMs: UInt64?)
    /// The server is going away. Start new calls on a new connection.
    case goAway(reason: String?)

    public var type: ArriMessageType {
        switch self {
        case .invocation: return .invocation
        case .ok: return .ok
        case .error: return .error
        case .streamStart: return .streamStart
        case .streamData: return .streamData
        case .streamEnd: return .streamEnd
        case .cancel: return .cancel
        case .connectionStart: return .connectionStart
        case .heartbeat: return .heartbeat
        case .goAway: return .goAway
        }
    }

    /// `nil` for connection-level messages
    public var reqId: String? {
        switch self {
        case .invocation(let m): return m.reqId
        case .ok(let m): return m.reqId
        case .error(let m): return m.reqId
        case .streamStart(let m): return m.reqId
        case .streamData(let m): return m.reqId
        case .streamEnd(let m): return m.reqId
        case .cancel(let m): return m.reqId
        case .connectionStart, .heartbeat, .goAway: return nil
        }
    }
}

/// Whether `value` is 1-128 visible ASCII characters
public func isValidArriReqId(_ value: String) -> Bool {
    return value.utf8.count <= arriMaxReqIdLength && isVisibleAscii(value)
}

/// Whether `value` is non-empty visible ASCII
public func isValidArriRpcName(_ value: String) -> Bool {
    return isVisibleAscii(value)
}

private func isVisibleAscii(_ value: String) -> Bool {
    if value.isEmpty { return false }
    for b in value.utf8 where b < 0x21 || b > 0x7e {
        return false
    }
    return true
}

/// Thrown when a message can't be encoded because its rpc name or a reserved header is invalid
public struct ArriMessageEncodingError: Error, Sendable, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

/// A message that failed to parse
public struct ArriMessageParseError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String
    /// The message's `req-id`, when it could still be found, so its call can be failed instead of
    /// left hanging
    public let reqId: String?
    public var description: String { message }
}

extension ArriMessage {
    /// Encodes the message in the canonical Arri message format
    public func encode() throws -> Data {
        var out = [UInt8]()
        out.reserveCapacity(128)
        out.append(contentsOf: arriProtocolPrefix.utf8)
        out.append(0x20)
        out.append(contentsOf: type.rawValue.utf8)
        if case .invocation(let m) = self {
            if !isValidArriRpcName(m.rpcName) {
                throw ArriMessageEncodingError(message: "Invalid rpc name \"\(m.rpcName)\". Rpc names must be non-empty visible ASCII characters.")
            }
            out.append(0x20)
            out.append(contentsOf: m.rpcName.utf8)
        }
        out.append(0x0a)
        func header(_ key: String, _ value: String?) throws {
            guard let raw = value, !raw.isEmpty else { return }
            let value = trimArriHeaderValue(raw)
            if key == "req-id" && !isValidArriReqId(value) {
                throw ArriMessageEncodingError(message: "Invalid req-id \"\(value)\". Request ids must be 1-\(arriMaxReqIdLength) visible ASCII characters.")
            }
            if !isValidArriHeaderValue(value) {
                throw ArriMessageEncodingError(message: "Invalid value for header \"\(key)\". Header values may only contain printable ASCII characters and tabs.")
            }
            out.append(contentsOf: key.utf8)
            out.append(0x3a)
            out.append(0x20)
            out.append(contentsOf: value.utf8)
            out.append(0x0a)
        }
        func custom(_ headers: ArriHeaders) {
            for (key, value) in headers {
                out.append(contentsOf: key.utf8)
                out.append(0x3a)
                out.append(0x20)
                out.append(contentsOf: value.utf8)
                out.append(0x0a)
            }
        }
        func requireReqId(_ reqId: String) throws {
            if reqId.isEmpty {
                throw ArriMessageEncodingError(message: "\(type.rawValue) messages require a req-id.")
            }
        }
        var body: Data?
        switch self {
        case .invocation(let m):
            try requireReqId(m.reqId)
            try header("req-id", m.reqId)
            try header("content-type", m.contentType)
            try header("accept", m.accept)
            try header("client-version", m.clientVersion)
            try header("last-msg-id", m.lastMsgId)
            custom(m.headers)
            body = m.body
        case .ok(let m):
            try requireReqId(m.reqId)
            try header("req-id", m.reqId)
            try header("content-type", m.contentType)
            custom(m.headers)
            body = m.body
        case .error(let m):
            try header("req-id", m.reqId)
            try header("content-type", m.contentType)
            custom(m.headers)
            body = m.body
        case .streamStart(let m):
            try requireReqId(m.reqId)
            try header("req-id", m.reqId)
            try header("content-type", m.contentType)
            custom(m.headers)
        case .streamData(let m):
            try requireReqId(m.reqId)
            try header("req-id", m.reqId)
            try header("msg-id", m.msgId)
            body = m.body
        case .streamEnd(let m):
            try requireReqId(m.reqId)
            try header("req-id", m.reqId)
            try header("reason", m.reason)
        case .cancel(let m):
            try requireReqId(m.reqId)
            try header("req-id", m.reqId)
            try header("reason", m.reason)
        case .connectionStart(let interval), .heartbeat(let interval):
            try header("heartbeat-interval", interval.map { String($0) })
        case .goAway(let reason):
            try header("reason", reason)
        }
        out.append(0x0a)
        var data = Data(out)
        if let body = body { data.append(body) }
        return data
    }

    /// Parses a message in the Arri message format. Reserved headers that don't apply to the message
    /// type are ignored, and so are custom headers on message types that don't have them.
    public static func parse(_ input: Data) -> Result<ArriMessage, ArriMessageParseError> {
        return input.withUnsafeBytes { raw in
            parseBytes(raw.bindMemory(to: UInt8.self), input: input)
        }
    }

    /// Parses a message a server sent. Fails for message types only clients send.
    public static func parseServerMessage(_ input: Data) -> Result<ArriMessage, ArriMessageParseError> {
        return parse(input).flatMap { msg in
            if ArriMessageType.serverTypes.contains(msg.type) { return .success(msg) }
            return .failure(ArriMessageParseError(message: "\(msg.type.rawValue) cannot be sent by a server.", reqId: msg.reqId))
        }
    }

    /// Parses a message a client sent. Fails for message types only servers send.
    public static func parseClientMessage(_ input: Data) -> Result<ArriMessage, ArriMessageParseError> {
        return parse(input).flatMap { msg in
            if ArriMessageType.clientTypes.contains(msg.type) { return .success(msg) }
            return .failure(ArriMessageParseError(message: "\(msg.type.rawValue) cannot be sent by a client.", reqId: msg.reqId))
        }
    }
}

private func parseBytes(_ bytes: UnsafeBufferPointer<UInt8>, input: Data) -> Result<ArriMessage, ArriMessageParseError> {
    let count = bytes.count
    var headEnd = -1
    if count >= 2 {
        var i = 0
        while i < count - 1 {
            if bytes[i] == 0x0a && bytes[i + 1] == 0x0a {
                headEnd = i
                break
            }
            i += 1
        }
    }
    if headEnd < 0 {
        return .failure(ArriMessageParseError(message: "Invalid message. Missing empty line after headers.", reqId: recoverReqId(bytes, upTo: count)))
    }
    for i in 0..<headEnd {
        let b = bytes[i]
        if b != 0x0a && !isValidHeadLineByte(b) {
            return .failure(ArriMessageParseError(message: "Invalid message. Head contains a non-ASCII or control character at byte \(i).", reqId: recoverReqId(bytes, upTo: headEnd)))
        }
    }
    // the head is ASCII, so this is lossless
    let head = String(decoding: UnsafeBufferPointer(rebasing: bytes[0..<headEnd]), as: UTF8.self)
    var body: Data?
    let bodyStart = headEnd + 2
    if count > bodyStart {
        body = input.subdata(in: (input.startIndex + bodyStart)..<(input.startIndex + count))
    }
    var lines = head.split(separator: "\n", omittingEmptySubsequences: false)
    let firstLine = lines.isEmpty ? "" : String(lines.removeFirst())

    var reserved = [String: String]()
    var custom = ArriHeaders()
    var headerError: String?
    for line in lines {
        guard let sep = line.firstIndex(of: ":"), sep != line.startIndex else {
            if headerError == nil { headerError = "Invalid header line \"\(line)\"." }
            continue
        }
        let rawKey = String(line[line.startIndex..<sep])
        if !isValidArriHeaderKey(rawKey) {
            if headerError == nil { headerError = "Invalid header key \"\(rawKey)\"." }
            continue
        }
        let key = rawKey.lowercased()
        let value = trimArriHeaderValue(String(line[line.index(after: sep)...]))
        if isArriReservedHeader(key) {
            if reserved[key] != nil {
                if headerError == nil { headerError = "Duplicate header \"\(key)\"." }
            } else {
                reserved[key] = value
            }
        } else if !isArriBindingHeader(key) {
            if custom.has(key) {
                if headerError == nil { headerError = "Duplicate header \"\(key)\"." }
            } else {
                custom.appendValidated(key, value)
            }
        }
    }

    var reqId: String?
    if let value = reserved["req-id"] {
        if !isValidArriReqId(value) {
            return .failure(ArriMessageParseError(message: "Invalid req-id \"\(value)\". Request ids must be 1-\(arriMaxReqIdLength) visible ASCII characters.", reqId: nil))
        }
        reqId = value
    }
    func fail(_ message: String) -> Result<ArriMessage, ArriMessageParseError> {
        return .failure(ArriMessageParseError(message: message, reqId: reqId))
    }
    if let headerError = headerError { return fail(headerError) }

    let parts = firstLine.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    let prefix = parts.first ?? ""
    if !prefix.hasPrefix("ARRIRPC/") {
        return fail("Invalid message. Expected first line to start with \"ARRIRPC/\".")
    }
    if prefix != arriProtocolPrefix {
        return fail("Unsupported protocol version \"\(prefix.dropFirst("ARRIRPC/".count))\". Expected \"\(arriProtocolVersion)\".")
    }
    let rawType = parts.count > 1 ? parts[1] : ""
    guard let msgType = ArriMessageType(rawValue: rawType) else {
        return fail("Unsupported message type \"\(rawType)\".")
    }
    var rpcName = ""
    if msgType == .invocation {
        if parts.count != 3 || parts[2].isEmpty {
            return fail("Invalid INVOCATION message. Expected exactly one rpc name.")
        }
        rpcName = parts[2]
    } else if parts.count != 2 {
        return fail("Invalid \(msgType.rawValue) message. Unexpected content in first line.")
    }

    var interval: UInt64?
    if let raw = reserved["heartbeat-interval"] {
        guard !raw.isEmpty, raw.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let value = UInt64(raw) else {
            return fail("Invalid heartbeat-interval \"\(raw)\". Expected a non-negative integer.")
        }
        interval = value
    }
    func opt(_ key: String) -> String? {
        guard let value = reserved[key], !value.isEmpty else { return nil }
        return value
    }

    switch msgType {
    case .error:
        return .success(.error(ArriErrorMessage(reqId: reqId, contentType: opt("content-type"), headers: custom, body: body)))
    case .connectionStart:
        return .success(.connectionStart(heartbeatIntervalMs: interval))
    case .heartbeat:
        return .success(.heartbeat(heartbeatIntervalMs: interval))
    case .goAway:
        return .success(.goAway(reason: opt("reason")))
    default:
        break
    }
    guard let id = reqId else {
        return fail("\(msgType.rawValue) messages require a req-id.")
    }
    switch msgType {
    case .invocation:
        return .success(.invocation(ArriInvocationMessage(
            rpcName: rpcName,
            reqId: id,
            contentType: opt("content-type"),
            accept: opt("accept"),
            clientVersion: opt("client-version"),
            lastMsgId: opt("last-msg-id"),
            headers: custom,
            body: body
        )))
    case .ok:
        return .success(.ok(ArriOkMessage(reqId: id, contentType: opt("content-type"), headers: custom, body: body)))
    case .streamStart:
        return .success(.streamStart(ArriStreamStartMessage(reqId: id, contentType: opt("content-type"), headers: custom)))
    case .streamData:
        return .success(.streamData(ArriStreamDataMessage(reqId: id, msgId: opt("msg-id"), body: body)))
    case .streamEnd:
        return .success(.streamEnd(ArriStreamEndMessage(reqId: id, reason: opt("reason"))))
    case .cancel:
        return .success(.cancel(ArriCancelMessage(reqId: id, reason: opt("reason"))))
    default:
        return fail("Unsupported message type \"\(rawType)\".")
    }
}

/// Looks for a valid `req-id` line, so a message that fails to parse can still be reported for the
/// right call
private func recoverReqId(_ bytes: UnsafeBufferPointer<UInt8>, upTo end: Int) -> String? {
    let prefix = Array("req-id:".utf8)
    var lineStart = 0
    while lineStart < end {
        var lineEnd = lineStart
        while lineEnd < end && bytes[lineEnd] != 0x0a { lineEnd += 1 }
        let length = lineEnd - lineStart
        if length > prefix.count {
            var matches = true
            for j in 0..<prefix.count {
                var b = bytes[lineStart + j]
                if b >= 0x41 && b <= 0x5a { b += 0x20 }
                if b != prefix[j] { matches = false; break }
            }
            if matches {
                var valid = true
                for j in lineStart..<lineEnd where !isValidHeadLineByte(bytes[j]) {
                    valid = false
                    break
                }
                if valid {
                    let value = trimArriHeaderValue(String(decoding: UnsafeBufferPointer(rebasing: bytes[(lineStart + prefix.count)..<lineEnd]), as: UTF8.self))
                    return isValidArriReqId(value) ? value : nil
                }
            }
        }
        lineStart = lineEnd + 1
    }
    return nil
}
