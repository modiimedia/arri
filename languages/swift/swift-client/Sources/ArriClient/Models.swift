import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let jsonEncoder = JSONEncoder()
let jsonDecoder = JSONDecoder()

//// Serialize / Deserialize

public protocol ArriClientModel: Equatable {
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
public protocol ArriClientEnum: Equatable {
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
public class ArriClientDateFormatter {
    public let RFC3339DateFormatter: DateFormatter
    public init() {
        RFC3339DateFormatter   = DateFormatter()
        RFC3339DateFormatter.locale = Locale(identifier: "en_US_POSIX")
        RFC3339DateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        RFC3339DateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
    }
    public func date(from: String) -> Date? {
        return RFC3339DateFormatter.date(from: from)
    }
    public func string(from: Date) -> String {
        return RFC3339DateFormatter.string(from: from)
    }    
}
private let __dateFormatter = ArriClientDateFormatter()
public func parseDate(_ input: String) -> Date? {
    return __dateFormatter.date(from: input)
}
public func serializeDate(_ input: Date, withQuotes: Bool = true) -> String {
    if withQuotes {
        return "\"\(__dateFormatter.string(from: input))\""
    }
    return __dateFormatter.string(from: input)
}
public func serializeString(input: String) -> String {
    do {
        let inputValue = try jsonEncoder.encode(input)
        return String(data: inputValue, encoding: .utf8) ?? "\"\""
    } catch {
        return "\"\""
    }
}

public func serializeAny(input: JSON) -> String {
    do {
        let inputValue = try jsonEncoder.encode(input)
        return String(data: inputValue, encoding: .utf8) ?? "null"
    } catch {
        return "null"
    }
}

extension URLComponents {
    /// Sets the query items and also percent encodes "+".
    /// Foundation leaves "+" as is, but servers decode it as a space.
    public mutating func setArriQueryItems(_ items: [URLQueryItem]) {
        self.queryItems = items
        self.percentEncodedQuery = self.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }
}
