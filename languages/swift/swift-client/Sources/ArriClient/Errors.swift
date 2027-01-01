import Foundation

/// The broad category of an error. See "Error Codes" in the Arri RPC spec.
///
/// Servers may send codes this client doesn't know, so this wraps the raw string rather than being a
/// closed enum. Compare against the constants: `error.code == .notFound`.
public struct ArriErrorCode: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public var description: String { rawValue }

    // Arri errors
    public static let protocolError: ArriErrorCode = "PROTOCOL_ERROR"
    public static let procedureNotFound: ArriErrorCode = "PROCEDURE_NOT_FOUND"
    public static let invalidInput: ArriErrorCode = "INVALID_INPUT"
    public static let unsupportedContentType: ArriErrorCode = "UNSUPPORTED_CONTENT_TYPE"
    public static let notAcceptable: ArriErrorCode = "NOT_ACCEPTABLE"
    public static let messageTooLarge: ArriErrorCode = "MESSAGE_TOO_LARGE"
    public static let outputEncodingError: ArriErrorCode = "OUTPUT_ENCODING_ERROR"
    // General errors
    public static let badRequest: ArriErrorCode = "BAD_REQUEST"
    public static let unauthenticated: ArriErrorCode = "UNAUTHENTICATED"
    public static let permissionDenied: ArriErrorCode = "PERMISSION_DENIED"
    public static let notFound: ArriErrorCode = "NOT_FOUND"
    public static let conflict: ArriErrorCode = "CONFLICT"
    public static let failedPrecondition: ArriErrorCode = "FAILED_PRECONDITION"
    public static let rateLimited: ArriErrorCode = "RATE_LIMITED"
    public static let `internal`: ArriErrorCode = "INTERNAL"
    public static let unimplemented: ArriErrorCode = "UNIMPLEMENTED"
    public static let unavailable: ArriErrorCode = "UNAVAILABLE"
    public static let timeout: ArriErrorCode = "TIMEOUT"
    public static let unknown: ArriErrorCode = "UNKNOWN"
    // Client errors. Created by clients, never sent over the wire.
    public static let cancelled: ArriErrorCode = "CANCELLED"
    public static let connectionError: ArriErrorCode = "CONNECTION_ERROR"
    public static let invalidResponse: ArriErrorCode = "INVALID_RESPONSE"
    public static let streamClosed: ArriErrorCode = "STREAM_CLOSED"
}

/// Any error a call can fail with: one the server sent, or one of the client error codes
/// (`CANCELLED`, `CONNECTION_ERROR`, `INVALID_RESPONSE`, `STREAM_CLOSED`). Every call throws this
/// type.
public struct ArriClientError: Error, @unchecked Sendable, CustomStringConvertible, LocalizedError {
    /// Usually one of the ``ArriErrorCode`` constants. Servers may send codes this client doesn't know.
    public let code: ArriErrorCode
    public let message: String
    /// The specific error, defined by the application (e.g. `USER_NOT_FOUND`)
    public let type: String?
    public let data: JSON?
    /// HTTP: the status of the response the error came from
    public let httpStatus: Int?
    /// HTTP: the raw body of a response that wasn't an Arri error body
    public let responseBody: String?
    /// The underlying error, e.g. from the HTTP client
    public let cause: (any Error)?

    public init(
        code: ArriErrorCode,
        message: String? = nil,
        type: String? = nil,
        data: JSON? = nil,
        httpStatus: Int? = nil,
        responseBody: String? = nil,
        cause: (any Error)? = nil
    ) {
        self.code = code
        self.message = message ?? code.rawValue
        self.type = type
        self.data = data
        self.httpStatus = httpStatus
        self.responseBody = responseBody
        self.cause = cause
    }

    public var description: String {
        var result = "ArriClientError(\(code.rawValue)): \(message)"
        if let type = type { result += " [type: \(type)]" }
        return result
    }

    public var errorDescription: String? { description }

    /// Reads an Arri error body. Returns `nil` if `body` isn't one.
    public static func fromBody(_ body: Data?, httpStatus: Int? = nil) -> ArriClientError? {
        guard let body = body, !body.isEmpty, let json = try? JSON(data: body) else { return nil }
        guard let code = json["code"].string else { return nil }
        return ArriClientError(
            code: ArriErrorCode(code),
            message: json["message"].string,
            type: json["type"].string,
            data: json["data"].exists() ? json["data"] : nil,
            httpStatus: httpStatus
        )
    }

    /// See "HTTP Status Codes to Error Codes" in the HTTP binding spec. Used for error responses that
    /// didn't come from an Arri server (e.g. a proxy's 502 page).
    public static func codeFromHttpStatus(_ status: Int) -> ArriErrorCode {
        switch status {
        case 400: return .badRequest
        case 401: return .unauthenticated
        case 403: return .permissionDenied
        case 404: return .notFound
        case 406: return .notAcceptable
        case 408: return .timeout
        case 409: return .conflict
        case 412: return .failedPrecondition
        case 413: return .messageTooLarge
        case 415: return .unsupportedContentType
        case 429: return .rateLimited
        case 501: return .unimplemented
        case 502, 503: return .unavailable
        case 504: return .timeout
        default: return .unknown
        }
    }

    /// `err` as an ArriClientError. Anything else becomes `fallbackCode`, with `err` as the cause.
    public static func from(_ err: any Error, fallbackCode: ArriErrorCode = .connectionError) -> ArriClientError {
        if let err = err as? ArriClientError { return err }
        return ArriClientError(code: fallbackCode, message: "\(err)", cause: err)
    }

    static func cancelled(_ reason: String?) -> ArriClientError {
        return ArriClientError(code: .cancelled, message: reason ?? "call was cancelled")
    }

    /// What `send()` throws after `end()`
    static func sendAfterEnd() -> ArriClientError {
        return ArriClientError(code: .streamClosed, message: "send() was called after end()")
    }

    static func serverFinished() -> ArriClientError {
        return ArriClientError(code: .streamClosed, message: "the server already finished the call")
    }
}

/// A client that can't work as configured, e.g. one without a `baseURL` for its transport. Thrown
/// when the client is created, so the mistake shows before any call.
public struct ArriClientSetupError: Error, CustomStringConvertible, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}
