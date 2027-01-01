import Foundation

/// The headers that map to fields of specific message types, in canonical order. They can't be used
/// as custom headers.
public let arriReservedHeaders: [String] = [
    "req-id",
    "content-type",
    "accept",
    "client-version",
    "msg-id",
    "last-msg-id",
    "heartbeat-interval",
    "reason",
]

/// Header keys starting with this prefix are reserved for transport bindings (e.g. the HTTP binding's
/// `arri-connection-id`). They can't be used as custom headers.
public let arriBindingHeaderPrefix = "arri-"

public func isArriReservedHeader(_ lowercaseKey: String) -> Bool {
    return arriReservedHeaders.contains(lowercaseKey)
}

public func isArriBindingHeader(_ lowercaseKey: String) -> Bool {
    return lowercaseKey.hasPrefix(arriBindingHeaderPrefix)
}

/// Whether `key` is one or more HTTP token characters
public func isValidArriHeaderKey(_ key: String) -> Bool {
    if key.isEmpty { return false }
    for byte in key.utf8 where !isTokenByte(byte) {
        return false
    }
    return true
}

/// Whether `value` only contains printable ASCII characters (0x20-0x7E) and tabs
public func isValidArriHeaderValue(_ value: String) -> Bool {
    for byte in value.utf8 where !isValidHeadLineByte(byte) {
        return false
    }
    return true
}

/// Removes leading and trailing spaces and tabs
public func trimArriHeaderValue(_ value: String) -> String {
    let bytes = Array(value.utf8)
    var start = 0
    var end = bytes.count
    while start < end && (bytes[start] == 0x20 || bytes[start] == 0x09) { start += 1 }
    while end > start && (bytes[end - 1] == 0x20 || bytes[end - 1] == 0x09) { end -= 1 }
    if start == 0 && end == bytes.count { return value }
    return String(decoding: bytes[start..<end], as: UTF8.self)
}

func isTokenByte(_ b: UInt8) -> Bool {
    switch b {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
        return true
    case UInt8(ascii: "!"), UInt8(ascii: "#"), UInt8(ascii: "$"), UInt8(ascii: "%"), UInt8(ascii: "&"),
        UInt8(ascii: "'"), UInt8(ascii: "*"), UInt8(ascii: "+"), UInt8(ascii: "."), UInt8(ascii: "^"),
        UInt8(ascii: "_"), UInt8(ascii: "`"), UInt8(ascii: "|"), UInt8(ascii: "~"), UInt8(ascii: "-"):
        return true
    default:
        return false
    }
}

func isValidHeadLineByte(_ b: UInt8) -> Bool {
    return b == 0x09 || (b >= 0x20 && b <= 0x7e)
}

/// Thrown when a header key or value breaks Arri's header rules
public struct ArriHeaderError: Error, Sendable, CustomStringConvertible {
    public let key: String
    public let message: String
    public var description: String { message }
}

/// The custom headers of a message.
///
/// - Keys are case-insensitive and stored lowercase. They must be HTTP token characters.
/// - Reserved keys (`req-id`, `content-type`, ...) and keys starting with `arri-` can't be used.
/// - Values have leading and trailing spaces and tabs removed, and may only contain printable ASCII
///   characters and tabs.
///
/// Headers keep the order they were added in, which is the order they're encoded in.
public struct ArriHeaders: Sendable, Equatable, Sequence {
    private var entries: [(key: String, value: String)] = []

    public init() {}

    /// Sets each pair in order. Throws on the first invalid one.
    public init(_ pairs: [(String, String)]) throws {
        for (key, value) in pairs {
            try self.set(key, value)
        }
    }

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }

    public func get(_ key: String) -> String? {
        let lower = key.lowercased()
        return entries.first(where: { $0.key == lower })?.value
    }

    public func has(_ key: String) -> Bool {
        return get(key) != nil
    }

    /// Sets a header, replacing any existing value
    public mutating func set(_ key: String, _ value: String) throws {
        let (k, v) = try ArriHeaders.validate(key, value)
        if let index = entries.firstIndex(where: { $0.key == k }) {
            entries[index].value = v
            return
        }
        entries.append((k, v))
    }

    /// Adds a value to a header. An existing value is joined with the new one by ", ".
    public mutating func append(_ key: String, _ value: String) throws {
        let (k, v) = try ArriHeaders.validate(key, value)
        if let index = entries.firstIndex(where: { $0.key == k }) {
            entries[index].value += ", \(v)"
            return
        }
        entries.append((k, v))
    }

    public mutating func remove(_ key: String) {
        let lower = key.lowercased()
        entries.removeAll(where: { $0.key == lower })
    }

    /// Every header as a lowercase key and its value, in order
    public func makeIterator() -> IndexingIterator<[(key: String, value: String)]> {
        return entries.makeIterator()
    }

    public static func == (lhs: ArriHeaders, rhs: ArriHeaders) -> Bool {
        return lhs.entries.elementsEqual(rhs.entries, by: { $0.key == $1.key && $0.value == $1.value })
    }

    /// Adds a header the caller already validated and normalized, and that isn't present yet
    mutating func appendValidated(_ lowercaseKey: String, _ value: String) {
        entries.append((lowercaseKey, value))
    }

    static func validate(_ key: String, _ value: String) throws -> (String, String) {
        if !isValidArriHeaderKey(key) {
            throw ArriHeaderError(key: key, message: "Invalid header key \"\(key)\". Header keys must be HTTP token characters.")
        }
        let lower = key.lowercased()
        if isArriReservedHeader(lower) {
            throw ArriHeaderError(key: key, message: "\"\(lower)\" is a reserved header and can't be used as a custom header.")
        }
        if isArriBindingHeader(lower) {
            throw ArriHeaderError(key: key, message: "Headers starting with \"\(arriBindingHeaderPrefix)\" are reserved for transport bindings. \"\(lower)\" can't be used as a custom header.")
        }
        let trimmed = trimArriHeaderValue(value)
        if !isValidArriHeaderValue(trimmed) {
            throw ArriHeaderError(key: key, message: "Invalid value for header \"\(lower)\". Header values may only contain printable ASCII characters and tabs.")
        }
        return (lower, trimmed)
    }
}
