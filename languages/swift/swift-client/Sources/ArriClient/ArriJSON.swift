import Foundation

/// A JSON value.
///
/// Match on it to see what's inside, or use the accessors (`string`, `int32`, `object`…), which
/// return `nil` when the value is something else.
///
/// Looking up a key or an index returns `nil` when it isn't there, so a missing key and a key
/// set to `null` stay different:
///
/// ```swift
/// let json = try JSON(parsing: #"{"name":null}"#)
/// json["name"]          // .null
/// json["age"]           // nil
/// json["name"]?.string  // nil
/// ```
public enum JSON: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(JSONNumber)
    case string(String)
    case array([JSON])
    case object(JSONObject)
}

// MARK: - Creating values

extension JSON {
    public init(_ value: Bool) {
        self = .bool(value)
    }

    public init(_ value: String) {
        self = .string(value)
    }

    public init<T: BinaryInteger>(_ value: T) {
        self = .number(JSONNumber(value))
    }

    /// NaN and infinity can't be written as JSON, so they become `null`
    public init(_ value: Double) {
        if let number = JSONNumber(value) {
            self = .number(number)
        } else {
            self = .null
        }
    }

    /// NaN and infinity can't be written as JSON, so they become `null`
    public init(_ value: Float) {
        if let number = JSONNumber(value) {
            self = .number(number)
        } else {
            self = .null
        }
    }

    public init(_ values: [JSON]) {
        self = .array(values)
    }

    public init(_ object: JSONObject) {
        self = .object(object)
    }

    /// Parses UTF-8 JSON. Throws a `JSONParseError` if it isn't valid JSON.
    public init(data: Data) throws {
        self = try data.withUnsafeBytes { raw in
            try JSONParser.parse(raw.bindMemory(to: UInt8.self))
        }
    }

    /// Parses JSON text. Throws a `JSONParseError` if it isn't valid JSON.
    public init(parsing text: String) throws {
        var text = text
        self = try text.withUTF8 { try JSONParser.parse($0) }
    }
}

// MARK: - Reading values

extension JSON {
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var number: JSONNumber? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var array: [JSON]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var object: JSONObject? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var double: Double? { number?.double }
    public var float: Float? { number?.float }
    /// `nil` unless the value is a number that an `Int` can hold exactly. The same goes for the other integer accessors.
    public var int: Int? { number?.exactly(Int.self) }
    public var int8: Int8? { number?.exactly(Int8.self) }
    public var int16: Int16? { number?.exactly(Int16.self) }
    public var int32: Int32? { number?.exactly(Int32.self) }
    public var int64: Int64? { number?.exactly(Int64.self) }
    public var uint: UInt? { number?.exactly(UInt.self) }
    public var uint8: UInt8? { number?.exactly(UInt8.self) }
    public var uint16: UInt16? { number?.exactly(UInt16.self) }
    public var uint32: UInt32? { number?.exactly(UInt32.self) }
    public var uint64: UInt64? { number?.exactly(UInt64.self) }

    /// The value at `key`, or `nil` if this isn't an object or the key isn't there
    public subscript(key: String) -> JSON? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    /// The element at `index`, or `nil` if this isn't an array or the index is out of range
    public subscript(index: Int) -> JSON? {
        if case .array(let array) = self, array.indices.contains(index) { return array[index] }
        return nil
    }
}

// MARK: - Numbers

/// A JSON number, kept as it was written so that no digits are lost.
///
/// Two numbers are equal when they're written the same way, so `1` and `1.0` are different numbers.
public struct JSONNumber: Sendable, Hashable, CustomStringConvertible {
    /// The number as JSON text
    public let text: String

    init(unchecked text: String) {
        self.text = text
    }

    public init<T: BinaryInteger>(_ value: T) {
        self.text = String(value)
    }

    /// `nil` for NaN and infinity, which JSON can't represent
    public init?(_ value: Double) {
        guard value.isFinite else { return nil }
        self.text = value.description
    }

    /// `nil` for NaN and infinity, which JSON can't represent
    public init?(_ value: Float) {
        guard value.isFinite else { return nil }
        self.text = value.description
    }

    /// `nil` if `text` isn't a JSON number
    public init?(text: String) {
        var text = text
        let isNumber = text.withUTF8 { bytes in
            var parser = JSONParser(bytes)
            guard (try? parser.parseNumber()) != nil else { return false }
            return parser.index == bytes.count
        }
        guard isNumber else { return nil }
        self.text = text
    }

    public var description: String { text }

    public var double: Double? { Double(text) }
    public var float: Float? { Float(text) }

    /// The number as `T`, or `nil` if `T` can't hold it exactly
    public func exactly<T: FixedWidthInteger>(_ type: T.Type) -> T? {
        if let value = T(text) { return value }
        guard let value = Double(text) else { return nil }
        return T(exactly: value)
    }
}

// MARK: - Objects

/// A JSON object. Keys keep the order they were added in (for parsed JSON, the order in the text).
///
/// Setting a key that's already there replaces its value and keeps its place. Two objects are
/// equal when they have the same keys and values, in any order.
public struct JSONObject: Sendable, Hashable, Sequence {
    public typealias Element = (key: String, value: JSON)

    private var entries: [Element] = []
    /// Positions of the keys, once there are enough of them that scanning is slower than hashing
    private var positions: [String: Int]?
    private static let indexedCount = 8

    public init() {}

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }
    public var keys: [String] { entries.map(\.key) }
    public var values: [JSON] { entries.map(\.value) }

    /// The value at `key`. Setting `nil` removes the key.
    public subscript(key: String) -> JSON? {
        get {
            guard let position = position(of: key) else { return nil }
            return entries[position].value
        }
        set {
            if let position = position(of: key) {
                if let newValue {
                    entries[position].value = newValue
                } else {
                    entries.remove(at: position)
                    reindex()
                }
                return
            }
            guard let newValue else { return }
            entries.append((key: key, value: newValue))
            if positions != nil {
                positions![key] = entries.count - 1
            } else if entries.count > Self.indexedCount {
                reindex()
            }
        }
    }

    public func makeIterator() -> IndexingIterator<[Element]> {
        entries.makeIterator()
    }

    private func position(of key: String) -> Int? {
        if let positions { return positions[key] }
        for position in entries.indices where entries[position].key == key {
            return position
        }
        return nil
    }

    private mutating func reindex() {
        guard entries.count > Self.indexedCount else {
            positions = nil
            return
        }
        var positions = [String: Int](minimumCapacity: entries.count)
        for (position, entry) in entries.enumerated() {
            positions[entry.key] = position
        }
        self.positions = positions
    }

    public static func == (lhs: JSONObject, rhs: JSONObject) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (key, value) in lhs where rhs[key] != value {
            return false
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        // order doesn't count for equality, so it can't count here either
        var entriesHash = 0
        for (key, value) in entries {
            var entryHasher = Hasher()
            entryHasher.combine(key)
            entryHasher.combine(value)
            entriesHash = entriesHash &+ entryHasher.finalize()
        }
        hasher.combine(entries.count)
        hasher.combine(entriesHash)
    }
}

extension JSONObject: ExpressibleByDictionaryLiteral {
    public typealias Key = String
    public typealias Value = JSON

    public init(dictionaryLiteral elements: (String, JSON)...) {
        for (key, value) in elements {
            self[key] = value
        }
    }
}

// MARK: - Writing

extension JSON: CustomStringConvertible {
    /// The value as compact JSON text
    public func toJSONString() -> String {
        var output = ""
        write(to: &output)
        return output
    }

    public var description: String { toJSONString() }

    private func write(to output: inout String) {
        switch self {
        case .null:
            output += "null"
        case .bool(let value):
            output += value ? "true" : "false"
        case .number(let value):
            output += value.text
        case .string(let value):
            writeJSONString(value, to: &output)
        case .array(let values):
            output += "["
            for (position, value) in values.enumerated() {
                if position > 0 { output += "," }
                value.write(to: &output)
            }
            output += "]"
        case .object(let object):
            output += "{"
            var isFirst = true
            for (key, value) in object {
                if !isFirst { output += "," }
                isFirst = false
                writeJSONString(key, to: &output)
                output += ":"
                value.write(to: &output)
            }
            output += "}"
        }
    }
}

/// Writes `value` as a quoted JSON string, escaping quotes, backslashes and control characters
func writeJSONString(_ value: String, to output: inout String) {
    output += "\""
    let utf8 = value.utf8
    var runStart = utf8.startIndex
    var position = runStart
    while position != utf8.endIndex {
        let byte = utf8[position]
        // everything escaped is ASCII, so `position` is always on a character boundary here
        if byte == 0x22 || byte == 0x5C || byte < 0x20 {
            output += value[runStart..<position]
            switch byte {
            case 0x22: output += "\\\""
            case 0x5C: output += "\\\\"
            case 0x0A: output += "\\n"
            case 0x0D: output += "\\r"
            case 0x09: output += "\\t"
            case 0x08: output += "\\b"
            case 0x0C: output += "\\f"
            default:
                output += "\\u00"
                output.unicodeScalars.append(hexDigit(byte >> 4))
                output.unicodeScalars.append(hexDigit(byte & 0x0F))
            }
            position = utf8.index(after: position)
            runStart = position
        } else {
            position = utf8.index(after: position)
        }
    }
    output += value[runStart..<utf8.endIndex]
    output += "\""
}

private func hexDigit(_ value: UInt8) -> Unicode.Scalar {
    Unicode.Scalar(value < 10 ? 0x30 + value : 0x57 + value)
}

// MARK: - Parsing

/// Why some text isn't valid JSON
public struct JSONParseError: Error, CustomStringConvertible, Equatable {
    public let message: String
    /// Where in the UTF-8 input the problem is
    public let offset: Int

    public var description: String { "\(message) at byte \(offset)" }
}

struct JSONParser {
    private let bytes: UnsafeBufferPointer<UInt8>
    private(set) var index = 0
    private var depth = 0
    /// Deeper input throws instead of running out of stack
    static let maxDepth = 512

    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    static func parse(_ bytes: UnsafeBufferPointer<UInt8>) throws -> JSON {
        var parser = JSONParser(bytes)
        // a byte order mark isn't JSON, but some tools write one
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            parser.index = 3
        }
        parser.skipWhitespace()
        let value = try parser.parseValue()
        parser.skipWhitespace()
        guard parser.index == bytes.count else {
            throw parser.error("Unexpected text after the JSON value")
        }
        return value
    }

    private func error(_ message: String) -> JSONParseError {
        JSONParseError(message: message, offset: index)
    }

    private mutating func skipWhitespace() {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x0A, 0x0D, 0x09: index += 1
            default: return
            }
        }
    }

    private mutating func parseValue() throws -> JSON {
        guard index < bytes.count else { throw error("Unexpected end of input") }
        switch bytes[index] {
        case 0x7B: return try parseObject()
        case 0x5B: return try parseArray()
        case 0x22: return .string(try parseString())
        case 0x74:
            try parseLiteral("true")
            return .bool(true)
        case 0x66:
            try parseLiteral("false")
            return .bool(false)
        case 0x6E:
            try parseLiteral("null")
            return .null
        case 0x2D, 0x30...0x39:
            return .number(try parseNumber())
        default:
            throw error("Unexpected character")
        }
    }

    private mutating func parseLiteral(_ literal: StaticString) throws {
        let count = literal.utf8CodeUnitCount
        guard bytes.count - index >= count else { throw error("Unexpected end of input") }
        let start = literal.utf8Start
        for offset in 0..<count where bytes[index + offset] != start[offset] {
            index += offset
            throw error("Unexpected character")
        }
        index += count
    }

    private mutating func enter() throws {
        depth += 1
        guard depth <= Self.maxDepth else {
            throw error("JSON is nested more than \(Self.maxDepth) levels deep")
        }
    }

    private mutating func parseObject() throws -> JSON {
        try enter()
        index += 1
        var object = JSONObject()
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x7D {
            index += 1
            depth -= 1
            return .object(object)
        }
        while true {
            guard index < bytes.count else { throw error("Unexpected end of input") }
            guard bytes[index] == 0x22 else { throw error("Expected a key") }
            let key = try parseString()
            skipWhitespace()
            guard index < bytes.count, bytes[index] == 0x3A else { throw error("Expected \":\"") }
            index += 1
            skipWhitespace()
            object[key] = try parseValue()
            skipWhitespace()
            guard index < bytes.count else { throw error("Unexpected end of input") }
            switch bytes[index] {
            case 0x2C:
                index += 1
                skipWhitespace()
            case 0x7D:
                index += 1
                depth -= 1
                return .object(object)
            default:
                throw error("Expected \",\" or \"}\"")
            }
        }
    }

    private mutating func parseArray() throws -> JSON {
        try enter()
        index += 1
        var values: [JSON] = []
        skipWhitespace()
        if index < bytes.count, bytes[index] == 0x5D {
            index += 1
            depth -= 1
            return .array(values)
        }
        while true {
            values.append(try parseValue())
            skipWhitespace()
            guard index < bytes.count else { throw error("Unexpected end of input") }
            switch bytes[index] {
            case 0x2C:
                index += 1
                skipWhitespace()
            case 0x5D:
                index += 1
                depth -= 1
                return .array(values)
            default:
                throw error("Expected \",\" or \"]\"")
            }
        }
    }

    mutating func parseNumber() throws -> JSONNumber {
        let start = index
        if index < bytes.count, bytes[index] == 0x2D { index += 1 }
        guard index < bytes.count else { throw error("Unexpected end of input") }
        if bytes[index] == 0x30 {
            index += 1
        } else if isDigit(bytes[index]) {
            skipDigits()
        } else {
            throw error("Expected a digit")
        }
        if index < bytes.count, bytes[index] == 0x2E {
            index += 1
            guard index < bytes.count, isDigit(bytes[index]) else { throw error("Expected a digit") }
            skipDigits()
        }
        if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
            index += 1
            if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
            guard index < bytes.count, isDigit(bytes[index]) else { throw error("Expected a digit") }
            skipDigits()
        }
        return JSONNumber(unchecked: String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<index]), as: UTF8.self))
    }

    private func isDigit(_ byte: UInt8) -> Bool {
        byte >= 0x30 && byte <= 0x39
    }

    private mutating func skipDigits() {
        while index < bytes.count, isDigit(bytes[index]) { index += 1 }
    }

    /// Reads a string, starting at its opening quote
    private mutating func parseString() throws -> String {
        index += 1
        let start = index
        var highBits: UInt8 = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x22 {
                let raw = UnsafeBufferPointer(rebasing: bytes[start..<index])
                if highBits >= 0x80, !isValidUTF8(raw) {
                    throw JSONParseError(message: "Invalid UTF-8", offset: start)
                }
                index += 1
                return String(decoding: raw, as: UTF8.self)
            }
            if byte == 0x5C {
                return try parseEscapedString(start: start)
            }
            if byte < 0x20 {
                throw error("Unescaped control character in string")
            }
            highBits |= byte
            index += 1
        }
        throw error("Unterminated string")
    }

    /// The slow path of `parseString`, from the first backslash on
    private mutating func parseEscapedString(start: Int) throws -> String {
        var output: [UInt8] = []
        output.reserveCapacity(index - start + 16)
        output.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[start..<index]))
        var highBits: UInt8 = 0
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case 0x22:
                if highBits >= 0x80 {
                    let isValid = output.withUnsafeBufferPointer { isValidUTF8($0) }
                    guard isValid else { throw JSONParseError(message: "Invalid UTF-8", offset: start) }
                }
                index += 1
                return String(decoding: output, as: UTF8.self)
            case 0x5C:
                index += 1
                guard index < bytes.count else { throw error("Unterminated string") }
                let escape = bytes[index]
                index += 1
                switch escape {
                case 0x22, 0x5C, 0x2F: output.append(escape)
                case 0x62: output.append(0x08)
                case 0x66: output.append(0x0C)
                case 0x6E: output.append(0x0A)
                case 0x72: output.append(0x0D)
                case 0x74: output.append(0x09)
                case 0x75: appendUTF8(try parseUnicodeEscape(), to: &output)
                default:
                    index -= 1
                    throw error("Invalid escape")
                }
            default:
                if byte < 0x20 { throw error("Unescaped control character in string") }
                highBits |= byte
                output.append(byte)
                index += 1
            }
        }
        throw error("Unterminated string")
    }

    /// Reads the hex digits of a `\u` escape, and the low surrogate after a high one.
    /// A surrogate without its other half becomes U+FFFD.
    private mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
        let unit = try parseHex4()
        if unit >= 0xD800, unit <= 0xDBFF {
            if bytes.count - index >= 6, bytes[index] == 0x5C, bytes[index + 1] == 0x75 {
                let checkpoint = index
                index += 2
                let low = try parseHex4()
                if low >= 0xDC00, low <= 0xDFFF {
                    let value = 0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(low) - 0xDC00)
                    return Unicode.Scalar(value)!
                }
                // not a pair: read the second escape on its own
                index = checkpoint
            }
            return "\u{FFFD}"
        }
        return Unicode.Scalar(UInt32(unit)) ?? "\u{FFFD}"
    }

    private mutating func parseHex4() throws -> UInt16 {
        guard bytes.count - index >= 4 else { throw error("Unexpected end of input") }
        var value: UInt16 = 0
        for _ in 0..<4 {
            let byte = bytes[index]
            let digit: UInt8
            switch byte {
            case 0x30...0x39: digit = byte - 0x30
            case 0x41...0x46: digit = byte - 0x37
            case 0x61...0x66: digit = byte - 0x57
            default: throw error("Invalid \\u escape")
            }
            value = value << 4 | UInt16(digit)
            index += 1
        }
        return value
    }
}

private func appendUTF8(_ scalar: Unicode.Scalar, to output: inout [UInt8]) {
    let value = scalar.value
    switch value {
    case 0..<0x80:
        output.append(UInt8(value))
    case 0x80..<0x800:
        output.append(0xC0 | UInt8(value >> 6))
        output.append(0x80 | UInt8(value & 0x3F))
    case 0x800..<0x10000:
        output.append(0xE0 | UInt8(value >> 12))
        output.append(0x80 | UInt8((value >> 6) & 0x3F))
        output.append(0x80 | UInt8(value & 0x3F))
    default:
        output.append(0xF0 | UInt8(value >> 18))
        output.append(0x80 | UInt8((value >> 12) & 0x3F))
        output.append(0x80 | UInt8((value >> 6) & 0x3F))
        output.append(0x80 | UInt8(value & 0x3F))
    }
}

/// Checks for well-formed UTF-8: no overlong forms, surrogates, or values past U+10FFFF
private func isValidUTF8(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
    var index = 0
    let count = bytes.count
    func isContinuation(_ position: Int) -> Bool {
        position < count && bytes[position] & 0xC0 == 0x80
    }
    while index < count {
        let lead = bytes[index]
        if lead < 0x80 {
            index += 1
            continue
        }
        switch lead {
        case 0xC2...0xDF:
            guard isContinuation(index + 1) else { return false }
            index += 2
        case 0xE0...0xEF:
            guard index + 1 < count else { return false }
            let second = bytes[index + 1]
            switch lead {
            case 0xE0: guard second >= 0xA0, second <= 0xBF else { return false }
            case 0xED: guard second >= 0x80, second <= 0x9F else { return false }
            default: guard second & 0xC0 == 0x80 else { return false }
            }
            guard isContinuation(index + 2) else { return false }
            index += 3
        case 0xF0...0xF4:
            guard index + 1 < count else { return false }
            let second = bytes[index + 1]
            switch lead {
            case 0xF0: guard second >= 0x90, second <= 0xBF else { return false }
            case 0xF4: guard second >= 0x80, second <= 0x8F else { return false }
            default: guard second & 0xC0 == 0x80 else { return false }
            }
            guard isContinuation(index + 2), isContinuation(index + 3) else { return false }
            index += 4
        default:
            return false
        }
    }
    return true
}

// MARK: - Literals

extension JSON: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self = .string(value)
    }
}

extension JSON: ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) {
        self = .number(JSONNumber(value))
    }
}

extension JSON: ExpressibleByFloatLiteral {
    public init(floatLiteral value: Double) {
        self = JSON(value)
    }
}

extension JSON: ExpressibleByBooleanLiteral {
    public init(booleanLiteral value: Bool) {
        self = .bool(value)
    }
}

extension JSON: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: JSON...) {
        self = .array(elements)
    }
}

extension JSON: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral elements: (String, JSON)...) {
        var object = JSONObject()
        for (key, value) in elements {
            object[key] = value
        }
        self = .object(object)
    }
}

// MARK: - Codable

extension JSON: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = JSON(value)
        } else if let value = try? container.decode(UInt64.self) {
            self = JSON(value)
        } else if let value = try? container.decode(Double.self) {
            self = JSON(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSON].self) {
            self = .array(value)
        } else if let value = try? container.decode(JSONObject.self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if let integer = Int64(value.text) {
                try container.encode(integer)
            } else if let integer = UInt64(value.text) {
                try container.encode(integer)
            } else {
                try container.encode(value.double ?? 0)
            }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

extension JSONObject: Codable {
    private struct ObjectKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Decoders don't say what order the keys came in, so the order is whatever the decoder gives
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ObjectKey.self)
        for key in container.allKeys {
            self[key.stringValue] = try container.decode(JSON.self, forKey: key)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: ObjectKey.self)
        for (key, value) in entries {
            try container.encode(value, forKey: ObjectKey(stringValue: key))
        }
    }
}
