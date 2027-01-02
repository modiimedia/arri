import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

//// Serialize / Deserialize

public protocol ArriClientModel: Equatable, Sendable {
    init()
    init(json: JSON)
    init(JSONData: Data)
    init(JSONString: String)
    func toJSONString() -> String
    // func toURLQueryString() -> String
    func toURLQueryParts() -> [URLQueryItem]
    func clone() -> Self
}
public struct EmptyArriModel: ArriClientModel {
    public init() {}
    public init(json: JSON) {}
    public init(JSONString: String) {}
    public init(JSONData: Data) {}
    public func toJSONString() -> String {
        return ""
    }
    // public func toURLQueryString() -> String {
    //     return ""
    // }
    public func toURLQueryParts() -> [URLQueryItem] {
        return []
    }

    public func clone() -> EmptyArriModel {
        return EmptyArriModel()        
    }

}
public protocol ArriClientEnum: Equatable, Sendable {
    init()
    init(serialValue: String)
    func serialValue() -> String
}
/// Stores a field on the heap, so a generated model that contains itself (directly, or through
/// other models) can still be a struct. Setting the field stores a new box, so copies of the model
/// never share changes: it behaves like any other field.
@propertyWrapper
public enum ArriBox<T> {
    indirect case value(T)

    public init(wrappedValue: T) {
        self = .value(wrappedValue)
    }

    public var wrappedValue: T {
        get {
            switch self {
            case .value(let value): return value
            }
        }
        set { self = .value(newValue) }
    }
}
extension ArriBox: Equatable where T: Equatable {}
extension ArriBox: Hashable where T: Hashable {}
extension ArriBox: Sendable where T: Sendable {}
/// Reads an RFC 3339 timestamp, e.g. `2001-01-01T16:00:00.000Z` or `2001-01-01T17:00:00+01:00`.
/// Any number of fraction digits, or none, is fine. Returns `nil` for anything else.
public func parseDate(_ input: String) -> Date? {
    var input = input
    return input.withUTF8 { parseRFC3339($0) }
}

/// Writes a timestamp as RFC 3339 in UTC with milliseconds, e.g. `"2001-01-01T16:00:00.000Z"`
public func serializeDate(_ input: Date, withQuotes: Bool = true) -> String {
    // milliseconds since 1970, rounded to the nearest one as DateFormatter does
    let milliseconds = Int64((input.timeIntervalSince1970 * 1000 + 0.5).rounded(.down))
    var days = milliseconds / 86_400_000
    var millisecondOfDay = milliseconds % 86_400_000
    if millisecondOfDay < 0 {
        days -= 1
        millisecondOfDay += 86_400_000
    }
    let (year, month, day) = civilDate(daysSince1970: days)
    var bytes: [UInt8] = []
    bytes.reserveCapacity(26)
    if withQuotes { bytes.append(0x22) }
    appendDigits(year, count: 4, to: &bytes)
    bytes.append(0x2D)
    appendDigits(month, count: 2, to: &bytes)
    bytes.append(0x2D)
    appendDigits(day, count: 2, to: &bytes)
    bytes.append(0x54)
    appendDigits(millisecondOfDay / 3_600_000, count: 2, to: &bytes)
    bytes.append(0x3A)
    appendDigits(millisecondOfDay / 60_000 % 60, count: 2, to: &bytes)
    bytes.append(0x3A)
    appendDigits(millisecondOfDay / 1000 % 60, count: 2, to: &bytes)
    bytes.append(0x2E)
    appendDigits(millisecondOfDay % 1000, count: 3, to: &bytes)
    bytes.append(0x5A)
    if withQuotes { bytes.append(0x22) }
    return String(decoding: bytes, as: UTF8.self)
}

private func appendDigits(_ value: Int64, count: Int, to bytes: inout [UInt8]) {
    var value = value
    if value < 0 {
        bytes.append(0x2D)
        value = -value
    }
    var digits: [UInt8] = []
    repeat {
        digits.append(0x30 + UInt8(value % 10))
        value /= 10
    } while value > 0
    for _ in digits.count..<max(count, digits.count) { bytes.append(0x30) }
    bytes.append(contentsOf: digits.reversed())
}

private func parseRFC3339(_ bytes: UnsafeBufferPointer<UInt8>) -> Date? {
    var index = 0
    func digits(_ count: Int) -> Int64? {
        guard bytes.count - index >= count else { return nil }
        var value: Int64 = 0
        for _ in 0..<count {
            let byte = bytes[index]
            guard byte >= 0x30, byte <= 0x39 else { return nil }
            value = value * 10 + Int64(byte - 0x30)
            index += 1
        }
        return value
    }
    func skip(_ byte: UInt8) -> Bool {
        guard index < bytes.count, bytes[index] == byte else { return false }
        index += 1
        return true
    }
    guard let year = digits(4), skip(0x2D),
          let month = digits(2), skip(0x2D),
          let day = digits(2) else { return nil }
    // "T", "t" or a space
    guard index < bytes.count, bytes[index] == 0x54 || bytes[index] == 0x74 || bytes[index] == 0x20 else { return nil }
    index += 1
    guard let hour = digits(2), skip(0x3A),
          let minute = digits(2), skip(0x3A),
          let second = digits(2) else { return nil }
    guard (1...12).contains(month), day >= 1, day <= daysIn(month: month, year: year),
          hour <= 23, minute <= 59, second <= 60 else { return nil }
    // the fraction, as whole milliseconds and whatever is left below them
    var milliseconds: Int64 = 0
    var belowMilliseconds = 0.0
    if skip(0x2E) {
        var place = 0
        var scale = 1e-3
        while index < bytes.count, bytes[index] >= 0x30, bytes[index] <= 0x39 {
            let digit = Int64(bytes[index] - 0x30)
            if place < 3 {
                milliseconds = milliseconds * 10 + digit
            } else {
                scale /= 10
                belowMilliseconds += Double(digit) * scale
            }
            place += 1
            index += 1
        }
        guard place > 0 else { return nil }
        for _ in place..<max(place, 3) { milliseconds *= 10 }
    }
    var offsetSeconds: Int64 = 0
    guard index < bytes.count else { return nil }
    switch bytes[index] {
    case 0x5A, 0x7A:
        index += 1
    case 0x2B, 0x2D:
        let sign: Int64 = bytes[index] == 0x2D ? -1 : 1
        index += 1
        guard let offsetHours = digits(2), skip(0x3A), let offsetMinutes = digits(2),
              offsetHours <= 23, offsetMinutes <= 59 else { return nil }
        offsetSeconds = sign * (offsetHours * 3600 + offsetMinutes * 60)
    default:
        return nil
    }
    guard index == bytes.count else { return nil }
    let seconds = daysSince1970(year: year, month: month, day: day) * 86400
        + hour * 3600 + minute * 60 + second - offsetSeconds
    let totalMilliseconds = seconds * 1000 + milliseconds
    // the same arithmetic DateFormatter does, so both give the same Date
    return Date(timeIntervalSince1970: Double(totalMilliseconds) / 1000 + belowMilliseconds)
}

private func isLeapYear(_ year: Int64) -> Bool {
    year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
}

private func daysIn(month: Int64, year: Int64) -> Int64 {
    switch month {
    case 2: return isLeapYear(year) ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
}

/// Days from 1970-01-01 to a date in the proleptic Gregorian calendar (Howard Hinnant's days_from_civil)
private func daysSince1970(year: Int64, month: Int64, day: Int64) -> Int64 {
    let year = month <= 2 ? year - 1 : year
    let era = (year >= 0 ? year : year - 399) / 400
    let yearOfEra = year - era * 400
    let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
    let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
    return era * 146_097 + dayOfEra - 719_468
}

/// The date `days` after 1970-01-01 (Howard Hinnant's civil_from_days)
private func civilDate(daysSince1970 days: Int64) -> (year: Int64, month: Int64, day: Int64) {
    let shifted = days + 719_468
    let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
    let dayOfEra = shifted - era * 146_097
    let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let monthIndex = (5 * dayOfYear + 2) / 153
    let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
    let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
    let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    return (year, month, day)
}
public func serializeString(input: String) -> String {
    var output = ""
    writeJSONString(input, to: &output)
    return output
}

extension URLComponents {
    /// Sets the query items and also percent encodes "+".
    /// Foundation leaves "+" as is, but servers decode it as a space.
    public mutating func setArriQueryItems(_ items: [URLQueryItem]) {
        self.queryItems = items
        self.percentEncodedQuery = self.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }
}
