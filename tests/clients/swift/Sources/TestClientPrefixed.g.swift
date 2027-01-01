import Foundation
import ArriClient

public final class TestClientPrefixed {
    /// The app definition's settings for each transport, in the server's order of preference
    public static let transports: [ArriTransportDefinition] = [
        ArriTransportDefinition(name: "http", json: #"{"prefix":"/rpcs","supportedKinds":["unary","out_stream","in_stream","duplex_stream"]}"#),
        ArriTransportDefinition(name: "ws", json: #"{"path":"/rpcs/arri/ws","supportedKinds":["unary","out_stream","in_stream","duplex_stream"]}"#),
    ]

    let _ctx: ArriClientContext
    public let nested: TestClientPrefixedNestedService

    /// Throws if a dispatcher in `config.dispatchers` can't be set up
    public convenience init(_ config: ArriClientConfig) throws {
        self.init(context: try ArriClientContext(
            config: config,
            clientVersion: "10",
            transports: TestClientPrefixed.transports
        ))
    }

    /// Shares the configuration and connections of another client
    public init(context: ArriClientContext) {
        self._ctx = context
        self.nested = TestClientPrefixedNestedService(context: context)
    }

    /// Cancels every call in progress and closes connections. The client can still be used afterwards.
    public func close() async {
        await self._ctx.close()
    }

    /// Responds with what the server knows about the call: its custom headers, client version, transport and connection.
    public func callInfo(options: ArriCallOptions = ArriCallOptions()) async throws -> FooCallInfo {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.callInfo", httpPath: "/rpcs/tests/call-info"),
            input: EmptyArriModel(),
            options: options
        )
    }
    /// If the target language supports it. Generated code should mark this procedure as deprecated.
    @available(*, deprecated)
    public func deprecatedRpc(_ input: FooDeprecatedRpcParams, options: ArriCallOptions = ArriCallOptions()) async throws {
        let _: EmptyArriModel = try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.deprecatedRpc", httpPath: "/rpcs/tests/deprecated-rpc"),
            input: input,
            options: options
        )
    }
    /// Sends back every object it receives, as it receives it
    public func echoObjectStream(options: ArriDuplexStreamOptions = ArriDuplexStreamOptions()) -> ArriDuplexStreamCall<FooObjectWithEveryType, FooObjectWithEveryType> {
        return self._ctx.duplexStream(
            ArriProcedure(rpcName: "tests.echoObjectStream", httpPath: "/rpcs/tests/echo-object-stream"),
            options: options
        )
    }
    /// Sends back every item it receives, failing with FAILED_PRECONDITION on the first item marked fail, while the client may still be sending.
    public func echoThenFail(options: ArriDuplexStreamOptions = ArriDuplexStreamOptions()) -> ArriDuplexStreamCall<FooFailingStreamItem, FooFailingStreamItem> {
        return self._ctx.duplexStream(
            ArriProcedure(rpcName: "tests.echoThenFail", httpPath: "/rpcs/tests/echo-then-fail"),
            options: options
        )
    }
    /// Sends back every item it receives until the input ends. Tracked by its x-tracking-id header.
    public func echoUntilCancelled(options: ArriDuplexStreamOptions = ArriDuplexStreamOptions()) -> ArriDuplexStreamCall<FooEchoUntilCancelledItem, FooEchoUntilCancelledItem> {
        return self._ctx.duplexStream(
            ArriProcedure(rpcName: "tests.echoUntilCancelled", httpPath: "/rpcs/tests/echo-until-cancelled"),
            options: options
        )
    }
    /// Reports what happened to a tracked call's handler on the server. Tests use it to check that cancelling a call stops its handler.
    public func getCallStatus(_ input: FooGetCallStatusParams, options: ArriCallOptions = ArriCallOptions()) async throws -> FooGetCallStatusResponse {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.getCallStatus", httpPath: "/rpcs/tests/get-call-status"),
            input: input,
            options: options
        )
    }
    public func sendDiscriminatorWithEmptyObject(_ input: FooDiscriminatorWithEmptyObject, options: ArriCallOptions = ArriCallOptions()) async throws -> FooDiscriminatorWithEmptyObject {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendDiscriminatorWithEmptyObject", httpPath: "/rpcs/tests/send-discriminator-with-empty-object"),
            input: input,
            options: options
        )
    }
    /// Responds with an error made from the input. Use it to test how clients surface errors.
    public func sendError(_ input: FooSendErrorParams, options: ArriCallOptions = ArriCallOptions()) async throws {
        let _: EmptyArriModel = try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendError", httpPath: "/rpcs/tests/send-error"),
            input: input,
            options: options
        )
    }
    public func sendObject(_ input: FooObjectWithEveryType, options: ArriCallOptions = ArriCallOptions()) async throws -> FooObjectWithEveryType {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendObject", httpPath: "/rpcs/tests/send-object"),
            input: input,
            options: options
        )
    }
    public func sendObjectWithKebabCaseKeys(_ input: FooObjectWithKebabCaseKeys, options: ArriCallOptions = ArriCallOptions()) async throws -> FooObjectWithKebabCaseKeys {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendObjectWithKebabCaseKeys", httpPath: "/rpcs/tests/send-object-with-kebab-case-keys"),
            input: input,
            options: options
        )
    }
    public func sendObjectWithNullableFields(_ input: FooObjectWithEveryNullableType, options: ArriCallOptions = ArriCallOptions()) async throws -> FooObjectWithEveryNullableType {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendObjectWithNullableFields", httpPath: "/rpcs/tests/send-object-with-nullable-fields"),
            input: input,
            options: options
        )
    }
    public func sendObjectWithPascalCaseKeys(_ input: FooObjectWithPascalCaseKeys, options: ArriCallOptions = ArriCallOptions()) async throws -> FooObjectWithPascalCaseKeys {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendObjectWithPascalCaseKeys", httpPath: "/rpcs/tests/send-object-with-pascal-case-keys"),
            input: input,
            options: options
        )
    }
    public func sendObjectWithSnakeCaseKeys(_ input: FooObjectWithSnakeCaseKeys, options: ArriCallOptions = ArriCallOptions()) async throws -> FooObjectWithSnakeCaseKeys {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendObjectWithSnakeCaseKeys", httpPath: "/rpcs/tests/send-object-with-snake-case-keys"),
            input: input,
            options: options
        )
    }
    public func sendPartialObject(_ input: FooObjectWithEveryOptionalType, options: ArriCallOptions = ArriCallOptions()) async throws -> FooObjectWithEveryOptionalType {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendPartialObject", httpPath: "/rpcs/tests/send-partial-object"),
            input: input,
            options: options
        )
    }
    public func sendRecursiveObject(_ input: FooRecursiveObject, options: ArriCallOptions = ArriCallOptions()) async throws -> FooRecursiveObject {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendRecursiveObject", httpPath: "/rpcs/tests/send-recursive-object"),
            input: input,
            options: options
        )
    }
    public func sendRecursiveUnionAdjacent(_ input: FooRecursiveUnionAdjacent, options: ArriCallOptions = ArriCallOptions()) async throws -> FooRecursiveUnionAdjacent {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendRecursiveUnionAdjacent", httpPath: "/rpcs/tests/send-recursive-union-adjacent"),
            input: input,
            options: options
        )
    }
    public func sendRecursiveUnionExternal(_ input: FooRecursiveUnionExternal, options: ArriCallOptions = ArriCallOptions()) async throws -> FooRecursiveUnionExternal {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendRecursiveUnionExternal", httpPath: "/rpcs/tests/send-recursive-union-external"),
            input: input,
            options: options
        )
    }
    public func sendRecursiveUnionInternal(_ input: FooRecursiveUnionInternal, options: ArriCallOptions = ArriCallOptions()) async throws -> FooRecursiveUnionInternal {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendRecursiveUnionInternal", httpPath: "/rpcs/tests/send-recursive-union-internal"),
            input: input,
            options: options
        )
    }
    /// Echoes an internally tagged union with an empty variant
    public func sendUnionInternalGetRequest(_ input: FooUnionInternalGetRequest, options: ArriCallOptions = ArriCallOptions()) async throws -> FooUnionInternalGetRequest {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendUnionInternalGetRequest", httpPath: "/rpcs/tests/send-union-internal-get-request"),
            input: input,
            options: options
        )
    }
    /// Union variants with no fields, only optional fields, a mix of required, optional, and nullable fields, and nested fields.
    public func sendUnionVariantShapes(_ input: FooUnionVariantShapes, options: ArriCallOptions = ArriCallOptions()) async throws -> FooUnionVariantShapes {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendUnionVariantShapes", httpPath: "/rpcs/tests/send-union-variant-shapes"),
            input: input,
            options: options
        )
    }
    /// Union variants of every value type, nested unions, and names that are reserved words in many languages.
    public func sendUnionVariantTypes(_ input: FooUnionVariantTypes, options: ArriCallOptions = ArriCallOptions()) async throws -> FooUnionVariantTypes {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.sendUnionVariantTypes", httpPath: "/rpcs/tests/send-union-variant-types"),
            input: input,
            options: options
        )
    }
    /// Sends messageCount messages, then fails with UNAVAILABLE, as a server that is restarting would. Clients should reconnect, which starts the count over.
    public func streamAutoReconnect(_ input: FooAutoReconnectParams, options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooAutoReconnectResponse> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamAutoReconnect", httpPath: "/rpcs/tests/stream-auto-reconnect"),
            input: input,
            options: options
        )
    }
    /// Test to ensure that the client can handle receiving streams of large objects. When objects are large messages will sometimes get sent in chunks. Meaning you have to handle receiving a partial message
    public func streamLargeObjects(options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooStreamLargeObjectsResponse> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamLargeObjects", httpPath: "/rpcs/tests/stream-large-objects"),
            input: EmptyArriModel(),
            options: options
        )
    }
    /// Streams random chat messages until the client cancels
    public func streamMessages(_ input: FooChatMessageParams, options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooChatMessage> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamMessages", httpPath: "/rpcs/tests/stream-messages"),
            input: input,
            options: options
        )
    }
    /// Sends items 0 to total - 1, each with its index as its msgId, failing with UNAVAILABLE after every perConnection items. A client that reconnects with the last msgId it received gets every item exactly once.
    public func streamResumable(_ input: FooStreamResumableParams, options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooStreamResumableResponse> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamResumable", httpPath: "/rpcs/tests/stream-resumable"),
            input: input,
            options: options
        )
    }
    /// Each x-test-header value works once. Sends 10 messages, then fails with UNAVAILABLE. A client that reconnects has to send a new value, so it must resolve its headers again.
    public func streamRetryWithNewCredentials(options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooStreamRetryWithNewCredentialsResponse> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamRetryWithNewCredentials", httpPath: "/rpcs/tests/stream-retry-with-new-credentials"),
            input: EmptyArriModel(),
            options: options
        )
    }
    /// Sends ten messages, then ends the stream
    public func streamTenEventsThenEnd(options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooChatMessage> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamTenEventsThenEnd", httpPath: "/rpcs/tests/stream-ten-events-then-end"),
            input: EmptyArriModel(),
            options: options
        )
    }
    /// Sends itemCount items, then fails with FAILED_PRECONDITION. Clients should not reconnect.
    public func streamThenFail(_ input: FooStreamThenFailParams, options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooStreamThenFailResponse> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamThenFail", httpPath: "/rpcs/tests/stream-then-fail"),
            input: input,
            options: options
        )
    }
    /// Sends an item every 10ms until the call is cancelled. Tracked by its x-tracking-id header.
    public func streamUntilCancelled(options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooStreamUntilCancelledResponse> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamUntilCancelled", httpPath: "/rpcs/tests/stream-until-cancelled"),
            input: EmptyArriModel(),
            options: options
        )
    }
    /// Sends one message, waits pauseMs, then sends another and ends. With a pause several heartbeat intervals long, it checks that heartbeats keep an idle stream open.
    public func streamWithPause(_ input: FooStreamWithPauseParams, options: ArriOutStreamOptions = ArriOutStreamOptions()) -> ArriOutputStream<FooStreamWithPauseResponse> {
        return self._ctx.outStream(
            ArriProcedure(rpcName: "tests.streamWithPause", httpPath: "/rpcs/tests/stream-with-pause"),
            input: input,
            options: options
        )
    }
    /// Collects a stream of chat messages and responds with all of them once the input ends
    public func uploadChatMessages(options: ArriCallOptions = ArriCallOptions()) -> ArriInputStreamCall<FooChatMessage, FooUploadChatMessagesResult> {
        return self._ctx.inStream(
            ArriProcedure(rpcName: "tests.uploadChatMessages", httpPath: "/rpcs/tests/upload-chat-messages"),
            options: options
        )
    }
    /// Counts the items it receives, failing with FAILED_PRECONDITION on the first item marked fail, while the client may still be sending.
    public func uploadThenFail(options: ArriCallOptions = ArriCallOptions()) -> ArriInputStreamCall<FooFailingStreamItem, FooUploadThenFailResponse> {
        return self._ctx.inStream(
            ArriProcedure(rpcName: "tests.uploadThenFail", httpPath: "/rpcs/tests/upload-then-fail"),
            options: options
        )
    }
    /// Counts the items it receives until the input ends. Tracked by its x-tracking-id header.
    public func uploadUntilCancelled(options: ArriCallOptions = ArriCallOptions()) -> ArriInputStreamCall<FooUploadUntilCancelledItem, FooUploadUntilCancelledResponse> {
        return self._ctx.inStream(
            ArriProcedure(rpcName: "tests.uploadUntilCancelled", httpPath: "/rpcs/tests/upload-until-cancelled"),
            options: options
        )
    }
    /// Never responds: waits until the call is cancelled. Tracked by its x-tracking-id header. Use it to test timeouts.
    public func waitUntilCancelled(options: ArriCallOptions = ArriCallOptions()) async throws {
        let _: EmptyArriModel = try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.waitUntilCancelled", httpPath: "/rpcs/tests/wait-until-cancelled"),
            input: EmptyArriModel(),
            options: options
        )
    }
}

public final class TestClientPrefixedNestedService {
    let _ctx: ArriClientContext


    /// Throws if a dispatcher in `config.dispatchers` can't be set up
    public convenience init(_ config: ArriClientConfig) throws {
        self.init(context: try ArriClientContext(
            config: config,
            clientVersion: "10",
            transports: TestClientPrefixed.transports
        ))
    }

    /// Shares the configuration and connections of another client
    public init(context: ArriClientContext) {
        self._ctx = context

    }

    public func emptyParamsRequest(options: ArriCallOptions = ArriCallOptions()) async throws -> FooDefaultPayload {
        return try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.nested.emptyParamsRequest", httpPath: "/rpcs/tests/nested/empty-params-request"),
            input: EmptyArriModel(),
            options: options
        )
    }
    public func emptyResponseRequest(_ input: FooDefaultPayload, options: ArriCallOptions = ArriCallOptions()) async throws {
        let _: EmptyArriModel = try await self._ctx.unary(
            ArriProcedure(rpcName: "tests.nested.emptyResponseRequest", httpPath: "/rpcs/tests/nested/empty-response-request"),
            input: input,
            options: options
        )
    }
}


public struct FooDefaultPayload: ArriClientModel {
    public var message: String = ""
    public init(
        message: String
    ) {
            self.message = message
    }
    public init() {}
    public init(json: JSON) {
        self.message = json["message"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"message\":"
        __json += serializeString(input: self.message)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "message", value: self.message))
        return __queryParts
    }
    public func clone() -> FooDefaultPayload {

        return FooDefaultPayload(
            message: self.message
        )
    }
    
}
    

public struct FooCallInfo: ArriClientModel {
    public var transport: String = ""
    public var connectionId: String = ""
    public var clientVersion: String?
    public var headers: Dictionary<String, String> = Dictionary()
    public init(
        transport: String,
        connectionId: String,
        clientVersion: String?,
        headers: Dictionary<String, String>
    ) {
            self.transport = transport
            self.connectionId = connectionId
            self.clientVersion = clientVersion
            self.headers = headers
    }
    public init() {}
    public init(json: JSON) {
        self.transport = json["transport"].string ?? ""
        self.connectionId = json["connectionId"].string ?? ""
        if json["clientVersion"].string != nil {
            self.clientVersion = json["clientVersion"].string
        }
        self.headers = Dictionary()
            for (__key, __value) in json["headers"].dictionary ?? Dictionary() {
                var __parsedValue: String
                        __parsedValue = __value.string ?? ""
                self.headers[__key] = __parsedValue            
            }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"transport\":"
        __json += serializeString(input: self.transport)
        __json += ",\"connectionId\":"
        __json += serializeString(input: self.connectionId)
        __json += ",\"clientVersion\":"
        if self.clientVersion != nil {
                    __json += serializeString(input: self.clientVersion!)
                } else {
                    __json += "null" 
                }
        __json += ",\"headers\":"
        __json += "{"
            for (__index, (__key, __value)) in self.headers.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += serializeString(input: __value)
            }
            __json += "}"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "transport", value: self.transport))
        __queryParts.append(URLQueryItem(name: "connectionId", value: self.connectionId))
        if self.clientVersion != nil {
                    __queryParts.append(URLQueryItem(name: "clientVersion", value: self.clientVersion!))
                } else {
                    __queryParts.append(URLQueryItem(name: "clientVersion", value: "null")) 
                }
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /CallInfo/headers.")
        return __queryParts
    }
    public func clone() -> FooCallInfo {
var __headersCloned: Dictionary<String, String> = Dictionary()
                    for (__headersKey, __headersValue) in self.headers {
                        
                        __headersCloned[__headersKey] = __headersValue
                    }
        return FooCallInfo(
            transport: self.transport,
            connectionId: self.connectionId,
            clientVersion: self.clientVersion,
            headers: __headersCloned
        )
    }
    
}
    

@available(*, deprecated)
public struct FooDeprecatedRpcParams: ArriClientModel {
    @available(*, deprecated)
    public var deprecatedField: String = ""
    public init(
        deprecatedField: String
    ) {
            self.deprecatedField = deprecatedField
    }
    public init() {}
    public init(json: JSON) {
        self.deprecatedField = json["deprecatedField"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"deprecatedField\":"
        __json += serializeString(input: self.deprecatedField)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "deprecatedField", value: self.deprecatedField))
        return __queryParts
    }
    public func clone() -> FooDeprecatedRpcParams {

        return FooDeprecatedRpcParams(
            deprecatedField: self.deprecatedField
        )
    }
    
}
    

public struct FooObjectWithEveryType: ArriClientModel {
    public var any: JSON = JSON()
    public var boolean: Bool = false
    public var string: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public var float32: Float32 = 0.0
    public var float64: Float64 = 0.0
    public var int8: Int8 = 0
    public var uint8: UInt8 = 0
    public var int16: Int16 = 0
    public var uint16: UInt16 = 0
    public var int32: Int32 = 0
    public var uint32: UInt32 = 0
    public var int64: Int64 = 0
    public var uint64: UInt64 = 0
    public var enumerator: FooObjectWithEveryTypeEnumerator = FooObjectWithEveryTypeEnumerator.a
    public var array: [Bool] = []
    public var object: FooObjectWithEveryTypeObject = FooObjectWithEveryTypeObject()
    public var record: Dictionary<String, UInt64> = Dictionary()
    public var unionExternal: FooObjectWithEveryTypeUnionExternal = FooObjectWithEveryTypeUnionExternal()
    public var unionInternal: FooObjectWithEveryTypeUnionInternal = FooObjectWithEveryTypeUnionInternal()
    public var unionAdjacent: FooObjectWithEveryTypeUnionAdjacent = FooObjectWithEveryTypeUnionAdjacent()
    public var nestedObject: FooObjectWithEveryTypeNestedObject = FooObjectWithEveryTypeNestedObject()
    public var nestedArray: [[FooObjectWithEveryTypeNestedArrayElementElement]] = []
    public init(
        any: JSON,
        boolean: Bool,
        string: String,
        timestamp: Date,
        float32: Float32,
        float64: Float64,
        int8: Int8,
        uint8: UInt8,
        int16: Int16,
        uint16: UInt16,
        int32: Int32,
        uint32: UInt32,
        int64: Int64,
        uint64: UInt64,
        enumerator: FooObjectWithEveryTypeEnumerator,
        array: [Bool],
        object: FooObjectWithEveryTypeObject,
        record: Dictionary<String, UInt64>,
        unionExternal: FooObjectWithEveryTypeUnionExternal,
        unionInternal: FooObjectWithEveryTypeUnionInternal,
        unionAdjacent: FooObjectWithEveryTypeUnionAdjacent,
        nestedObject: FooObjectWithEveryTypeNestedObject,
        nestedArray: [[FooObjectWithEveryTypeNestedArrayElementElement]]
    ) {
            self.any = any
            self.boolean = boolean
            self.string = string
            self.timestamp = timestamp
            self.float32 = float32
            self.float64 = float64
            self.int8 = int8
            self.uint8 = uint8
            self.int16 = int16
            self.uint16 = uint16
            self.int32 = int32
            self.uint32 = uint32
            self.int64 = int64
            self.uint64 = uint64
            self.enumerator = enumerator
            self.array = array
            self.object = object
            self.record = record
            self.unionExternal = unionExternal
            self.unionInternal = unionInternal
            self.unionAdjacent = unionAdjacent
            self.nestedObject = nestedObject
            self.nestedArray = nestedArray
    }
    public init() {}
    public init(json: JSON) {
        self.any = json["any"]
        self.boolean = json["boolean"].bool ?? false
        self.string = json["string"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.float32 = json["float32"].float ?? 0.0
        self.float64 = json["float64"].double ?? 0.0
        self.int8 = json["int8"].int8 ?? 0
        self.uint8 = json["uint8"].uInt8 ?? 0
        self.int16 = json["int16"].int16 ?? 0
        self.uint16 = json["uint16"].uInt16 ?? 0
        self.int32 = json["int32"].int32 ?? 0
        self.uint32 = json["uint32"].uInt32 ?? 0
        self.int64 = Int64(json["int64"].string ?? "0") ?? 0
        self.uint64 = UInt64(json["uint64"].string ?? "0") ?? 0
        self.enumerator = FooObjectWithEveryTypeEnumerator(serialValue: json["enumerator"].string ?? "")
        self.array = []
            for __arrayJsonElement in json["array"].array ?? [] {
                var __arrayJsonElementValue: Bool
                        __arrayJsonElementValue = __arrayJsonElement.bool ?? false
                self.array.append(__arrayJsonElementValue)
            }
        self.object = FooObjectWithEveryTypeObject(json: json["object"])
        self.record = Dictionary()
            for (__key, __value) in json["record"].dictionary ?? Dictionary() {
                var __parsedValue: UInt64
                        __parsedValue = UInt64(__value.string ?? "0") ?? 0
                self.record[__key] = __parsedValue            
            }
        self.unionExternal = FooObjectWithEveryTypeUnionExternal(json: json["unionExternal"])
        self.unionInternal = FooObjectWithEveryTypeUnionInternal(json: json["unionInternal"])
        self.unionAdjacent = FooObjectWithEveryTypeUnionAdjacent(json: json["unionAdjacent"])
        self.nestedObject = FooObjectWithEveryTypeNestedObject(json: json["nestedObject"])
        self.nestedArray = []
            for __nestedArrayJsonElement in json["nestedArray"].array ?? [] {
                var __nestedArrayJsonElementValue: [FooObjectWithEveryTypeNestedArrayElementElement]
                        __nestedArrayJsonElementValue = []
            for __elementJsonElement in __nestedArrayJsonElement.array ?? [] {
                var __elementJsonElementValue: FooObjectWithEveryTypeNestedArrayElementElement
                        __elementJsonElementValue = FooObjectWithEveryTypeNestedArrayElementElement(json: __elementJsonElement)
                __nestedArrayJsonElementValue.append(__elementJsonElementValue)
            }
                self.nestedArray.append(__nestedArrayJsonElementValue)
            }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"any\":"
        __json += serializeAny(input: self.any)
        __json += ",\"boolean\":"
        __json += "\(self.boolean)"
        __json += ",\"string\":"
        __json += serializeString(input: self.string)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += ",\"float32\":"
        __json += "\(self.float32)"
        __json += ",\"float64\":"
        __json += "\(self.float64)"
        __json += ",\"int8\":"
        __json += "\(self.int8)"
        __json += ",\"uint8\":"
        __json += "\(self.uint8)"
        __json += ",\"int16\":"
        __json += "\(self.int16)"
        __json += ",\"uint16\":"
        __json += "\(self.uint16)"
        __json += ",\"int32\":"
        __json += "\(self.int32)"
        __json += ",\"uint32\":"
        __json += "\(self.uint32)"
        __json += ",\"int64\":"
        __json += "\"\(self.int64)\""
        __json += ",\"uint64\":"
        __json += "\"\(self.uint64)\""
        __json += ",\"enumerator\":"
        __json += "\"\(self.enumerator.serialValue())\""
        __json += ",\"array\":"
       __json += "["
            for (__index, __element) in self.array.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += "\(__element)"
            }
            __json += "]"
        __json += ",\"object\":"
        __json += self.object.toJSONString()
        __json += ",\"record\":"
        __json += "{"
            for (__index, (__key, __value)) in self.record.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += "\"\(__value)\""
            }
            __json += "}"
        __json += ",\"unionExternal\":"
        __json += self.unionExternal.toJSONString()
        __json += ",\"unionInternal\":"
        __json += self.unionInternal.toJSONString()
        __json += ",\"unionAdjacent\":"
        __json += self.unionAdjacent.toJSONString()
        __json += ",\"nestedObject\":"
        __json += self.nestedObject.toJSONString()
        __json += ",\"nestedArray\":"
       __json += "["
            for (__index, __element) in self.nestedArray.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                       __json += "["
            for (__index, __element) in __element.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += __element.toJSONString()
            }
            __json += "]"
            }
            __json += "]"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        print("[WARNING] any's cannot be serialized to query params. Skipping field at /ObjectWithEveryType/any.")
        __queryParts.append(URLQueryItem(name: "boolean", value: "\(self.boolean)"))
        __queryParts.append(URLQueryItem(name: "string", value: self.string))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "float32", value: "\(self.float32)"))
        __queryParts.append(URLQueryItem(name: "float64", value: "\(self.float64)"))
        __queryParts.append(URLQueryItem(name: "int8", value: "\(self.int8)"))
        __queryParts.append(URLQueryItem(name: "uint8", value: "\(self.uint8)"))
        __queryParts.append(URLQueryItem(name: "int16", value: "\(self.int16)"))
        __queryParts.append(URLQueryItem(name: "uint16", value: "\(self.uint16)"))
        __queryParts.append(URLQueryItem(name: "int32", value: "\(self.int32)"))
        __queryParts.append(URLQueryItem(name: "uint32", value: "\(self.uint32)"))
        __queryParts.append(URLQueryItem(name: "int64", value: "\(self.int64)"))
        __queryParts.append(URLQueryItem(name: "uint64", value: "\(self.uint64)"))
        __queryParts.append(URLQueryItem(name: "enumerator", value: self.enumerator.serialValue()))
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /ObjectWithEveryType/array.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryType/object.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryType/record.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryType/unionExternal.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryType/unionInternal.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryType/unionAdjacent.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryType/nestedObject.")
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /ObjectWithEveryType/nestedArray.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryType {
var __arrayCloned: [Bool] = []
                for __arrayElement in self.array {
                    
                    __arrayCloned.append(__arrayElement)
                }

var __recordCloned: Dictionary<String, UInt64> = Dictionary()
                    for (__recordKey, __recordValue) in self.record {
                        
                        __recordCloned[__recordKey] = __recordValue
                    }




var __nestedArrayCloned: [[FooObjectWithEveryTypeNestedArrayElementElement]] = []
                for __nestedArrayElement in self.nestedArray {
                    var __nestedArrayElementCloned: [FooObjectWithEveryTypeNestedArrayElementElement] = []
                for __nestedArrayElementElement in __nestedArrayElement {
                    
                    __nestedArrayElementCloned.append(__nestedArrayElementElement.clone())
                }
                    __nestedArrayCloned.append(__nestedArrayElementCloned)
                }
        return FooObjectWithEveryType(
            any: self.any,
            boolean: self.boolean,
            string: self.string,
            timestamp: self.timestamp,
            float32: self.float32,
            float64: self.float64,
            int8: self.int8,
            uint8: self.uint8,
            int16: self.int16,
            uint16: self.uint16,
            int32: self.int32,
            uint32: self.uint32,
            int64: self.int64,
            uint64: self.uint64,
            enumerator: self.enumerator,
            array: __arrayCloned,
            object: self.object.clone(),
            record: __recordCloned,
            unionExternal: self.unionExternal.clone(),
            unionInternal: self.unionInternal.clone(),
            unionAdjacent: self.unionAdjacent.clone(),
            nestedObject: self.nestedObject.clone(),
            nestedArray: __nestedArrayCloned
        )
    }
    
}
    
public enum FooObjectWithEveryTypeEnumerator: ArriClientEnum {
    case a
    case b
    case c
    public init() {
        self = .a
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "A":
                self = .a
                break;
            case "B":
                self = .b
                break;
            case "C":
                self = .c
                break;
            default:
                self = .a
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .a:
                return "A"
            case .b:
                return "B"
            case .c:
                return "C"
        }
    }
}
public struct FooObjectWithEveryTypeObject: ArriClientModel {
    public var string: String = ""
    public var boolean: Bool = false
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public init(
        string: String,
        boolean: Bool,
        timestamp: Date
    ) {
            self.string = string
            self.boolean = boolean
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        self.string = json["string"].string ?? ""
        self.boolean = json["boolean"].bool ?? false
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"string\":"
        __json += serializeString(input: self.string)
        __json += ",\"boolean\":"
        __json += "\(self.boolean)"
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "string", value: self.string))
        __queryParts.append(URLQueryItem(name: "boolean", value: "\(self.boolean)"))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeObject {

        return FooObjectWithEveryTypeObject(
            string: self.string,
            boolean: self.boolean,
            timestamp: self.timestamp
        )
    }
    
}
    

public enum FooObjectWithEveryTypeUnionExternal: ArriClientModel {
    case object(FooObjectWithEveryTypeUnionExternalObject)
    case array([String])
    case boolean(Bool)
    case nullableTimestamp(Date?)
    public init() {
        self = .object(FooObjectWithEveryTypeUnionExternalObject())
    }
    public init(json: JSON) {
        if json["object"].exists() {
                var __variantValue: FooObjectWithEveryTypeUnionExternalObject
                __variantValue = FooObjectWithEveryTypeUnionExternalObject(json: json["object"])
                self = .object(__variantValue)
        } else if json["array"].exists() {
                var __variantValue: [String]
                __variantValue = []
            for __variantValueJsonElement in json["array"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .array(__variantValue)
        } else if json["boolean"].exists() {
                var __variantValue: Bool
                __variantValue = json["boolean"].bool ?? false
                self = .boolean(__variantValue)
        } else if json["nullable-timestamp"].exists() {
                var __variantValue: Date?
                if json["nullable-timestamp"].string != nil {
                    __variantValue = parseDate(json["nullable-timestamp"].string ?? "")
                }
                self = .nullableTimestamp(__variantValue)
        } else {
            self = .object(FooObjectWithEveryTypeUnionExternalObject())
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .object(let __variantValue):
                __json += "\"object\":"
                __json += __variantValue.toJSONString()
                break
            case .array(let __variantValue):
                __json += "\"array\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                break
            case .boolean(let __variantValue):
                __json += "\"boolean\":"
                __json += "\(__variantValue)"
                break
            case .nullableTimestamp(let __variantValue):
                __json += "\"nullable-timestamp\":"
                if __variantValue != nil {
                    __json += serializeDate(__variantValue!)
                } else {
                    __json += "null" 
                }
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithEveryTypeUnionExternal.")
        return []
    }
    public func clone() -> FooObjectWithEveryTypeUnionExternal {
        switch(self) {
            case .object(let __variantValue):
                
                return .object(__variantValue.clone())
            case .array(let __variantValue):
                var __variantValueCloned: [String] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement)
                }
                return .array(__variantValueCloned)
            case .boolean(let __variantValue):
                
                return .boolean(__variantValue)
            case .nullableTimestamp(let __variantValue):
                
                return .nullableTimestamp(__variantValue)
        }
    }
}

public struct FooObjectWithEveryTypeUnionExternalObject: ArriClientModel {
    public var id: String = ""
    public var content: String = ""
    public init(
        id: String,
        content: String
    ) {
            self.id = id
            self.content = content
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.content = json["content"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"content\":"
        __json += serializeString(input: self.content)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "content", value: self.content))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeUnionExternalObject {

        return FooObjectWithEveryTypeUnionExternalObject(
            id: self.id,
            content: self.content
        )
    }
    
}
    

public enum FooObjectWithEveryTypeUnionInternal: ArriClientModel {
    case rectangle(FooObjectWithEveryTypeUnionInternalRectangle)
    case circle(FooObjectWithEveryTypeUnionInternalCircle)
    public init() {
        self = .rectangle(FooObjectWithEveryTypeUnionInternalRectangle())
    }
    public init(json: JSON) {
        let __tag = json["shape"].string ?? ""
        switch (__tag) {
            case "rectangle":
                self = .rectangle(FooObjectWithEveryTypeUnionInternalRectangle(json: json))
                break
            case "circle":
                self = .circle(FooObjectWithEveryTypeUnionInternalCircle(json: json))
                break
            default:
                self = .rectangle(FooObjectWithEveryTypeUnionInternalRectangle())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .rectangle(let __innerVal):
                return __innerVal.toJSONString()
            case .circle(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .rectangle(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .circle(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooObjectWithEveryTypeUnionInternal {
        switch(self) {
            case .rectangle(let __innerVal):
                return .rectangle(__innerVal.clone())
            case .circle(let __innerVal):
                return .circle(__innerVal.clone())
        }
    }
}

public struct FooObjectWithEveryTypeUnionInternalRectangle: ArriClientModel {
    let shape: String = "rectangle"
    public var width: Float64 = 0.0
    public var height: Float64 = 0.0
    public init(
        width: Float64,
        height: Float64
    ) {
            self.width = width
            self.height = height
    }
    public init() {}
    public init(json: JSON) {
        self.width = json["width"].double ?? 0.0
        self.height = json["height"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"rectangle\""
        __json += ",\"width\":"
        __json += "\(self.width)"
        __json += ",\"height\":"
        __json += "\(self.height)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "rectangle"))
        __queryParts.append(URLQueryItem(name: "width", value: "\(self.width)"))
        __queryParts.append(URLQueryItem(name: "height", value: "\(self.height)"))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeUnionInternalRectangle {

        return FooObjectWithEveryTypeUnionInternalRectangle(
            width: self.width,
            height: self.height
        )
    }
    
}
    

public struct FooObjectWithEveryTypeUnionInternalCircle: ArriClientModel {
    let shape: String = "circle"
    public var radius: Float64 = 0.0
    public init(
        radius: Float64
    ) {
            self.radius = radius
    }
    public init() {}
    public init(json: JSON) {
        self.radius = json["radius"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"circle\""
        __json += ",\"radius\":"
        __json += "\(self.radius)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "circle"))
        __queryParts.append(URLQueryItem(name: "radius", value: "\(self.radius)"))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeUnionInternalCircle {

        return FooObjectWithEveryTypeUnionInternalCircle(
            radius: self.radius
        )
    }
    
}
    

public enum FooObjectWithEveryTypeUnionAdjacent: ArriClientModel {
    case object(FooObjectWithEveryTypeUnionAdjacentObject)
    case array([String])
    case boolean(Bool)
    case nullableTimestamp(Date?)
    public init() {
        self = .object(FooObjectWithEveryTypeUnionAdjacentObject())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "object":
                var __variantValue: FooObjectWithEveryTypeUnionAdjacentObject
                __variantValue = FooObjectWithEveryTypeUnionAdjacentObject(json: json["data"])
                self = .object(__variantValue)
                break
            case "array":
                var __variantValue: [String]
                __variantValue = []
            for __variantValueJsonElement in json["data"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .array(__variantValue)
                break
            case "boolean":
                var __variantValue: Bool
                __variantValue = json["data"].bool ?? false
                self = .boolean(__variantValue)
                break
            case "nullable-timestamp":
                var __variantValue: Date?
                if json["data"].string != nil {
                    __variantValue = parseDate(json["data"].string ?? "")
                }
                self = .nullableTimestamp(__variantValue)
                break
            default:
                self = .object(FooObjectWithEveryTypeUnionAdjacentObject())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .object(let __variantValue):
                __json += "\"kind\":\"object\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .array(let __variantValue):
                __json += "\"kind\":\"array\",\"data\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                break
            case .boolean(let __variantValue):
                __json += "\"kind\":\"boolean\",\"data\":"
                __json += "\(__variantValue)"
                break
            case .nullableTimestamp(let __variantValue):
                __json += "\"kind\":\"nullable-timestamp\",\"data\":"
                if __variantValue != nil {
                    __json += serializeDate(__variantValue!)
                } else {
                    __json += "null" 
                }
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithEveryTypeUnionAdjacent.")
        return []
    }
    public func clone() -> FooObjectWithEveryTypeUnionAdjacent {
        switch(self) {
            case .object(let __variantValue):
                
                return .object(__variantValue.clone())
            case .array(let __variantValue):
                var __variantValueCloned: [String] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement)
                }
                return .array(__variantValueCloned)
            case .boolean(let __variantValue):
                
                return .boolean(__variantValue)
            case .nullableTimestamp(let __variantValue):
                
                return .nullableTimestamp(__variantValue)
        }
    }
}

public struct FooObjectWithEveryTypeUnionAdjacentObject: ArriClientModel {
    public var id: String = ""
    public var content: String = ""
    public init(
        id: String,
        content: String
    ) {
            self.id = id
            self.content = content
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.content = json["content"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"content\":"
        __json += serializeString(input: self.content)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "content", value: self.content))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeUnionAdjacentObject {

        return FooObjectWithEveryTypeUnionAdjacentObject(
            id: self.id,
            content: self.content
        )
    }
    
}
    

public struct FooObjectWithEveryTypeNestedObject: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public var data: FooObjectWithEveryTypeNestedObjectData = FooObjectWithEveryTypeNestedObjectData()
    public init(
        id: String,
        timestamp: Date,
        data: FooObjectWithEveryTypeNestedObjectData
    ) {
            self.id = id
            self.timestamp = timestamp
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.data = FooObjectWithEveryTypeNestedObjectData(json: json["data"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += ",\"data\":"
        __json += self.data.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryTypeNestedObject/data.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeNestedObject {

        return FooObjectWithEveryTypeNestedObject(
            id: self.id,
            timestamp: self.timestamp,
            data: self.data.clone()
        )
    }
    
}
    
public struct FooObjectWithEveryTypeNestedObjectData: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public var data: FooObjectWithEveryTypeNestedObjectDataData = FooObjectWithEveryTypeNestedObjectDataData()
    public init(
        id: String,
        timestamp: Date,
        data: FooObjectWithEveryTypeNestedObjectDataData
    ) {
            self.id = id
            self.timestamp = timestamp
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.data = FooObjectWithEveryTypeNestedObjectDataData(json: json["data"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += ",\"data\":"
        __json += self.data.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryTypeNestedObjectData/data.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeNestedObjectData {

        return FooObjectWithEveryTypeNestedObjectData(
            id: self.id,
            timestamp: self.timestamp,
            data: self.data.clone()
        )
    }
    
}
    
public struct FooObjectWithEveryTypeNestedObjectDataData: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public init(
        id: String,
        timestamp: Date
    ) {
            self.id = id
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeNestedObjectDataData {

        return FooObjectWithEveryTypeNestedObjectDataData(
            id: self.id,
            timestamp: self.timestamp
        )
    }
    
}
    

public struct FooObjectWithEveryTypeNestedArrayElementElement: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public init(
        id: String,
        timestamp: Date
    ) {
            self.id = id
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryTypeNestedArrayElementElement {

        return FooObjectWithEveryTypeNestedArrayElementElement(
            id: self.id,
            timestamp: self.timestamp
        )
    }
    
}
    

public struct FooFailingStreamItem: ArriClientModel {
    public var index: UInt32 = 0
    public var fail: Bool = false
    public init(
        index: UInt32,
        fail: Bool
    ) {
            self.index = index
            self.fail = fail
    }
    public init() {}
    public init(json: JSON) {
        self.index = json["index"].uInt32 ?? 0
        self.fail = json["fail"].bool ?? false
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"index\":"
        __json += "\(self.index)"
        __json += ",\"fail\":"
        __json += "\(self.fail)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "index", value: "\(self.index)"))
        __queryParts.append(URLQueryItem(name: "fail", value: "\(self.fail)"))
        return __queryParts
    }
    public func clone() -> FooFailingStreamItem {

        return FooFailingStreamItem(
            index: self.index,
            fail: self.fail
        )
    }
    
}
    

public struct FooEchoUntilCancelledItem: ArriClientModel {
    public var index: UInt32 = 0
    public init(
        index: UInt32
    ) {
            self.index = index
    }
    public init() {}
    public init(json: JSON) {
        self.index = json["index"].uInt32 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"index\":"
        __json += "\(self.index)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "index", value: "\(self.index)"))
        return __queryParts
    }
    public func clone() -> FooEchoUntilCancelledItem {

        return FooEchoUntilCancelledItem(
            index: self.index
        )
    }
    
}
    

public struct FooGetCallStatusParams: ArriClientModel {
    public var trackingId: String = ""
    public init(
        trackingId: String
    ) {
            self.trackingId = trackingId
    }
    public init() {}
    public init(json: JSON) {
        self.trackingId = json["trackingId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"trackingId\":"
        __json += serializeString(input: self.trackingId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "trackingId", value: self.trackingId))
        return __queryParts
    }
    public func clone() -> FooGetCallStatusParams {

        return FooGetCallStatusParams(
            trackingId: self.trackingId
        )
    }
    
}
    

public struct FooGetCallStatusResponse: ArriClientModel {
    public var status: FooGetCallStatusResponseStatus = FooGetCallStatusResponseStatus.unknown
    public init(
        status: FooGetCallStatusResponseStatus
    ) {
            self.status = status
    }
    public init() {}
    public init(json: JSON) {
        self.status = FooGetCallStatusResponseStatus(serialValue: json["status"].string ?? "")
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"status\":"
        __json += "\"\(self.status.serialValue())\""
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "status", value: self.status.serialValue()))
        return __queryParts
    }
    public func clone() -> FooGetCallStatusResponse {

        return FooGetCallStatusResponse(
            status: self.status
        )
    }
    
}
    
public enum FooGetCallStatusResponseStatus: ArriClientEnum {
    case unknown
    case running
    case aborted
    case completed
    public init() {
        self = .unknown
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "unknown":
                self = .unknown
                break;
            case "running":
                self = .running
                break;
            case "aborted":
                self = .aborted
                break;
            case "completed":
                self = .completed
                break;
            default:
                self = .unknown
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .unknown:
                return "unknown"
            case .running:
                return "running"
            case .aborted:
                return "aborted"
            case .completed:
                return "completed"
        }
    }
}
public enum FooDiscriminatorWithEmptyObject: ArriClientModel {
    case empty(FooDiscriminatorWithEmptyObjectEmpty)
    case notEmpty(FooDiscriminatorWithEmptyObjectNotEmpty)
    public init() {
        self = .empty(FooDiscriminatorWithEmptyObjectEmpty())
    }
    public init(json: JSON) {
        let __tag = json["type"].string ?? ""
        switch (__tag) {
            case "EMPTY":
                self = .empty(FooDiscriminatorWithEmptyObjectEmpty(json: json))
                break
            case "NOT_EMPTY":
                self = .notEmpty(FooDiscriminatorWithEmptyObjectNotEmpty(json: json))
                break
            default:
                self = .empty(FooDiscriminatorWithEmptyObjectEmpty())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .empty(let __innerVal):
                return __innerVal.toJSONString()
            case .notEmpty(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .empty(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .notEmpty(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooDiscriminatorWithEmptyObject {
        switch(self) {
            case .empty(let __innerVal):
                return .empty(__innerVal.clone())
            case .notEmpty(let __innerVal):
                return .notEmpty(__innerVal.clone())
        }
    }
}

public struct FooDiscriminatorWithEmptyObjectEmpty: ArriClientModel {
    let type: String = "EMPTY"
    public init(

    ) {

    }
    
    public init(json: JSON) {

    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"type\":\"EMPTY\""
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "type", value: "EMPTY"))
        return __queryParts
    }
    public func clone() -> FooDiscriminatorWithEmptyObjectEmpty {

        return FooDiscriminatorWithEmptyObjectEmpty(

        )
    }
    
}
    

public struct FooDiscriminatorWithEmptyObjectNotEmpty: ArriClientModel {
    let type: String = "NOT_EMPTY"
    public var foo: String = ""
    public var bar: Float64 = 0.0
    public var baz: Bool = false
    public init(
        foo: String,
        bar: Float64,
        baz: Bool
    ) {
            self.foo = foo
            self.bar = bar
            self.baz = baz
    }
    public init() {}
    public init(json: JSON) {
        self.foo = json["foo"].string ?? ""
        self.bar = json["bar"].double ?? 0.0
        self.baz = json["baz"].bool ?? false
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"type\":\"NOT_EMPTY\""
        __json += ",\"foo\":"
        __json += serializeString(input: self.foo)
        __json += ",\"bar\":"
        __json += "\(self.bar)"
        __json += ",\"baz\":"
        __json += "\(self.baz)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "type", value: "NOT_EMPTY"))
        __queryParts.append(URLQueryItem(name: "foo", value: self.foo))
        __queryParts.append(URLQueryItem(name: "bar", value: "\(self.bar)"))
        __queryParts.append(URLQueryItem(name: "baz", value: "\(self.baz)"))
        return __queryParts
    }
    public func clone() -> FooDiscriminatorWithEmptyObjectNotEmpty {

        return FooDiscriminatorWithEmptyObjectNotEmpty(
            foo: self.foo,
            bar: self.bar,
            baz: self.baz
        )
    }
    
}
    

public struct FooSendErrorParams: ArriClientModel {
    public var code: String = ""
    public var message: String = ""
    public var data: JSON?
    public init(
        code: String,
        message: String,
        data: JSON?
    ) {
            self.code = code
            self.message = message
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.code = json["code"].string ?? ""
        self.message = json["message"].string ?? ""
        if json["data"].exists() {
            self.data = json["data"]
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"code\":"
        __json += serializeString(input: self.code)
        __json += ",\"message\":"
        __json += serializeString(input: self.message)
        if self.data != nil {
                    __json += ",\"data\":"
        __json += serializeAny(input: self.data!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "code", value: self.code))
        __queryParts.append(URLQueryItem(name: "message", value: self.message))
        print("[WARNING] any's cannot be serialized to query params. Skipping field at /SendErrorParams/data.")
        return __queryParts
    }
    public func clone() -> FooSendErrorParams {

        return FooSendErrorParams(
            code: self.code,
            message: self.message,
            data: self.data
        )
    }
    
}
    

public struct FooObjectWithKebabCaseKeys: ArriClientModel {
    public var createdAt: Date = Date(timeIntervalSince1970: 0)
    public var displayName: String = ""
    public var phoneNumber: String?
    public var externalEvent: FooObjectWithKebabCaseKeysExternalEvent?
    public var internalEvent: FooObjectWithKebabCaseKeysInternalEvent = FooObjectWithKebabCaseKeysInternalEvent()
    public var adjacentEvent: FooObjectWithKebabCaseKeysAdjacentEvent = FooObjectWithKebabCaseKeysAdjacentEvent()
    public var emailAddress: String?
    public var isAdmin: Bool?
    public init(
        createdAt: Date,
        displayName: String,
        phoneNumber: String?,
        externalEvent: FooObjectWithKebabCaseKeysExternalEvent?,
        internalEvent: FooObjectWithKebabCaseKeysInternalEvent,
        adjacentEvent: FooObjectWithKebabCaseKeysAdjacentEvent,
        emailAddress: String?,
        isAdmin: Bool?
    ) {
            self.createdAt = createdAt
            self.displayName = displayName
            self.phoneNumber = phoneNumber
            self.externalEvent = externalEvent
            self.internalEvent = internalEvent
            self.adjacentEvent = adjacentEvent
            self.emailAddress = emailAddress
            self.isAdmin = isAdmin
    }
    public init() {}
    public init(json: JSON) {
        self.createdAt = parseDate(json["created-at"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.displayName = json["display-name"].string ?? ""
        if json["phone-number"].string != nil {
            self.phoneNumber = json["phone-number"].string
        }
        if json["external-event"].dictionary != nil {
                    self.externalEvent = FooObjectWithKebabCaseKeysExternalEvent(json: json["external-event"])
                }
        self.internalEvent = FooObjectWithKebabCaseKeysInternalEvent(json: json["internal-event"])
        self.adjacentEvent = FooObjectWithKebabCaseKeysAdjacentEvent(json: json["adjacent-event"])
        if json["email-address"].exists() {
            self.emailAddress = json["email-address"].string    
        }
        if json["is-admin"].exists() {
                    self.isAdmin = json["is-admin"].bool
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"created-at\":"
        __json += serializeDate(self.createdAt)
        __json += ",\"display-name\":"
        __json += serializeString(input: self.displayName)
        __json += ",\"phone-number\":"
        if self.phoneNumber != nil {
                    __json += serializeString(input: self.phoneNumber!)
                } else {
                    __json += "null" 
                }
        __json += ",\"external-event\":"
        if self.externalEvent != nil {
                    __json += self.externalEvent!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"internal-event\":"
        __json += self.internalEvent.toJSONString()
        __json += ",\"adjacent-event\":"
        __json += self.adjacentEvent.toJSONString()
        if self.emailAddress != nil {
                    __json += ",\"email-address\":"
        __json += serializeString(input: self.emailAddress!)
        }
        if self.isAdmin != nil {
                    __json += ",\"is-admin\":"
__json += "\(self.isAdmin!)"
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "created-at", value: serializeDate(self.createdAt, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "display-name", value: self.displayName))
        if self.phoneNumber != nil {
                    __queryParts.append(URLQueryItem(name: "phone-number", value: self.phoneNumber!))
                } else {
                    __queryParts.append(URLQueryItem(name: "phone-number", value: "null")) 
                }
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithKebabCaseKeys/external-event.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithKebabCaseKeys/internal-event.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithKebabCaseKeys/adjacent-event.")
        if self.emailAddress != nil {
                    __queryParts.append(URLQueryItem(name: "email-address", value: self.emailAddress!))
                }
        if self.isAdmin != nil {
                    __queryParts.append(URLQueryItem(name: "is-admin", value: "\(self.isAdmin!)"))
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithKebabCaseKeys {



        return FooObjectWithKebabCaseKeys(
            createdAt: self.createdAt,
            displayName: self.displayName,
            phoneNumber: self.phoneNumber,
            externalEvent: self.externalEvent?.clone(),
            internalEvent: self.internalEvent.clone(),
            adjacentEvent: self.adjacentEvent.clone(),
            emailAddress: self.emailAddress,
            isAdmin: self.isAdmin
        )
    }
    
}
    
public enum FooObjectWithKebabCaseKeysExternalEvent: ArriClientModel {
    case userCreated(FooObjectWithKebabCaseKeysExternalEventUserCreated)
    case userUpdated(FooObjectWithKebabCaseKeysExternalEventUserUpdated)
    case userDeleted(FooObjectWithKebabCaseKeysExternalEventUserDeleted)
    public init() {
        self = .userCreated(FooObjectWithKebabCaseKeysExternalEventUserCreated())
    }
    public init(json: JSON) {
        if json["user-created"].exists() {
                var __variantValue: FooObjectWithKebabCaseKeysExternalEventUserCreated
                __variantValue = FooObjectWithKebabCaseKeysExternalEventUserCreated(json: json["user-created"])
                self = .userCreated(__variantValue)
        } else if json["user-updated"].exists() {
                var __variantValue: FooObjectWithKebabCaseKeysExternalEventUserUpdated
                __variantValue = FooObjectWithKebabCaseKeysExternalEventUserUpdated(json: json["user-updated"])
                self = .userUpdated(__variantValue)
        } else if json["user-deleted"].exists() {
                var __variantValue: FooObjectWithKebabCaseKeysExternalEventUserDeleted
                __variantValue = FooObjectWithKebabCaseKeysExternalEventUserDeleted(json: json["user-deleted"])
                self = .userDeleted(__variantValue)
        } else {
            self = .userCreated(FooObjectWithKebabCaseKeysExternalEventUserCreated())
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .userCreated(let __variantValue):
                __json += "\"user-created\":"
                __json += __variantValue.toJSONString()
                break
            case .userUpdated(let __variantValue):
                __json += "\"user-updated\":"
                __json += __variantValue.toJSONString()
                break
            case .userDeleted(let __variantValue):
                __json += "\"user-deleted\":"
                __json += __variantValue.toJSONString()
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithKebabCaseKeysExternalEvent.")
        return []
    }
    public func clone() -> FooObjectWithKebabCaseKeysExternalEvent {
        switch(self) {
            case .userCreated(let __variantValue):
                
                return .userCreated(__variantValue.clone())
            case .userUpdated(let __variantValue):
                
                return .userUpdated(__variantValue.clone())
            case .userDeleted(let __variantValue):
                
                return .userDeleted(__variantValue.clone())
        }
    }
}

public struct FooObjectWithKebabCaseKeysExternalEventUserCreated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user-id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user-id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user-id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithKebabCaseKeysExternalEventUserCreated {

        return FooObjectWithKebabCaseKeysExternalEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithKebabCaseKeysExternalEventUserUpdated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user-id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user-id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user-id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithKebabCaseKeysExternalEventUserUpdated {

        return FooObjectWithKebabCaseKeysExternalEventUserUpdated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithKebabCaseKeysExternalEventUserDeleted: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user-id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user-id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user-id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithKebabCaseKeysExternalEventUserDeleted {

        return FooObjectWithKebabCaseKeysExternalEventUserDeleted(
            userId: self.userId
        )
    }
    
}
    

public enum FooObjectWithKebabCaseKeysInternalEvent: ArriClientModel {
    case userCreated(FooObjectWithKebabCaseKeysInternalEventUserCreated)
    case userUpdated(FooObjectWithKebabCaseKeysInternalEventUserUpdated)
    public init() {
        self = .userCreated(FooObjectWithKebabCaseKeysInternalEventUserCreated())
    }
    public init(json: JSON) {
        let __tag = json["event-type"].string ?? ""
        switch (__tag) {
            case "user-created":
                self = .userCreated(FooObjectWithKebabCaseKeysInternalEventUserCreated(json: json))
                break
            case "user-updated":
                self = .userUpdated(FooObjectWithKebabCaseKeysInternalEventUserUpdated(json: json))
                break
            default:
                self = .userCreated(FooObjectWithKebabCaseKeysInternalEventUserCreated())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .userCreated(let __innerVal):
                return __innerVal.toJSONString()
            case .userUpdated(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .userCreated(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .userUpdated(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooObjectWithKebabCaseKeysInternalEvent {
        switch(self) {
            case .userCreated(let __innerVal):
                return .userCreated(__innerVal.clone())
            case .userUpdated(let __innerVal):
                return .userUpdated(__innerVal.clone())
        }
    }
}

public struct FooObjectWithKebabCaseKeysInternalEventUserCreated: ArriClientModel {
    let eventType: String = "user-created"
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user-id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"event-type\":\"user-created\""
        __json += ",\"user-id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "event-type", value: "user-created"))
        __queryParts.append(URLQueryItem(name: "user-id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithKebabCaseKeysInternalEventUserCreated {

        return FooObjectWithKebabCaseKeysInternalEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithKebabCaseKeysInternalEventUserUpdated: ArriClientModel {
    let eventType: String = "user-updated"
    public var userId: String = ""
    public var updatedAt: Date?
    public init(
        userId: String,
        updatedAt: Date?
    ) {
            self.userId = userId
            self.updatedAt = updatedAt
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user-id"].string ?? ""
        if json["updated-at"].exists() {
                    self.updatedAt = parseDate(json["updated-at"].string ?? "")
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"event-type\":\"user-updated\""
        __json += ",\"user-id\":"
        __json += serializeString(input: self.userId)
        if self.updatedAt != nil {
                    __json += ",\"updated-at\":"
        __json += serializeDate(self.updatedAt!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "event-type", value: "user-updated"))
        __queryParts.append(URLQueryItem(name: "user-id", value: self.userId))
        if self.updatedAt != nil {
                    __queryParts.append(URLQueryItem(name: "updated-at", value: serializeDate(self.updatedAt!, withQuotes: false)))
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithKebabCaseKeysInternalEventUserUpdated {

        return FooObjectWithKebabCaseKeysInternalEventUserUpdated(
            userId: self.userId,
            updatedAt: self.updatedAt
        )
    }
    
}
    

public enum FooObjectWithKebabCaseKeysAdjacentEvent: ArriClientModel {
    case userCreated(FooObjectWithKebabCaseKeysAdjacentEventUserCreated)
    case userUpdated(String)
    public init() {
        self = .userCreated(FooObjectWithKebabCaseKeysAdjacentEventUserCreated())
    }
    public init(json: JSON) {
        let __tag = json["event-type"].string ?? ""
        switch (__tag) {
            case "user-created":
                var __variantValue: FooObjectWithKebabCaseKeysAdjacentEventUserCreated
                __variantValue = FooObjectWithKebabCaseKeysAdjacentEventUserCreated(json: json["event-data"])
                self = .userCreated(__variantValue)
                break
            case "user-updated":
                var __variantValue: String
                __variantValue = json["event-data"].string ?? ""
                self = .userUpdated(__variantValue)
                break
            default:
                self = .userCreated(FooObjectWithKebabCaseKeysAdjacentEventUserCreated())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .userCreated(let __variantValue):
                __json += "\"event-type\":\"user-created\",\"event-data\":"
                __json += __variantValue.toJSONString()
                break
            case .userUpdated(let __variantValue):
                __json += "\"event-type\":\"user-updated\",\"event-data\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithKebabCaseKeysAdjacentEvent.")
        return []
    }
    public func clone() -> FooObjectWithKebabCaseKeysAdjacentEvent {
        switch(self) {
            case .userCreated(let __variantValue):
                
                return .userCreated(__variantValue.clone())
            case .userUpdated(let __variantValue):
                
                return .userUpdated(__variantValue)
        }
    }
}

public struct FooObjectWithKebabCaseKeysAdjacentEventUserCreated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user-id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user-id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user-id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithKebabCaseKeysAdjacentEventUserCreated {

        return FooObjectWithKebabCaseKeysAdjacentEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithEveryNullableType: ArriClientModel {
    public var any: JSON = JSON(parseJSON: "null")
    public var boolean: Bool?
    public var string: String?
    public var timestamp: Date?
    public var float32: Float32?
    public var float64: Float64?
    public var int8: Int8?
    public var uint8: UInt8?
    public var int16: Int16?
    public var uint16: UInt16?
    public var int32: Int32?
    public var uint32: UInt32?
    public var int64: Int64?
    public var uint64: UInt64?
    public var enumerator: FooObjectWithEveryNullableTypeEnumerator?
    public var array: [Bool?]?
    public var object: FooObjectWithEveryNullableTypeObject?
    public var record: Dictionary<String, UInt64?>?
    public var unionExternal: FooObjectWithEveryNullableTypeUnionExternal?
    public var unionInternal: FooObjectWithEveryNullableTypeUnionInternal?
    public var unionAdjacent: FooObjectWithEveryNullableTypeUnionAdjacent?
    public var nestedObject: FooObjectWithEveryNullableTypeNestedObject?
    public var nestedArray: [[FooObjectWithEveryNullableTypeNestedArrayElementElement?]?]?
    public init(
        any: JSON,
        boolean: Bool?,
        string: String?,
        timestamp: Date?,
        float32: Float32?,
        float64: Float64?,
        int8: Int8?,
        uint8: UInt8?,
        int16: Int16?,
        uint16: UInt16?,
        int32: Int32?,
        uint32: UInt32?,
        int64: Int64?,
        uint64: UInt64?,
        enumerator: FooObjectWithEveryNullableTypeEnumerator?,
        array: [Bool?]?,
        object: FooObjectWithEveryNullableTypeObject?,
        record: Dictionary<String, UInt64?>?,
        unionExternal: FooObjectWithEveryNullableTypeUnionExternal?,
        unionInternal: FooObjectWithEveryNullableTypeUnionInternal?,
        unionAdjacent: FooObjectWithEveryNullableTypeUnionAdjacent?,
        nestedObject: FooObjectWithEveryNullableTypeNestedObject?,
        nestedArray: [[FooObjectWithEveryNullableTypeNestedArrayElementElement?]?]?
    ) {
            self.any = any
            self.boolean = boolean
            self.string = string
            self.timestamp = timestamp
            self.float32 = float32
            self.float64 = float64
            self.int8 = int8
            self.uint8 = uint8
            self.int16 = int16
            self.uint16 = uint16
            self.int32 = int32
            self.uint32 = uint32
            self.int64 = int64
            self.uint64 = uint64
            self.enumerator = enumerator
            self.array = array
            self.object = object
            self.record = record
            self.unionExternal = unionExternal
            self.unionInternal = unionInternal
            self.unionAdjacent = unionAdjacent
            self.nestedObject = nestedObject
            self.nestedArray = nestedArray
    }
    public init() {}
    public init(json: JSON) {
        if json["any"].exists() {
            self.any = json["any"]
        }
        if json["boolean"].bool != nil {
                    self.boolean = json["boolean"].bool
                }
        if json["string"].string != nil {
            self.string = json["string"].string
        }
        if json["timestamp"].string != nil {
                    self.timestamp = parseDate(json["timestamp"].string ?? "")
                }
        if json["float32"].float != nil {
                    self.float32 = json["float32"].float
                }
        if json["float64"].double != nil {
                    self.float64 = json["float64"].double
                }
        if json["int8"].int8 != nil {
                    self.int8 = json["int8"].int8
                }
        if json["uint8"].uInt8 != nil {
                    self.uint8 = json["uint8"].uInt8
                }
        if json["int16"].int16 != nil {
                    self.int16 = json["int16"].int16
                }
        if json["uint16"].uInt16 != nil {
                    self.uint16 = json["uint16"].uInt16
                }
        if json["int32"].int32 != nil {
                    self.int32 = json["int32"].int32
                }
        if json["uint32"].uInt32 != nil {
                    self.uint32 = json["uint32"].uInt32
                }
        if json["int64"].string != nil {
                    self.int64 = Int64(json["int64"].string ?? "0")
                }
        if json["uint64"].string != nil {
                    self.uint64 = UInt64(json["uint64"].string ?? "0")
                }
        if json["enumerator"].string != nil {
                    self.enumerator = FooObjectWithEveryNullableTypeEnumerator(serialValue: json["enumerator"].string ?? "")
                }
        if json["array"].array != nil {
        self.array = []
            for __arrayJsonElement in json["array"].array ?? [] {
                var __arrayJsonElementValue: Bool?
                        if __arrayJsonElement.bool != nil {
                    __arrayJsonElementValue = __arrayJsonElement.bool
                }
                self.array!.append(__arrayJsonElementValue)
            }
                }
        if json["object"].dictionary != nil {
                    self.object = FooObjectWithEveryNullableTypeObject(json: json["object"])
                }
        if json["record"].dictionary != nil {
        self.record = Dictionary()
            for (__key, __value) in json["record"].dictionary ?? Dictionary() {
                var __parsedValue: UInt64?
                        if __value.string != nil {
                    __parsedValue = UInt64(__value.string ?? "0")
                }
                self.record![__key] = __parsedValue            
            }
                }
        if json["unionExternal"].dictionary != nil {
                    self.unionExternal = FooObjectWithEveryNullableTypeUnionExternal(json: json["unionExternal"])
                }
        if json["unionInternal"].dictionary != nil {
                    self.unionInternal = FooObjectWithEveryNullableTypeUnionInternal(json: json["unionInternal"])
                }
        if json["unionAdjacent"].dictionary != nil {
                    self.unionAdjacent = FooObjectWithEveryNullableTypeUnionAdjacent(json: json["unionAdjacent"])
                }
        if json["nestedObject"].dictionary != nil {
                    self.nestedObject = FooObjectWithEveryNullableTypeNestedObject(json: json["nestedObject"])
                }
        if json["nestedArray"].array != nil {
        self.nestedArray = []
            for __nestedArrayJsonElement in json["nestedArray"].array ?? [] {
                var __nestedArrayJsonElementValue: [FooObjectWithEveryNullableTypeNestedArrayElementElement?]?
                        if __nestedArrayJsonElement.array != nil {
        __nestedArrayJsonElementValue = []
            for __elementJsonElement in __nestedArrayJsonElement.array ?? [] {
                var __elementJsonElementValue: FooObjectWithEveryNullableTypeNestedArrayElementElement?
                        if __elementJsonElement.dictionary != nil {
                    __elementJsonElementValue = FooObjectWithEveryNullableTypeNestedArrayElementElement(json: __elementJsonElement)
                }
                __nestedArrayJsonElementValue!.append(__elementJsonElementValue)
            }
                }
                self.nestedArray!.append(__nestedArrayJsonElementValue)
            }
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"any\":"
        __json += serializeAny(input: self.any)
        __json += ",\"boolean\":"
        if self.boolean != nil {
                    __json += "\(self.boolean!)"
                } else {
                    __json += "null" 
                }
        __json += ",\"string\":"
        if self.string != nil {
                    __json += serializeString(input: self.string!)
                } else {
                    __json += "null" 
                }
        __json += ",\"timestamp\":"
        if self.timestamp != nil {
                    __json += serializeDate(self.timestamp!)
                } else {
                    __json += "null" 
                }
        __json += ",\"float32\":"
        if self.float32 != nil {
                    __json += "\(self.float32!)"
                } else {
                    __json += "null"
                }
        __json += ",\"float64\":"
        if self.float64 != nil {
                    __json += "\(self.float64!)"
                } else {
                    __json += "null"
                }
        __json += ",\"int8\":"
        if self.int8 != nil {
                    __json += "\(self.int8!)"
                } else {
                    __json += "null"
                }
        __json += ",\"uint8\":"
        if self.uint8 != nil {
                    __json += "\(self.uint8!)"
                } else {
                    __json += "null"
                }
        __json += ",\"int16\":"
        if self.int16 != nil {
                    __json += "\(self.int16!)"
                } else {
                    __json += "null"
                }
        __json += ",\"uint16\":"
        if self.uint16 != nil {
                    __json += "\(self.uint16!)"
                } else {
                    __json += "null"
                }
        __json += ",\"int32\":"
        if self.int32 != nil {
                    __json += "\(self.int32!)"
                } else {
                    __json += "null"
                }
        __json += ",\"uint32\":"
        if self.uint32 != nil {
                    __json += "\(self.uint32!)"
                } else {
                    __json += "null"
                }
        __json += ",\"int64\":"
        if self.int64 != nil {
                    __json += "\"\(self.int64!)\""
                } else {
                    __json += "null" 
                }
        __json += ",\"uint64\":"
        if self.uint64 != nil {
                    __json += "\"\(self.uint64!)\""
                } else {
                    __json += "null" 
                }
        __json += ",\"enumerator\":"
        if self.enumerator != nil {
                    __json += "\"\(self.enumerator!.serialValue())\""
                } else {
                    __json += "null" 
                }
        __json += ",\"array\":"
        if self.array != nil {
                           __json += "["
            for (__index, __element) in self.array!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        if __element != nil {
                    __json += "\(__element!)"
                } else {
                    __json += "null" 
                }
            }
            __json += "]"
                } else {
                    __json += "null" 
                }
        __json += ",\"object\":"
        if self.object != nil {
                    __json += self.object!.toJSONString()
                } else {
                    __json += "null" 
                }
        __json += ",\"record\":"
if self.record != nil {
                            __json += "{"
            for (__index, (__key, __value)) in self.record!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        if __value != nil {
                    __json += "\"\(__value!)\""
                } else {
                    __json += "null" 
                }
            }
            __json += "}"
                } else {
                    __json += "null" 
                }
        __json += ",\"unionExternal\":"
        if self.unionExternal != nil {
                    __json += self.unionExternal!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"unionInternal\":"
        if self.unionInternal != nil {
                    __json += self.unionInternal!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"unionAdjacent\":"
        if self.unionAdjacent != nil {
                    __json += self.unionAdjacent!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"nestedObject\":"
        if self.nestedObject != nil {
                    __json += self.nestedObject!.toJSONString()
                } else {
                    __json += "null" 
                }
        __json += ",\"nestedArray\":"
        if self.nestedArray != nil {
                           __json += "["
            for (__index, __element) in self.nestedArray!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        if __element != nil {
                           __json += "["
            for (__index, __element) in __element!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        if __element != nil {
                    __json += __element!.toJSONString()
                } else {
                    __json += "null" 
                }
            }
            __json += "]"
                } else {
                    __json += "null" 
                }
            }
            __json += "]"
                } else {
                    __json += "null" 
                }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        print("[WARNING] any's cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/any.")
        if self.boolean != nil {
                    __queryParts.append(URLQueryItem(name: "boolean", value: "\(self.boolean!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "boolean", value: "null")) 
                }
        if self.string != nil {
                    __queryParts.append(URLQueryItem(name: "string", value: self.string!))
                } else {
                    __queryParts.append(URLQueryItem(name: "string", value: "null")) 
                }
        if self.timestamp != nil {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp!, withQuotes: false)))
                } else {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: "null")) 
                }
        if self.float32 != nil {
                    __queryParts.append(URLQueryItem(name: "float32", value: "\(self.float32!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "float32", value: "null")) 
                }
        if self.float64 != nil {
                    __queryParts.append(URLQueryItem(name: "float64", value: "\(self.float64!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "float64", value: "null")) 
                }
        if self.int8 != nil {
                    __queryParts.append(URLQueryItem(name: "int8", value: "\(self.int8!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "int8", value: "null")) 
                }
        if self.uint8 != nil {
                    __queryParts.append(URLQueryItem(name: "uint8", value: "\(self.uint8!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "uint8", value: "null")) 
                }
        if self.int16 != nil {
                    __queryParts.append(URLQueryItem(name: "int16", value: "\(self.int16!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "int16", value: "null")) 
                }
        if self.uint16 != nil {
                    __queryParts.append(URLQueryItem(name: "uint16", value: "\(self.uint16!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "uint16", value: "null")) 
                }
        if self.int32 != nil {
                    __queryParts.append(URLQueryItem(name: "int32", value: "\(self.int32!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "int32", value: "null")) 
                }
        if self.uint32 != nil {
                    __queryParts.append(URLQueryItem(name: "uint32", value: "\(self.uint32!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "uint32", value: "null")) 
                }
        if self.int64 != nil {
                    __queryParts.append(URLQueryItem(name: "int64", value: "\(self.int64!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "int64", value: "null")) 
                }
        if self.uint64 != nil {
                    __queryParts.append(URLQueryItem(name: "uint64", value: "\(self.uint64!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "uint64", value: "null")) 
                }
        if self.enumerator != nil {
                    __queryParts.append(URLQueryItem(name: "enumerator", value: self.enumerator!.serialValue()))
                } else {
                    __queryParts.append(URLQueryItem(name: "enumerator", value: "null")) 
                }
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/array.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/object.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/record.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/unionExternal.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/unionInternal.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/unionAdjacent.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/nestedObject.")
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableType/nestedArray.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableType {
var __arrayCloned: [Bool?]?
                if self.array != nil {
                    __arrayCloned = []
                    for __arrayElement in self.array! {
                        
                        __arrayCloned!.append(__arrayElement)
                    }
                }

var __recordCloned: Dictionary<String, UInt64?>?
                    if self.record != nil {
                        __recordCloned = Dictionary()
                        for (__recordKey, __recordValue) in self.record! {
                            
                            __recordCloned![__recordKey] = __recordValue
                        }          
                    }




var __nestedArrayCloned: [[FooObjectWithEveryNullableTypeNestedArrayElementElement?]?]?
                if self.nestedArray != nil {
                    __nestedArrayCloned = []
                    for __nestedArrayElement in self.nestedArray! {
                        var __nestedArrayElementCloned: [FooObjectWithEveryNullableTypeNestedArrayElementElement?]?
                if __nestedArrayElement != nil {
                    __nestedArrayElementCloned = []
                    for __nestedArrayElementElement in __nestedArrayElement! {
                        
                        __nestedArrayElementCloned!.append(__nestedArrayElementElement?.clone())
                    }
                }
                        __nestedArrayCloned!.append(__nestedArrayElementCloned)
                    }
                }
        return FooObjectWithEveryNullableType(
            any: self.any,
            boolean: self.boolean,
            string: self.string,
            timestamp: self.timestamp,
            float32: self.float32,
            float64: self.float64,
            int8: self.int8,
            uint8: self.uint8,
            int16: self.int16,
            uint16: self.uint16,
            int32: self.int32,
            uint32: self.uint32,
            int64: self.int64,
            uint64: self.uint64,
            enumerator: self.enumerator,
            array: __arrayCloned,
            object: self.object?.clone(),
            record: __recordCloned,
            unionExternal: self.unionExternal?.clone(),
            unionInternal: self.unionInternal?.clone(),
            unionAdjacent: self.unionAdjacent?.clone(),
            nestedObject: self.nestedObject?.clone(),
            nestedArray: __nestedArrayCloned
        )
    }
    
}
    
public enum FooObjectWithEveryNullableTypeEnumerator: ArriClientEnum {
    case a
    case b
    case c
    public init() {
        self = .a
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "A":
                self = .a
                break;
            case "B":
                self = .b
                break;
            case "C":
                self = .c
                break;
            default:
                self = .a
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .a:
                return "A"
            case .b:
                return "B"
            case .c:
                return "C"
        }
    }
}
public struct FooObjectWithEveryNullableTypeObject: ArriClientModel {
    public var string: String?
    public var boolean: Bool?
    public var timestamp: Date?
    public init(
        string: String?,
        boolean: Bool?,
        timestamp: Date?
    ) {
            self.string = string
            self.boolean = boolean
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        if json["string"].string != nil {
            self.string = json["string"].string
        }
        if json["boolean"].bool != nil {
                    self.boolean = json["boolean"].bool
                }
        if json["timestamp"].string != nil {
                    self.timestamp = parseDate(json["timestamp"].string ?? "")
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"string\":"
        if self.string != nil {
                    __json += serializeString(input: self.string!)
                } else {
                    __json += "null" 
                }
        __json += ",\"boolean\":"
        if self.boolean != nil {
                    __json += "\(self.boolean!)"
                } else {
                    __json += "null" 
                }
        __json += ",\"timestamp\":"
        if self.timestamp != nil {
                    __json += serializeDate(self.timestamp!)
                } else {
                    __json += "null" 
                }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        if self.string != nil {
                    __queryParts.append(URLQueryItem(name: "string", value: self.string!))
                } else {
                    __queryParts.append(URLQueryItem(name: "string", value: "null")) 
                }
        if self.boolean != nil {
                    __queryParts.append(URLQueryItem(name: "boolean", value: "\(self.boolean!)"))
                } else {
                    __queryParts.append(URLQueryItem(name: "boolean", value: "null")) 
                }
        if self.timestamp != nil {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp!, withQuotes: false)))
                } else {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: "null")) 
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeObject {

        return FooObjectWithEveryNullableTypeObject(
            string: self.string,
            boolean: self.boolean,
            timestamp: self.timestamp
        )
    }
    
}
    

public enum FooObjectWithEveryNullableTypeUnionExternal: ArriClientModel {
    case object(FooObjectWithEveryNullableTypeUnionExternalObject)
    case array([String])
    case boolean(Bool)
    case nullableTimestamp(Date?)
    public init() {
        self = .object(FooObjectWithEveryNullableTypeUnionExternalObject())
    }
    public init(json: JSON) {
        if json["object"].exists() {
                var __variantValue: FooObjectWithEveryNullableTypeUnionExternalObject
                __variantValue = FooObjectWithEveryNullableTypeUnionExternalObject(json: json["object"])
                self = .object(__variantValue)
        } else if json["array"].exists() {
                var __variantValue: [String]
                __variantValue = []
            for __variantValueJsonElement in json["array"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .array(__variantValue)
        } else if json["boolean"].exists() {
                var __variantValue: Bool
                __variantValue = json["boolean"].bool ?? false
                self = .boolean(__variantValue)
        } else if json["nullable-timestamp"].exists() {
                var __variantValue: Date?
                if json["nullable-timestamp"].string != nil {
                    __variantValue = parseDate(json["nullable-timestamp"].string ?? "")
                }
                self = .nullableTimestamp(__variantValue)
        } else {
            self = .object(FooObjectWithEveryNullableTypeUnionExternalObject())
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .object(let __variantValue):
                __json += "\"object\":"
                __json += __variantValue.toJSONString()
                break
            case .array(let __variantValue):
                __json += "\"array\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                break
            case .boolean(let __variantValue):
                __json += "\"boolean\":"
                __json += "\(__variantValue)"
                break
            case .nullableTimestamp(let __variantValue):
                __json += "\"nullable-timestamp\":"
                if __variantValue != nil {
                    __json += serializeDate(__variantValue!)
                } else {
                    __json += "null" 
                }
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithEveryNullableTypeUnionExternal.")
        return []
    }
    public func clone() -> FooObjectWithEveryNullableTypeUnionExternal {
        switch(self) {
            case .object(let __variantValue):
                
                return .object(__variantValue.clone())
            case .array(let __variantValue):
                var __variantValueCloned: [String] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement)
                }
                return .array(__variantValueCloned)
            case .boolean(let __variantValue):
                
                return .boolean(__variantValue)
            case .nullableTimestamp(let __variantValue):
                
                return .nullableTimestamp(__variantValue)
        }
    }
}

public struct FooObjectWithEveryNullableTypeUnionExternalObject: ArriClientModel {
    public var id: String = ""
    public var content: String = ""
    public init(
        id: String,
        content: String
    ) {
            self.id = id
            self.content = content
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.content = json["content"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"content\":"
        __json += serializeString(input: self.content)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "content", value: self.content))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeUnionExternalObject {

        return FooObjectWithEveryNullableTypeUnionExternalObject(
            id: self.id,
            content: self.content
        )
    }
    
}
    

public enum FooObjectWithEveryNullableTypeUnionInternal: ArriClientModel {
    case rectangle(FooObjectWithEveryNullableTypeUnionInternalRectangle)
    case circle(FooObjectWithEveryNullableTypeUnionInternalCircle)
    public init() {
        self = .rectangle(FooObjectWithEveryNullableTypeUnionInternalRectangle())
    }
    public init(json: JSON) {
        let __tag = json["shape"].string ?? ""
        switch (__tag) {
            case "rectangle":
                self = .rectangle(FooObjectWithEveryNullableTypeUnionInternalRectangle(json: json))
                break
            case "circle":
                self = .circle(FooObjectWithEveryNullableTypeUnionInternalCircle(json: json))
                break
            default:
                self = .rectangle(FooObjectWithEveryNullableTypeUnionInternalRectangle())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .rectangle(let __innerVal):
                return __innerVal.toJSONString()
            case .circle(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .rectangle(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .circle(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooObjectWithEveryNullableTypeUnionInternal {
        switch(self) {
            case .rectangle(let __innerVal):
                return .rectangle(__innerVal.clone())
            case .circle(let __innerVal):
                return .circle(__innerVal.clone())
        }
    }
}

public struct FooObjectWithEveryNullableTypeUnionInternalRectangle: ArriClientModel {
    let shape: String = "rectangle"
    public var width: Float64 = 0.0
    public var height: Float64 = 0.0
    public init(
        width: Float64,
        height: Float64
    ) {
            self.width = width
            self.height = height
    }
    public init() {}
    public init(json: JSON) {
        self.width = json["width"].double ?? 0.0
        self.height = json["height"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"rectangle\""
        __json += ",\"width\":"
        __json += "\(self.width)"
        __json += ",\"height\":"
        __json += "\(self.height)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "rectangle"))
        __queryParts.append(URLQueryItem(name: "width", value: "\(self.width)"))
        __queryParts.append(URLQueryItem(name: "height", value: "\(self.height)"))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeUnionInternalRectangle {

        return FooObjectWithEveryNullableTypeUnionInternalRectangle(
            width: self.width,
            height: self.height
        )
    }
    
}
    

public struct FooObjectWithEveryNullableTypeUnionInternalCircle: ArriClientModel {
    let shape: String = "circle"
    public var radius: Float64 = 0.0
    public init(
        radius: Float64
    ) {
            self.radius = radius
    }
    public init() {}
    public init(json: JSON) {
        self.radius = json["radius"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"circle\""
        __json += ",\"radius\":"
        __json += "\(self.radius)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "circle"))
        __queryParts.append(URLQueryItem(name: "radius", value: "\(self.radius)"))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeUnionInternalCircle {

        return FooObjectWithEveryNullableTypeUnionInternalCircle(
            radius: self.radius
        )
    }
    
}
    

public enum FooObjectWithEveryNullableTypeUnionAdjacent: ArriClientModel {
    case object(FooObjectWithEveryNullableTypeUnionAdjacentObject)
    case array([String])
    case boolean(Bool)
    case nullableTimestamp(Date?)
    public init() {
        self = .object(FooObjectWithEveryNullableTypeUnionAdjacentObject())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "object":
                var __variantValue: FooObjectWithEveryNullableTypeUnionAdjacentObject
                __variantValue = FooObjectWithEveryNullableTypeUnionAdjacentObject(json: json["data"])
                self = .object(__variantValue)
                break
            case "array":
                var __variantValue: [String]
                __variantValue = []
            for __variantValueJsonElement in json["data"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .array(__variantValue)
                break
            case "boolean":
                var __variantValue: Bool
                __variantValue = json["data"].bool ?? false
                self = .boolean(__variantValue)
                break
            case "nullable-timestamp":
                var __variantValue: Date?
                if json["data"].string != nil {
                    __variantValue = parseDate(json["data"].string ?? "")
                }
                self = .nullableTimestamp(__variantValue)
                break
            default:
                self = .object(FooObjectWithEveryNullableTypeUnionAdjacentObject())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .object(let __variantValue):
                __json += "\"kind\":\"object\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .array(let __variantValue):
                __json += "\"kind\":\"array\",\"data\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                break
            case .boolean(let __variantValue):
                __json += "\"kind\":\"boolean\",\"data\":"
                __json += "\(__variantValue)"
                break
            case .nullableTimestamp(let __variantValue):
                __json += "\"kind\":\"nullable-timestamp\",\"data\":"
                if __variantValue != nil {
                    __json += serializeDate(__variantValue!)
                } else {
                    __json += "null" 
                }
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithEveryNullableTypeUnionAdjacent.")
        return []
    }
    public func clone() -> FooObjectWithEveryNullableTypeUnionAdjacent {
        switch(self) {
            case .object(let __variantValue):
                
                return .object(__variantValue.clone())
            case .array(let __variantValue):
                var __variantValueCloned: [String] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement)
                }
                return .array(__variantValueCloned)
            case .boolean(let __variantValue):
                
                return .boolean(__variantValue)
            case .nullableTimestamp(let __variantValue):
                
                return .nullableTimestamp(__variantValue)
        }
    }
}

public struct FooObjectWithEveryNullableTypeUnionAdjacentObject: ArriClientModel {
    public var id: String = ""
    public var content: String = ""
    public init(
        id: String,
        content: String
    ) {
            self.id = id
            self.content = content
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.content = json["content"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"content\":"
        __json += serializeString(input: self.content)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "content", value: self.content))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeUnionAdjacentObject {

        return FooObjectWithEveryNullableTypeUnionAdjacentObject(
            id: self.id,
            content: self.content
        )
    }
    
}
    

public struct FooObjectWithEveryNullableTypeNestedObject: ArriClientModel {
    public var id: String?
    public var timestamp: Date?
    public var data: FooObjectWithEveryNullableTypeNestedObjectData?
    public init(
        id: String?,
        timestamp: Date?,
        data: FooObjectWithEveryNullableTypeNestedObjectData?
    ) {
            self.id = id
            self.timestamp = timestamp
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        if json["id"].string != nil {
            self.id = json["id"].string
        }
        if json["timestamp"].string != nil {
                    self.timestamp = parseDate(json["timestamp"].string ?? "")
                }
        if json["data"].dictionary != nil {
                    self.data = FooObjectWithEveryNullableTypeNestedObjectData(json: json["data"])
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        if self.id != nil {
                    __json += serializeString(input: self.id!)
                } else {
                    __json += "null" 
                }
        __json += ",\"timestamp\":"
        if self.timestamp != nil {
                    __json += serializeDate(self.timestamp!)
                } else {
                    __json += "null" 
                }
        __json += ",\"data\":"
        if self.data != nil {
                    __json += self.data!.toJSONString()
                } else {
                    __json += "null" 
                }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        if self.id != nil {
                    __queryParts.append(URLQueryItem(name: "id", value: self.id!))
                } else {
                    __queryParts.append(URLQueryItem(name: "id", value: "null")) 
                }
        if self.timestamp != nil {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp!, withQuotes: false)))
                } else {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: "null")) 
                }
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableTypeNestedObject/data.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeNestedObject {

        return FooObjectWithEveryNullableTypeNestedObject(
            id: self.id,
            timestamp: self.timestamp,
            data: self.data?.clone()
        )
    }
    
}
    
public struct FooObjectWithEveryNullableTypeNestedObjectData: ArriClientModel {
    public var id: String?
    public var timestamp: Date?
    public var data: FooObjectWithEveryNullableTypeNestedObjectDataData?
    public init(
        id: String?,
        timestamp: Date?,
        data: FooObjectWithEveryNullableTypeNestedObjectDataData?
    ) {
            self.id = id
            self.timestamp = timestamp
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        if json["id"].string != nil {
            self.id = json["id"].string
        }
        if json["timestamp"].string != nil {
                    self.timestamp = parseDate(json["timestamp"].string ?? "")
                }
        if json["data"].dictionary != nil {
                    self.data = FooObjectWithEveryNullableTypeNestedObjectDataData(json: json["data"])
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        if self.id != nil {
                    __json += serializeString(input: self.id!)
                } else {
                    __json += "null" 
                }
        __json += ",\"timestamp\":"
        if self.timestamp != nil {
                    __json += serializeDate(self.timestamp!)
                } else {
                    __json += "null" 
                }
        __json += ",\"data\":"
        if self.data != nil {
                    __json += self.data!.toJSONString()
                } else {
                    __json += "null" 
                }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        if self.id != nil {
                    __queryParts.append(URLQueryItem(name: "id", value: self.id!))
                } else {
                    __queryParts.append(URLQueryItem(name: "id", value: "null")) 
                }
        if self.timestamp != nil {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp!, withQuotes: false)))
                } else {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: "null")) 
                }
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryNullableTypeNestedObjectData/data.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeNestedObjectData {

        return FooObjectWithEveryNullableTypeNestedObjectData(
            id: self.id,
            timestamp: self.timestamp,
            data: self.data?.clone()
        )
    }
    
}
    
public struct FooObjectWithEveryNullableTypeNestedObjectDataData: ArriClientModel {
    public var id: String?
    public var timestamp: Date?
    public init(
        id: String?,
        timestamp: Date?
    ) {
            self.id = id
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        if json["id"].string != nil {
            self.id = json["id"].string
        }
        if json["timestamp"].string != nil {
                    self.timestamp = parseDate(json["timestamp"].string ?? "")
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        if self.id != nil {
                    __json += serializeString(input: self.id!)
                } else {
                    __json += "null" 
                }
        __json += ",\"timestamp\":"
        if self.timestamp != nil {
                    __json += serializeDate(self.timestamp!)
                } else {
                    __json += "null" 
                }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        if self.id != nil {
                    __queryParts.append(URLQueryItem(name: "id", value: self.id!))
                } else {
                    __queryParts.append(URLQueryItem(name: "id", value: "null")) 
                }
        if self.timestamp != nil {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp!, withQuotes: false)))
                } else {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: "null")) 
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeNestedObjectDataData {

        return FooObjectWithEveryNullableTypeNestedObjectDataData(
            id: self.id,
            timestamp: self.timestamp
        )
    }
    
}
    

public struct FooObjectWithEveryNullableTypeNestedArrayElementElement: ArriClientModel {
    public var id: String?
    public var timestamp: Date?
    public init(
        id: String?,
        timestamp: Date?
    ) {
            self.id = id
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        if json["id"].string != nil {
            self.id = json["id"].string
        }
        if json["timestamp"].string != nil {
                    self.timestamp = parseDate(json["timestamp"].string ?? "")
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        if self.id != nil {
                    __json += serializeString(input: self.id!)
                } else {
                    __json += "null" 
                }
        __json += ",\"timestamp\":"
        if self.timestamp != nil {
                    __json += serializeDate(self.timestamp!)
                } else {
                    __json += "null" 
                }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        if self.id != nil {
                    __queryParts.append(URLQueryItem(name: "id", value: self.id!))
                } else {
                    __queryParts.append(URLQueryItem(name: "id", value: "null")) 
                }
        if self.timestamp != nil {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp!, withQuotes: false)))
                } else {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: "null")) 
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryNullableTypeNestedArrayElementElement {

        return FooObjectWithEveryNullableTypeNestedArrayElementElement(
            id: self.id,
            timestamp: self.timestamp
        )
    }
    
}
    

public struct FooObjectWithPascalCaseKeys: ArriClientModel {
    public var createdAt: Date = Date(timeIntervalSince1970: 0)
    public var displayName: String = ""
    public var phoneNumber: String?
    public var externalEvent: FooObjectWithPascalCaseKeysExternalEvent?
    public var internalEvent: FooObjectWithPascalCaseKeysInternalEvent = FooObjectWithPascalCaseKeysInternalEvent()
    public var adjacentEvent: FooObjectWithPascalCaseKeysAdjacentEvent = FooObjectWithPascalCaseKeysAdjacentEvent()
    public var emailAddress: String?
    public var isAdmin: Bool?
    public init(
        createdAt: Date,
        displayName: String,
        phoneNumber: String?,
        externalEvent: FooObjectWithPascalCaseKeysExternalEvent?,
        internalEvent: FooObjectWithPascalCaseKeysInternalEvent,
        adjacentEvent: FooObjectWithPascalCaseKeysAdjacentEvent,
        emailAddress: String?,
        isAdmin: Bool?
    ) {
            self.createdAt = createdAt
            self.displayName = displayName
            self.phoneNumber = phoneNumber
            self.externalEvent = externalEvent
            self.internalEvent = internalEvent
            self.adjacentEvent = adjacentEvent
            self.emailAddress = emailAddress
            self.isAdmin = isAdmin
    }
    public init() {}
    public init(json: JSON) {
        self.createdAt = parseDate(json["CreatedAt"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.displayName = json["DisplayName"].string ?? ""
        if json["PhoneNumber"].string != nil {
            self.phoneNumber = json["PhoneNumber"].string
        }
        if json["ExternalEvent"].dictionary != nil {
                    self.externalEvent = FooObjectWithPascalCaseKeysExternalEvent(json: json["ExternalEvent"])
                }
        self.internalEvent = FooObjectWithPascalCaseKeysInternalEvent(json: json["InternalEvent"])
        self.adjacentEvent = FooObjectWithPascalCaseKeysAdjacentEvent(json: json["AdjacentEvent"])
        if json["EmailAddress"].exists() {
            self.emailAddress = json["EmailAddress"].string    
        }
        if json["IsAdmin"].exists() {
                    self.isAdmin = json["IsAdmin"].bool
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"CreatedAt\":"
        __json += serializeDate(self.createdAt)
        __json += ",\"DisplayName\":"
        __json += serializeString(input: self.displayName)
        __json += ",\"PhoneNumber\":"
        if self.phoneNumber != nil {
                    __json += serializeString(input: self.phoneNumber!)
                } else {
                    __json += "null" 
                }
        __json += ",\"ExternalEvent\":"
        if self.externalEvent != nil {
                    __json += self.externalEvent!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"InternalEvent\":"
        __json += self.internalEvent.toJSONString()
        __json += ",\"AdjacentEvent\":"
        __json += self.adjacentEvent.toJSONString()
        if self.emailAddress != nil {
                    __json += ",\"EmailAddress\":"
        __json += serializeString(input: self.emailAddress!)
        }
        if self.isAdmin != nil {
                    __json += ",\"IsAdmin\":"
__json += "\(self.isAdmin!)"
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "CreatedAt", value: serializeDate(self.createdAt, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "DisplayName", value: self.displayName))
        if self.phoneNumber != nil {
                    __queryParts.append(URLQueryItem(name: "PhoneNumber", value: self.phoneNumber!))
                } else {
                    __queryParts.append(URLQueryItem(name: "PhoneNumber", value: "null")) 
                }
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithPascalCaseKeys/ExternalEvent.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithPascalCaseKeys/InternalEvent.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithPascalCaseKeys/AdjacentEvent.")
        if self.emailAddress != nil {
                    __queryParts.append(URLQueryItem(name: "EmailAddress", value: self.emailAddress!))
                }
        if self.isAdmin != nil {
                    __queryParts.append(URLQueryItem(name: "IsAdmin", value: "\(self.isAdmin!)"))
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithPascalCaseKeys {



        return FooObjectWithPascalCaseKeys(
            createdAt: self.createdAt,
            displayName: self.displayName,
            phoneNumber: self.phoneNumber,
            externalEvent: self.externalEvent?.clone(),
            internalEvent: self.internalEvent.clone(),
            adjacentEvent: self.adjacentEvent.clone(),
            emailAddress: self.emailAddress,
            isAdmin: self.isAdmin
        )
    }
    
}
    
public enum FooObjectWithPascalCaseKeysExternalEvent: ArriClientModel {
    case userCreated(FooObjectWithPascalCaseKeysExternalEventUserCreated)
    case userUpdated(FooObjectWithPascalCaseKeysExternalEventUserUpdated)
    case userDeleted(FooObjectWithPascalCaseKeysExternalEventUserDeleted)
    public init() {
        self = .userCreated(FooObjectWithPascalCaseKeysExternalEventUserCreated())
    }
    public init(json: JSON) {
        if json["UserCreated"].exists() {
                var __variantValue: FooObjectWithPascalCaseKeysExternalEventUserCreated
                __variantValue = FooObjectWithPascalCaseKeysExternalEventUserCreated(json: json["UserCreated"])
                self = .userCreated(__variantValue)
        } else if json["UserUpdated"].exists() {
                var __variantValue: FooObjectWithPascalCaseKeysExternalEventUserUpdated
                __variantValue = FooObjectWithPascalCaseKeysExternalEventUserUpdated(json: json["UserUpdated"])
                self = .userUpdated(__variantValue)
        } else if json["UserDeleted"].exists() {
                var __variantValue: FooObjectWithPascalCaseKeysExternalEventUserDeleted
                __variantValue = FooObjectWithPascalCaseKeysExternalEventUserDeleted(json: json["UserDeleted"])
                self = .userDeleted(__variantValue)
        } else {
            self = .userCreated(FooObjectWithPascalCaseKeysExternalEventUserCreated())
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .userCreated(let __variantValue):
                __json += "\"UserCreated\":"
                __json += __variantValue.toJSONString()
                break
            case .userUpdated(let __variantValue):
                __json += "\"UserUpdated\":"
                __json += __variantValue.toJSONString()
                break
            case .userDeleted(let __variantValue):
                __json += "\"UserDeleted\":"
                __json += __variantValue.toJSONString()
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithPascalCaseKeysExternalEvent.")
        return []
    }
    public func clone() -> FooObjectWithPascalCaseKeysExternalEvent {
        switch(self) {
            case .userCreated(let __variantValue):
                
                return .userCreated(__variantValue.clone())
            case .userUpdated(let __variantValue):
                
                return .userUpdated(__variantValue.clone())
            case .userDeleted(let __variantValue):
                
                return .userDeleted(__variantValue.clone())
        }
    }
}

public struct FooObjectWithPascalCaseKeysExternalEventUserCreated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["UserId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"UserId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "UserId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithPascalCaseKeysExternalEventUserCreated {

        return FooObjectWithPascalCaseKeysExternalEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithPascalCaseKeysExternalEventUserUpdated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["UserId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"UserId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "UserId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithPascalCaseKeysExternalEventUserUpdated {

        return FooObjectWithPascalCaseKeysExternalEventUserUpdated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithPascalCaseKeysExternalEventUserDeleted: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["UserId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"UserId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "UserId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithPascalCaseKeysExternalEventUserDeleted {

        return FooObjectWithPascalCaseKeysExternalEventUserDeleted(
            userId: self.userId
        )
    }
    
}
    

public enum FooObjectWithPascalCaseKeysInternalEvent: ArriClientModel {
    case userCreated(FooObjectWithPascalCaseKeysInternalEventUserCreated)
    case userUpdated(FooObjectWithPascalCaseKeysInternalEventUserUpdated)
    public init() {
        self = .userCreated(FooObjectWithPascalCaseKeysInternalEventUserCreated())
    }
    public init(json: JSON) {
        let __tag = json["EventType"].string ?? ""
        switch (__tag) {
            case "UserCreated":
                self = .userCreated(FooObjectWithPascalCaseKeysInternalEventUserCreated(json: json))
                break
            case "UserUpdated":
                self = .userUpdated(FooObjectWithPascalCaseKeysInternalEventUserUpdated(json: json))
                break
            default:
                self = .userCreated(FooObjectWithPascalCaseKeysInternalEventUserCreated())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .userCreated(let __innerVal):
                return __innerVal.toJSONString()
            case .userUpdated(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .userCreated(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .userUpdated(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooObjectWithPascalCaseKeysInternalEvent {
        switch(self) {
            case .userCreated(let __innerVal):
                return .userCreated(__innerVal.clone())
            case .userUpdated(let __innerVal):
                return .userUpdated(__innerVal.clone())
        }
    }
}

public struct FooObjectWithPascalCaseKeysInternalEventUserCreated: ArriClientModel {
    let eventType: String = "UserCreated"
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["UserId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"EventType\":\"UserCreated\""
        __json += ",\"UserId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "EventType", value: "UserCreated"))
        __queryParts.append(URLQueryItem(name: "UserId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithPascalCaseKeysInternalEventUserCreated {

        return FooObjectWithPascalCaseKeysInternalEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithPascalCaseKeysInternalEventUserUpdated: ArriClientModel {
    let eventType: String = "UserUpdated"
    public var userId: String = ""
    public var updatedAt: Date?
    public init(
        userId: String,
        updatedAt: Date?
    ) {
            self.userId = userId
            self.updatedAt = updatedAt
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["UserId"].string ?? ""
        if json["UpdatedAt"].exists() {
                    self.updatedAt = parseDate(json["UpdatedAt"].string ?? "")
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"EventType\":\"UserUpdated\""
        __json += ",\"UserId\":"
        __json += serializeString(input: self.userId)
        if self.updatedAt != nil {
                    __json += ",\"UpdatedAt\":"
        __json += serializeDate(self.updatedAt!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "EventType", value: "UserUpdated"))
        __queryParts.append(URLQueryItem(name: "UserId", value: self.userId))
        if self.updatedAt != nil {
                    __queryParts.append(URLQueryItem(name: "UpdatedAt", value: serializeDate(self.updatedAt!, withQuotes: false)))
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithPascalCaseKeysInternalEventUserUpdated {

        return FooObjectWithPascalCaseKeysInternalEventUserUpdated(
            userId: self.userId,
            updatedAt: self.updatedAt
        )
    }
    
}
    

public enum FooObjectWithPascalCaseKeysAdjacentEvent: ArriClientModel {
    case userCreated(FooObjectWithPascalCaseKeysAdjacentEventUserCreated)
    case userUpdated(String)
    public init() {
        self = .userCreated(FooObjectWithPascalCaseKeysAdjacentEventUserCreated())
    }
    public init(json: JSON) {
        let __tag = json["EventType"].string ?? ""
        switch (__tag) {
            case "UserCreated":
                var __variantValue: FooObjectWithPascalCaseKeysAdjacentEventUserCreated
                __variantValue = FooObjectWithPascalCaseKeysAdjacentEventUserCreated(json: json["EventData"])
                self = .userCreated(__variantValue)
                break
            case "UserUpdated":
                var __variantValue: String
                __variantValue = json["EventData"].string ?? ""
                self = .userUpdated(__variantValue)
                break
            default:
                self = .userCreated(FooObjectWithPascalCaseKeysAdjacentEventUserCreated())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .userCreated(let __variantValue):
                __json += "\"EventType\":\"UserCreated\",\"EventData\":"
                __json += __variantValue.toJSONString()
                break
            case .userUpdated(let __variantValue):
                __json += "\"EventType\":\"UserUpdated\",\"EventData\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithPascalCaseKeysAdjacentEvent.")
        return []
    }
    public func clone() -> FooObjectWithPascalCaseKeysAdjacentEvent {
        switch(self) {
            case .userCreated(let __variantValue):
                
                return .userCreated(__variantValue.clone())
            case .userUpdated(let __variantValue):
                
                return .userUpdated(__variantValue)
        }
    }
}

public struct FooObjectWithPascalCaseKeysAdjacentEventUserCreated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["UserId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"UserId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "UserId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithPascalCaseKeysAdjacentEventUserCreated {

        return FooObjectWithPascalCaseKeysAdjacentEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithSnakeCaseKeys: ArriClientModel {
    public var createdAt: Date = Date(timeIntervalSince1970: 0)
    public var displayName: String = ""
    public var phoneNumber: String?
    public var externalEvent: FooObjectWithSnakeCaseKeysExternalEvent?
    public var internalEvent: FooObjectWithSnakeCaseKeysInternalEvent = FooObjectWithSnakeCaseKeysInternalEvent()
    public var adjacentEvent: FooObjectWithSnakeCaseKeysAdjacentEvent = FooObjectWithSnakeCaseKeysAdjacentEvent()
    public var emailAddress: String?
    public var isAdmin: Bool?
    public init(
        createdAt: Date,
        displayName: String,
        phoneNumber: String?,
        externalEvent: FooObjectWithSnakeCaseKeysExternalEvent?,
        internalEvent: FooObjectWithSnakeCaseKeysInternalEvent,
        adjacentEvent: FooObjectWithSnakeCaseKeysAdjacentEvent,
        emailAddress: String?,
        isAdmin: Bool?
    ) {
            self.createdAt = createdAt
            self.displayName = displayName
            self.phoneNumber = phoneNumber
            self.externalEvent = externalEvent
            self.internalEvent = internalEvent
            self.adjacentEvent = adjacentEvent
            self.emailAddress = emailAddress
            self.isAdmin = isAdmin
    }
    public init() {}
    public init(json: JSON) {
        self.createdAt = parseDate(json["created_at"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.displayName = json["display_name"].string ?? ""
        if json["phone_number"].string != nil {
            self.phoneNumber = json["phone_number"].string
        }
        if json["external_event"].dictionary != nil {
                    self.externalEvent = FooObjectWithSnakeCaseKeysExternalEvent(json: json["external_event"])
                }
        self.internalEvent = FooObjectWithSnakeCaseKeysInternalEvent(json: json["internal_event"])
        self.adjacentEvent = FooObjectWithSnakeCaseKeysAdjacentEvent(json: json["adjacent_event"])
        if json["email_address"].exists() {
            self.emailAddress = json["email_address"].string    
        }
        if json["is_admin"].exists() {
                    self.isAdmin = json["is_admin"].bool
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"created_at\":"
        __json += serializeDate(self.createdAt)
        __json += ",\"display_name\":"
        __json += serializeString(input: self.displayName)
        __json += ",\"phone_number\":"
        if self.phoneNumber != nil {
                    __json += serializeString(input: self.phoneNumber!)
                } else {
                    __json += "null" 
                }
        __json += ",\"external_event\":"
        if self.externalEvent != nil {
                    __json += self.externalEvent!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"internal_event\":"
        __json += self.internalEvent.toJSONString()
        __json += ",\"adjacent_event\":"
        __json += self.adjacentEvent.toJSONString()
        if self.emailAddress != nil {
                    __json += ",\"email_address\":"
        __json += serializeString(input: self.emailAddress!)
        }
        if self.isAdmin != nil {
                    __json += ",\"is_admin\":"
__json += "\(self.isAdmin!)"
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "created_at", value: serializeDate(self.createdAt, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "display_name", value: self.displayName))
        if self.phoneNumber != nil {
                    __queryParts.append(URLQueryItem(name: "phone_number", value: self.phoneNumber!))
                } else {
                    __queryParts.append(URLQueryItem(name: "phone_number", value: "null")) 
                }
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithSnakeCaseKeys/external_event.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithSnakeCaseKeys/internal_event.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithSnakeCaseKeys/adjacent_event.")
        if self.emailAddress != nil {
                    __queryParts.append(URLQueryItem(name: "email_address", value: self.emailAddress!))
                }
        if self.isAdmin != nil {
                    __queryParts.append(URLQueryItem(name: "is_admin", value: "\(self.isAdmin!)"))
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithSnakeCaseKeys {



        return FooObjectWithSnakeCaseKeys(
            createdAt: self.createdAt,
            displayName: self.displayName,
            phoneNumber: self.phoneNumber,
            externalEvent: self.externalEvent?.clone(),
            internalEvent: self.internalEvent.clone(),
            adjacentEvent: self.adjacentEvent.clone(),
            emailAddress: self.emailAddress,
            isAdmin: self.isAdmin
        )
    }
    
}
    
public enum FooObjectWithSnakeCaseKeysExternalEvent: ArriClientModel {
    case userCreated(FooObjectWithSnakeCaseKeysExternalEventUserCreated)
    case userUpdated(FooObjectWithSnakeCaseKeysExternalEventUserUpdated)
    case userDeleted(FooObjectWithSnakeCaseKeysExternalEventUserDeleted)
    public init() {
        self = .userCreated(FooObjectWithSnakeCaseKeysExternalEventUserCreated())
    }
    public init(json: JSON) {
        if json["user_created"].exists() {
                var __variantValue: FooObjectWithSnakeCaseKeysExternalEventUserCreated
                __variantValue = FooObjectWithSnakeCaseKeysExternalEventUserCreated(json: json["user_created"])
                self = .userCreated(__variantValue)
        } else if json["user_updated"].exists() {
                var __variantValue: FooObjectWithSnakeCaseKeysExternalEventUserUpdated
                __variantValue = FooObjectWithSnakeCaseKeysExternalEventUserUpdated(json: json["user_updated"])
                self = .userUpdated(__variantValue)
        } else if json["user_deleted"].exists() {
                var __variantValue: FooObjectWithSnakeCaseKeysExternalEventUserDeleted
                __variantValue = FooObjectWithSnakeCaseKeysExternalEventUserDeleted(json: json["user_deleted"])
                self = .userDeleted(__variantValue)
        } else {
            self = .userCreated(FooObjectWithSnakeCaseKeysExternalEventUserCreated())
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .userCreated(let __variantValue):
                __json += "\"user_created\":"
                __json += __variantValue.toJSONString()
                break
            case .userUpdated(let __variantValue):
                __json += "\"user_updated\":"
                __json += __variantValue.toJSONString()
                break
            case .userDeleted(let __variantValue):
                __json += "\"user_deleted\":"
                __json += __variantValue.toJSONString()
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithSnakeCaseKeysExternalEvent.")
        return []
    }
    public func clone() -> FooObjectWithSnakeCaseKeysExternalEvent {
        switch(self) {
            case .userCreated(let __variantValue):
                
                return .userCreated(__variantValue.clone())
            case .userUpdated(let __variantValue):
                
                return .userUpdated(__variantValue.clone())
            case .userDeleted(let __variantValue):
                
                return .userDeleted(__variantValue.clone())
        }
    }
}

public struct FooObjectWithSnakeCaseKeysExternalEventUserCreated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user_id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user_id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user_id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithSnakeCaseKeysExternalEventUserCreated {

        return FooObjectWithSnakeCaseKeysExternalEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithSnakeCaseKeysExternalEventUserUpdated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user_id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user_id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user_id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithSnakeCaseKeysExternalEventUserUpdated {

        return FooObjectWithSnakeCaseKeysExternalEventUserUpdated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithSnakeCaseKeysExternalEventUserDeleted: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user_id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user_id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user_id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithSnakeCaseKeysExternalEventUserDeleted {

        return FooObjectWithSnakeCaseKeysExternalEventUserDeleted(
            userId: self.userId
        )
    }
    
}
    

public enum FooObjectWithSnakeCaseKeysInternalEvent: ArriClientModel {
    case userCreated(FooObjectWithSnakeCaseKeysInternalEventUserCreated)
    case userUpdated(FooObjectWithSnakeCaseKeysInternalEventUserUpdated)
    public init() {
        self = .userCreated(FooObjectWithSnakeCaseKeysInternalEventUserCreated())
    }
    public init(json: JSON) {
        let __tag = json["event_type"].string ?? ""
        switch (__tag) {
            case "user_created":
                self = .userCreated(FooObjectWithSnakeCaseKeysInternalEventUserCreated(json: json))
                break
            case "user_updated":
                self = .userUpdated(FooObjectWithSnakeCaseKeysInternalEventUserUpdated(json: json))
                break
            default:
                self = .userCreated(FooObjectWithSnakeCaseKeysInternalEventUserCreated())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .userCreated(let __innerVal):
                return __innerVal.toJSONString()
            case .userUpdated(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .userCreated(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .userUpdated(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooObjectWithSnakeCaseKeysInternalEvent {
        switch(self) {
            case .userCreated(let __innerVal):
                return .userCreated(__innerVal.clone())
            case .userUpdated(let __innerVal):
                return .userUpdated(__innerVal.clone())
        }
    }
}

public struct FooObjectWithSnakeCaseKeysInternalEventUserCreated: ArriClientModel {
    let eventType: String = "user_created"
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user_id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"event_type\":\"user_created\""
        __json += ",\"user_id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "event_type", value: "user_created"))
        __queryParts.append(URLQueryItem(name: "user_id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithSnakeCaseKeysInternalEventUserCreated {

        return FooObjectWithSnakeCaseKeysInternalEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithSnakeCaseKeysInternalEventUserUpdated: ArriClientModel {
    let eventType: String = "user_updated"
    public var userId: String = ""
    public var updatedAt: Date?
    public init(
        userId: String,
        updatedAt: Date?
    ) {
            self.userId = userId
            self.updatedAt = updatedAt
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user_id"].string ?? ""
        if json["updated_at"].exists() {
                    self.updatedAt = parseDate(json["updated_at"].string ?? "")
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"event_type\":\"user_updated\""
        __json += ",\"user_id\":"
        __json += serializeString(input: self.userId)
        if self.updatedAt != nil {
                    __json += ",\"updated_at\":"
        __json += serializeDate(self.updatedAt!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "event_type", value: "user_updated"))
        __queryParts.append(URLQueryItem(name: "user_id", value: self.userId))
        if self.updatedAt != nil {
                    __queryParts.append(URLQueryItem(name: "updated_at", value: serializeDate(self.updatedAt!, withQuotes: false)))
                }
        return __queryParts
    }
    public func clone() -> FooObjectWithSnakeCaseKeysInternalEventUserUpdated {

        return FooObjectWithSnakeCaseKeysInternalEventUserUpdated(
            userId: self.userId,
            updatedAt: self.updatedAt
        )
    }
    
}
    

public enum FooObjectWithSnakeCaseKeysAdjacentEvent: ArriClientModel {
    case userCreated(FooObjectWithSnakeCaseKeysAdjacentEventUserCreated)
    case userUpdated(String)
    public init() {
        self = .userCreated(FooObjectWithSnakeCaseKeysAdjacentEventUserCreated())
    }
    public init(json: JSON) {
        let __tag = json["event_type"].string ?? ""
        switch (__tag) {
            case "user_created":
                var __variantValue: FooObjectWithSnakeCaseKeysAdjacentEventUserCreated
                __variantValue = FooObjectWithSnakeCaseKeysAdjacentEventUserCreated(json: json["event_data"])
                self = .userCreated(__variantValue)
                break
            case "user_updated":
                var __variantValue: String
                __variantValue = json["event_data"].string ?? ""
                self = .userUpdated(__variantValue)
                break
            default:
                self = .userCreated(FooObjectWithSnakeCaseKeysAdjacentEventUserCreated())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .userCreated(let __variantValue):
                __json += "\"event_type\":\"user_created\",\"event_data\":"
                __json += __variantValue.toJSONString()
                break
            case .userUpdated(let __variantValue):
                __json += "\"event_type\":\"user_updated\",\"event_data\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithSnakeCaseKeysAdjacentEvent.")
        return []
    }
    public func clone() -> FooObjectWithSnakeCaseKeysAdjacentEvent {
        switch(self) {
            case .userCreated(let __variantValue):
                
                return .userCreated(__variantValue.clone())
            case .userUpdated(let __variantValue):
                
                return .userUpdated(__variantValue)
        }
    }
}

public struct FooObjectWithSnakeCaseKeysAdjacentEventUserCreated: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["user_id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"user_id\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "user_id", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooObjectWithSnakeCaseKeysAdjacentEventUserCreated {

        return FooObjectWithSnakeCaseKeysAdjacentEventUserCreated(
            userId: self.userId
        )
    }
    
}
    

public struct FooObjectWithEveryOptionalType: ArriClientModel {
    public var any: JSON?
    public var boolean: Bool?
    public var string: String?
    public var timestamp: Date?
    public var float32: Float32?
    public var float64: Float64?
    public var int8: Int8?
    public var uint8: UInt8?
    public var int16: Int16?
    public var uint16: UInt16?
    public var int32: Int32?
    public var uint32: UInt32?
    public var int64: Int64?
    public var uint64: UInt64?
    public var enumerator: FooObjectWithEveryOptionalTypeEnumerator?
    public var array: [Bool]?
    public var object: FooObjectWithEveryOptionalTypeObject?
    public var record: Dictionary<String, UInt64>?
    public var unionExternal: FooObjectWithEveryOptionalTypeUnionExternal?
    public var unionInternal: FooObjectWithEveryOptionalTypeUnionInternal?
    public var unionAdjacent: FooObjectWithEveryOptionalTypeUnionAdjacent?
    public var nestedObject: FooObjectWithEveryOptionalTypeNestedObject?
    public var nestedArray: [[FooObjectWithEveryOptionalTypeNestedArrayElementElement]]?
    public init(
        any: JSON?,
        boolean: Bool?,
        string: String?,
        timestamp: Date?,
        float32: Float32?,
        float64: Float64?,
        int8: Int8?,
        uint8: UInt8?,
        int16: Int16?,
        uint16: UInt16?,
        int32: Int32?,
        uint32: UInt32?,
        int64: Int64?,
        uint64: UInt64?,
        enumerator: FooObjectWithEveryOptionalTypeEnumerator?,
        array: [Bool]?,
        object: FooObjectWithEveryOptionalTypeObject?,
        record: Dictionary<String, UInt64>?,
        unionExternal: FooObjectWithEveryOptionalTypeUnionExternal?,
        unionInternal: FooObjectWithEveryOptionalTypeUnionInternal?,
        unionAdjacent: FooObjectWithEveryOptionalTypeUnionAdjacent?,
        nestedObject: FooObjectWithEveryOptionalTypeNestedObject?,
        nestedArray: [[FooObjectWithEveryOptionalTypeNestedArrayElementElement]]?
    ) {
            self.any = any
            self.boolean = boolean
            self.string = string
            self.timestamp = timestamp
            self.float32 = float32
            self.float64 = float64
            self.int8 = int8
            self.uint8 = uint8
            self.int16 = int16
            self.uint16 = uint16
            self.int32 = int32
            self.uint32 = uint32
            self.int64 = int64
            self.uint64 = uint64
            self.enumerator = enumerator
            self.array = array
            self.object = object
            self.record = record
            self.unionExternal = unionExternal
            self.unionInternal = unionInternal
            self.unionAdjacent = unionAdjacent
            self.nestedObject = nestedObject
            self.nestedArray = nestedArray
    }
    public init() {}
    public init(json: JSON) {
        if json["any"].exists() {
            self.any = json["any"]
        }
        if json["boolean"].exists() {
                    self.boolean = json["boolean"].bool
                }
        if json["string"].exists() {
            self.string = json["string"].string    
        }
        if json["timestamp"].exists() {
                    self.timestamp = parseDate(json["timestamp"].string ?? "")
                }
        if json["float32"].exists() {
                    self.float32 = json["float32"].float
                }
        if json["float64"].exists() {
                    self.float64 = json["float64"].double
                }
        if json["int8"].exists() {
                    self.int8 = json["int8"].int8
                }
        if json["uint8"].exists() {
                    self.uint8 = json["uint8"].uInt8
                }
        if json["int16"].exists() {
                    self.int16 = json["int16"].int16
                }
        if json["uint16"].exists() {
                    self.uint16 = json["uint16"].uInt16
                }
        if json["int32"].exists() {
                    self.int32 = json["int32"].int32
                }
        if json["uint32"].exists() {
                    self.uint32 = json["uint32"].uInt32
                }
        if json["int64"].exists() {
                    self.int64 = Int64(json["int64"].string ?? "0")
                }
        if json["uint64"].exists() {
                    self.uint64 = UInt64(json["uint64"].string ?? "0")
                }
        if json["enumerator"].exists() {
                    self.enumerator = FooObjectWithEveryOptionalTypeEnumerator(serialValue: json["enumerator"].string ?? "")
                }
        if json["array"].exists() {
        self.array = []
            for __arrayJsonElement in json["array"].array ?? [] {
                var __arrayJsonElementValue: Bool
                        __arrayJsonElementValue = __arrayJsonElement.bool ?? false
                self.array!.append(__arrayJsonElementValue)
            }
                }
         if json["object"].exists() {
                    self.object = FooObjectWithEveryOptionalTypeObject(json: json["object"])
                }
        if json["record"].exists() {
        self.record = Dictionary()
            for (__key, __value) in json["record"].dictionary ?? Dictionary() {
                var __parsedValue: UInt64
                        __parsedValue = UInt64(__value.string ?? "0") ?? 0
                self.record![__key] = __parsedValue            
            }
                }
        if json["unionExternal"].exists() {
                    self.unionExternal = FooObjectWithEveryOptionalTypeUnionExternal(json: json["unionExternal"])
                }
        if json["unionInternal"].exists() {
                    self.unionInternal = FooObjectWithEveryOptionalTypeUnionInternal(json: json["unionInternal"])
                }
        if json["unionAdjacent"].exists() {
                    self.unionAdjacent = FooObjectWithEveryOptionalTypeUnionAdjacent(json: json["unionAdjacent"])
                }
         if json["nestedObject"].exists() {
                    self.nestedObject = FooObjectWithEveryOptionalTypeNestedObject(json: json["nestedObject"])
                }
        if json["nestedArray"].exists() {
        self.nestedArray = []
            for __nestedArrayJsonElement in json["nestedArray"].array ?? [] {
                var __nestedArrayJsonElementValue: [FooObjectWithEveryOptionalTypeNestedArrayElementElement]
                        __nestedArrayJsonElementValue = []
            for __elementJsonElement in __nestedArrayJsonElement.array ?? [] {
                var __elementJsonElementValue: FooObjectWithEveryOptionalTypeNestedArrayElementElement
                        __elementJsonElementValue = FooObjectWithEveryOptionalTypeNestedArrayElementElement(json: __elementJsonElement)
                __nestedArrayJsonElementValue.append(__elementJsonElementValue)
            }
                self.nestedArray!.append(__nestedArrayJsonElementValue)
            }
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
      var __numKeys = 0
        if self.any != nil {
                        __json += "\"any\":"
        __json += serializeAny(input: self.any!)            
__numKeys += 1
        }
        if self.boolean != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"boolean\":"
__json += "\(self.boolean!)"            
__numKeys += 1
        }
        if self.string != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"string\":"
        __json += serializeString(input: self.string!)            
__numKeys += 1
        }
        if self.timestamp != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"timestamp\":"
        __json += serializeDate(self.timestamp!)            
__numKeys += 1
        }
        if self.float32 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"float32\":"
        __json += "\(self.float32!)"            
__numKeys += 1
        }
        if self.float64 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"float64\":"
        __json += "\(self.float64!)"            
__numKeys += 1
        }
        if self.int8 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"int8\":"
        __json += "\(self.int8!)"            
__numKeys += 1
        }
        if self.uint8 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"uint8\":"
        __json += "\(self.uint8!)"            
__numKeys += 1
        }
        if self.int16 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"int16\":"
        __json += "\(self.int16!)"            
__numKeys += 1
        }
        if self.uint16 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"uint16\":"
        __json += "\(self.uint16!)"            
__numKeys += 1
        }
        if self.int32 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"int32\":"
        __json += "\(self.int32!)"            
__numKeys += 1
        }
        if self.uint32 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"uint32\":"
        __json += "\(self.uint32!)"            
__numKeys += 1
        }
        if self.int64 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"int64\":"
        __json += "\"\(self.int64!)\""            
__numKeys += 1
        }
        if self.uint64 != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"uint64\":"
        __json += "\"\(self.uint64!)\""            
__numKeys += 1
        }
        if self.enumerator != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"enumerator\":"
        __json += "\"\(self.enumerator!.serialValue())\""            
__numKeys += 1
        }
        if self.array != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"array\":"
       __json += "["
            for (__index, __element) in self.array!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += "\(__element)"
            }
            __json += "]"            
__numKeys += 1
        }
        if self.object != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"object\":"
        __json += self.object!.toJSONString()            
__numKeys += 1
        }
        if self.record != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"record\":"
        __json += "{"
            for (__index, (__key, __value)) in self.record!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += "\"\(__value)\""
            }
            __json += "}"            
__numKeys += 1
        }
        if self.unionExternal != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"unionExternal\":"
        __json += self.unionExternal!.toJSONString()            
__numKeys += 1
        }
        if self.unionInternal != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"unionInternal\":"
        __json += self.unionInternal!.toJSONString()            
__numKeys += 1
        }
        if self.unionAdjacent != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"unionAdjacent\":"
        __json += self.unionAdjacent!.toJSONString()            
__numKeys += 1
        }
        if self.nestedObject != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"nestedObject\":"
        __json += self.nestedObject!.toJSONString()            
__numKeys += 1
        }
        if self.nestedArray != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"nestedArray\":"
       __json += "["
            for (__index, __element) in self.nestedArray!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                       __json += "["
            for (__index, __element) in __element.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += __element.toJSONString()
            }
            __json += "]"
            }
            __json += "]"            
__numKeys += 1
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        print("[WARNING] any's cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/any.")
        if self.boolean != nil {
                    __queryParts.append(URLQueryItem(name: "boolean", value: "\(self.boolean!)"))
                }
        if self.string != nil {
                    __queryParts.append(URLQueryItem(name: "string", value: self.string!))
                }
        if self.timestamp != nil {
                    __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp!, withQuotes: false)))
                }
        if self.float32 != nil {
                    __queryParts.append(URLQueryItem(name: "float32", value: "\(self.float32!)"))
                }
        if self.float64 != nil {
                    __queryParts.append(URLQueryItem(name: "float64", value: "\(self.float64!)"))
                }
        if self.int8 != nil {
                    __queryParts.append(URLQueryItem(name: "int8", value: "\(self.int8!)"))
                }
        if self.uint8 != nil {
                    __queryParts.append(URLQueryItem(name: "uint8", value: "\(self.uint8!)"))
                }
        if self.int16 != nil {
                    __queryParts.append(URLQueryItem(name: "int16", value: "\(self.int16!)"))
                }
        if self.uint16 != nil {
                    __queryParts.append(URLQueryItem(name: "uint16", value: "\(self.uint16!)"))
                }
        if self.int32 != nil {
                    __queryParts.append(URLQueryItem(name: "int32", value: "\(self.int32!)"))
                }
        if self.uint32 != nil {
                    __queryParts.append(URLQueryItem(name: "uint32", value: "\(self.uint32!)"))
                }
        if self.int64 != nil {
                    __queryParts.append(URLQueryItem(name: "int64", value: "\(self.int64!)"))
                }
        if self.uint64 != nil {
                    __queryParts.append(URLQueryItem(name: "uint64", value: "\(self.uint64!)"))
                }
        if self.enumerator != nil {
                    __queryParts.append(URLQueryItem(name: "enumerator", value: self.enumerator!.serialValue()))
                }
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/array.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/object.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/record.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/unionExternal.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/unionInternal.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/unionAdjacent.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/nestedObject.")
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalType/nestedArray.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalType {
var __arrayCloned: [Bool]?
                if self.array != nil {
                    __arrayCloned = []
                    for __arrayElement in self.array! {
                        
                        __arrayCloned!.append(__arrayElement)
                    }
                }

var __recordCloned: Dictionary<String, UInt64>?
                    if self.record != nil {
                        __recordCloned = Dictionary()
                        for (__recordKey, __recordValue) in self.record! {
                            
                            __recordCloned![__recordKey] = __recordValue
                        }          
                    }




var __nestedArrayCloned: [[FooObjectWithEveryOptionalTypeNestedArrayElementElement]]?
                if self.nestedArray != nil {
                    __nestedArrayCloned = []
                    for __nestedArrayElement in self.nestedArray! {
                        var __nestedArrayElementCloned: [FooObjectWithEveryOptionalTypeNestedArrayElementElement] = []
                for __nestedArrayElementElement in __nestedArrayElement {
                    
                    __nestedArrayElementCloned.append(__nestedArrayElementElement.clone())
                }
                        __nestedArrayCloned!.append(__nestedArrayElementCloned)
                    }
                }
        return FooObjectWithEveryOptionalType(
            any: self.any,
            boolean: self.boolean,
            string: self.string,
            timestamp: self.timestamp,
            float32: self.float32,
            float64: self.float64,
            int8: self.int8,
            uint8: self.uint8,
            int16: self.int16,
            uint16: self.uint16,
            int32: self.int32,
            uint32: self.uint32,
            int64: self.int64,
            uint64: self.uint64,
            enumerator: self.enumerator,
            array: __arrayCloned,
            object: self.object?.clone(),
            record: __recordCloned,
            unionExternal: self.unionExternal?.clone(),
            unionInternal: self.unionInternal?.clone(),
            unionAdjacent: self.unionAdjacent?.clone(),
            nestedObject: self.nestedObject?.clone(),
            nestedArray: __nestedArrayCloned
        )
    }
    
}
    
public enum FooObjectWithEveryOptionalTypeEnumerator: ArriClientEnum {
    case a
    case b
    case c
    public init() {
        self = .a
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "A":
                self = .a
                break;
            case "B":
                self = .b
                break;
            case "C":
                self = .c
                break;
            default:
                self = .a
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .a:
                return "A"
            case .b:
                return "B"
            case .c:
                return "C"
        }
    }
}
public struct FooObjectWithEveryOptionalTypeObject: ArriClientModel {
    public var string: String = ""
    public var boolean: Bool = false
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public init(
        string: String,
        boolean: Bool,
        timestamp: Date
    ) {
            self.string = string
            self.boolean = boolean
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        self.string = json["string"].string ?? ""
        self.boolean = json["boolean"].bool ?? false
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"string\":"
        __json += serializeString(input: self.string)
        __json += ",\"boolean\":"
        __json += "\(self.boolean)"
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "string", value: self.string))
        __queryParts.append(URLQueryItem(name: "boolean", value: "\(self.boolean)"))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeObject {

        return FooObjectWithEveryOptionalTypeObject(
            string: self.string,
            boolean: self.boolean,
            timestamp: self.timestamp
        )
    }
    
}
    

public enum FooObjectWithEveryOptionalTypeUnionExternal: ArriClientModel {
    case object(FooObjectWithEveryOptionalTypeUnionExternalObject)
    case array([String])
    case boolean(Bool)
    case nullableTimestamp(Date?)
    public init() {
        self = .object(FooObjectWithEveryOptionalTypeUnionExternalObject())
    }
    public init(json: JSON) {
        if json["object"].exists() {
                var __variantValue: FooObjectWithEveryOptionalTypeUnionExternalObject
                __variantValue = FooObjectWithEveryOptionalTypeUnionExternalObject(json: json["object"])
                self = .object(__variantValue)
        } else if json["array"].exists() {
                var __variantValue: [String]
                __variantValue = []
            for __variantValueJsonElement in json["array"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .array(__variantValue)
        } else if json["boolean"].exists() {
                var __variantValue: Bool
                __variantValue = json["boolean"].bool ?? false
                self = .boolean(__variantValue)
        } else if json["nullable-timestamp"].exists() {
                var __variantValue: Date?
                if json["nullable-timestamp"].string != nil {
                    __variantValue = parseDate(json["nullable-timestamp"].string ?? "")
                }
                self = .nullableTimestamp(__variantValue)
        } else {
            self = .object(FooObjectWithEveryOptionalTypeUnionExternalObject())
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .object(let __variantValue):
                __json += "\"object\":"
                __json += __variantValue.toJSONString()
                break
            case .array(let __variantValue):
                __json += "\"array\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                break
            case .boolean(let __variantValue):
                __json += "\"boolean\":"
                __json += "\(__variantValue)"
                break
            case .nullableTimestamp(let __variantValue):
                __json += "\"nullable-timestamp\":"
                if __variantValue != nil {
                    __json += serializeDate(__variantValue!)
                } else {
                    __json += "null" 
                }
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithEveryOptionalTypeUnionExternal.")
        return []
    }
    public func clone() -> FooObjectWithEveryOptionalTypeUnionExternal {
        switch(self) {
            case .object(let __variantValue):
                
                return .object(__variantValue.clone())
            case .array(let __variantValue):
                var __variantValueCloned: [String] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement)
                }
                return .array(__variantValueCloned)
            case .boolean(let __variantValue):
                
                return .boolean(__variantValue)
            case .nullableTimestamp(let __variantValue):
                
                return .nullableTimestamp(__variantValue)
        }
    }
}

public struct FooObjectWithEveryOptionalTypeUnionExternalObject: ArriClientModel {
    public var id: String = ""
    public var content: String = ""
    public init(
        id: String,
        content: String
    ) {
            self.id = id
            self.content = content
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.content = json["content"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"content\":"
        __json += serializeString(input: self.content)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "content", value: self.content))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeUnionExternalObject {

        return FooObjectWithEveryOptionalTypeUnionExternalObject(
            id: self.id,
            content: self.content
        )
    }
    
}
    

public enum FooObjectWithEveryOptionalTypeUnionInternal: ArriClientModel {
    case rectangle(FooObjectWithEveryOptionalTypeUnionInternalRectangle)
    case circle(FooObjectWithEveryOptionalTypeUnionInternalCircle)
    public init() {
        self = .rectangle(FooObjectWithEveryOptionalTypeUnionInternalRectangle())
    }
    public init(json: JSON) {
        let __tag = json["shape"].string ?? ""
        switch (__tag) {
            case "rectangle":
                self = .rectangle(FooObjectWithEveryOptionalTypeUnionInternalRectangle(json: json))
                break
            case "circle":
                self = .circle(FooObjectWithEveryOptionalTypeUnionInternalCircle(json: json))
                break
            default:
                self = .rectangle(FooObjectWithEveryOptionalTypeUnionInternalRectangle())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .rectangle(let __innerVal):
                return __innerVal.toJSONString()
            case .circle(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .rectangle(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .circle(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooObjectWithEveryOptionalTypeUnionInternal {
        switch(self) {
            case .rectangle(let __innerVal):
                return .rectangle(__innerVal.clone())
            case .circle(let __innerVal):
                return .circle(__innerVal.clone())
        }
    }
}

public struct FooObjectWithEveryOptionalTypeUnionInternalRectangle: ArriClientModel {
    let shape: String = "rectangle"
    public var width: Float64 = 0.0
    public var height: Float64 = 0.0
    public init(
        width: Float64,
        height: Float64
    ) {
            self.width = width
            self.height = height
    }
    public init() {}
    public init(json: JSON) {
        self.width = json["width"].double ?? 0.0
        self.height = json["height"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"rectangle\""
        __json += ",\"width\":"
        __json += "\(self.width)"
        __json += ",\"height\":"
        __json += "\(self.height)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "rectangle"))
        __queryParts.append(URLQueryItem(name: "width", value: "\(self.width)"))
        __queryParts.append(URLQueryItem(name: "height", value: "\(self.height)"))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeUnionInternalRectangle {

        return FooObjectWithEveryOptionalTypeUnionInternalRectangle(
            width: self.width,
            height: self.height
        )
    }
    
}
    

public struct FooObjectWithEveryOptionalTypeUnionInternalCircle: ArriClientModel {
    let shape: String = "circle"
    public var radius: Float64 = 0.0
    public init(
        radius: Float64
    ) {
            self.radius = radius
    }
    public init() {}
    public init(json: JSON) {
        self.radius = json["radius"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"circle\""
        __json += ",\"radius\":"
        __json += "\(self.radius)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "circle"))
        __queryParts.append(URLQueryItem(name: "radius", value: "\(self.radius)"))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeUnionInternalCircle {

        return FooObjectWithEveryOptionalTypeUnionInternalCircle(
            radius: self.radius
        )
    }
    
}
    

public enum FooObjectWithEveryOptionalTypeUnionAdjacent: ArriClientModel {
    case object(FooObjectWithEveryOptionalTypeUnionAdjacentObject)
    case array([String])
    case boolean(Bool)
    case nullableTimestamp(Date?)
    public init() {
        self = .object(FooObjectWithEveryOptionalTypeUnionAdjacentObject())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "object":
                var __variantValue: FooObjectWithEveryOptionalTypeUnionAdjacentObject
                __variantValue = FooObjectWithEveryOptionalTypeUnionAdjacentObject(json: json["data"])
                self = .object(__variantValue)
                break
            case "array":
                var __variantValue: [String]
                __variantValue = []
            for __variantValueJsonElement in json["data"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .array(__variantValue)
                break
            case "boolean":
                var __variantValue: Bool
                __variantValue = json["data"].bool ?? false
                self = .boolean(__variantValue)
                break
            case "nullable-timestamp":
                var __variantValue: Date?
                if json["data"].string != nil {
                    __variantValue = parseDate(json["data"].string ?? "")
                }
                self = .nullableTimestamp(__variantValue)
                break
            default:
                self = .object(FooObjectWithEveryOptionalTypeUnionAdjacentObject())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .object(let __variantValue):
                __json += "\"kind\":\"object\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .array(let __variantValue):
                __json += "\"kind\":\"array\",\"data\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                break
            case .boolean(let __variantValue):
                __json += "\"kind\":\"boolean\",\"data\":"
                __json += "\(__variantValue)"
                break
            case .nullableTimestamp(let __variantValue):
                __json += "\"kind\":\"nullable-timestamp\",\"data\":"
                if __variantValue != nil {
                    __json += serializeDate(__variantValue!)
                } else {
                    __json += "null" 
                }
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooObjectWithEveryOptionalTypeUnionAdjacent.")
        return []
    }
    public func clone() -> FooObjectWithEveryOptionalTypeUnionAdjacent {
        switch(self) {
            case .object(let __variantValue):
                
                return .object(__variantValue.clone())
            case .array(let __variantValue):
                var __variantValueCloned: [String] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement)
                }
                return .array(__variantValueCloned)
            case .boolean(let __variantValue):
                
                return .boolean(__variantValue)
            case .nullableTimestamp(let __variantValue):
                
                return .nullableTimestamp(__variantValue)
        }
    }
}

public struct FooObjectWithEveryOptionalTypeUnionAdjacentObject: ArriClientModel {
    public var id: String = ""
    public var content: String = ""
    public init(
        id: String,
        content: String
    ) {
            self.id = id
            self.content = content
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.content = json["content"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"content\":"
        __json += serializeString(input: self.content)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "content", value: self.content))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeUnionAdjacentObject {

        return FooObjectWithEveryOptionalTypeUnionAdjacentObject(
            id: self.id,
            content: self.content
        )
    }
    
}
    

public struct FooObjectWithEveryOptionalTypeNestedObject: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public var data: FooObjectWithEveryOptionalTypeNestedObjectData = FooObjectWithEveryOptionalTypeNestedObjectData()
    public init(
        id: String,
        timestamp: Date,
        data: FooObjectWithEveryOptionalTypeNestedObjectData
    ) {
            self.id = id
            self.timestamp = timestamp
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.data = FooObjectWithEveryOptionalTypeNestedObjectData(json: json["data"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += ",\"data\":"
        __json += self.data.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalTypeNestedObject/data.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeNestedObject {

        return FooObjectWithEveryOptionalTypeNestedObject(
            id: self.id,
            timestamp: self.timestamp,
            data: self.data.clone()
        )
    }
    
}
    
public struct FooObjectWithEveryOptionalTypeNestedObjectData: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public var data: FooObjectWithEveryOptionalTypeNestedObjectDataData = FooObjectWithEveryOptionalTypeNestedObjectDataData()
    public init(
        id: String,
        timestamp: Date,
        data: FooObjectWithEveryOptionalTypeNestedObjectDataData
    ) {
            self.id = id
            self.timestamp = timestamp
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.data = FooObjectWithEveryOptionalTypeNestedObjectDataData(json: json["data"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += ",\"data\":"
        __json += self.data.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /ObjectWithEveryOptionalTypeNestedObjectData/data.")
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeNestedObjectData {

        return FooObjectWithEveryOptionalTypeNestedObjectData(
            id: self.id,
            timestamp: self.timestamp,
            data: self.data.clone()
        )
    }
    
}
    
public struct FooObjectWithEveryOptionalTypeNestedObjectDataData: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public init(
        id: String,
        timestamp: Date
    ) {
            self.id = id
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeNestedObjectDataData {

        return FooObjectWithEveryOptionalTypeNestedObjectDataData(
            id: self.id,
            timestamp: self.timestamp
        )
    }
    
}
    

public struct FooObjectWithEveryOptionalTypeNestedArrayElementElement: ArriClientModel {
    public var id: String = ""
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public init(
        id: String,
        timestamp: Date
    ) {
            self.id = id
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        return __queryParts
    }
    public func clone() -> FooObjectWithEveryOptionalTypeNestedArrayElementElement {

        return FooObjectWithEveryOptionalTypeNestedArrayElementElement(
            id: self.id,
            timestamp: self.timestamp
        )
    }
    
}
    

public final class FooRecursiveObject: ArriClientModel {
    public var left: FooRecursiveObject?
    public var right: FooRecursiveObject?
    public var value: String = ""
    public required init(
        left: FooRecursiveObject?,
        right: FooRecursiveObject?,
        value: String
    ) {
            self.left = left
            self.right = right
            self.value = value
    }
    public required init() {}
    public required init(json: JSON) {
if json["left"].dictionary != nil {
                    self.left = FooRecursiveObject(json: json["left"])
                }
if json["right"].dictionary != nil {
                    self.right = FooRecursiveObject(json: json["right"])
                }
        self.value = json["value"].string ?? ""
    }
    public required convenience init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public required convenience init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"left\":"
if self.left != nil {
                    __json += self.left!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"right\":"
if self.right != nil {
                    __json += self.right!.toJSONString()
                } else {
                    __json += "null"
                }
        __json += ",\"value\":"
        __json += serializeString(input: self.value)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /RecursiveObject/left.")
print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /RecursiveObject/right.")
        __queryParts.append(URLQueryItem(name: "value", value: self.value))
        return __queryParts
    }
    public func clone() -> FooRecursiveObject {


        return FooRecursiveObject(
            left: self.left?.clone(),
            right: self.right?.clone(),
            value: self.value
        )
    }
    public static func == (lhs: FooRecursiveObject, rhs: FooRecursiveObject) -> Bool {
            return
               lhs.left == rhs.left &&
               lhs.right == rhs.right &&
               lhs.value == rhs.value
        }
}
    

public indirect enum FooRecursiveUnionAdjacent: ArriClientModel {
    case child(FooRecursiveUnionAdjacent)
    /// an array of child nodes
    case children([FooRecursiveUnionAdjacent])
    /// Text node
    case text(String)
    /// Shape node
    case shape(FooRecursiveUnionAdjacentShape)
    public init() {
        self = .children([])
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "child":
                var __variantValue: FooRecursiveUnionAdjacent
        __variantValue = FooRecursiveUnionAdjacent(json: json["data"])
                self = .child(__variantValue)
                break
            case "children":
                var __variantValue: [FooRecursiveUnionAdjacent]
                __variantValue = []
            for __variantValueJsonElement in json["data"].array ?? [] {
                var __variantValueJsonElementValue: FooRecursiveUnionAdjacent
                __variantValueJsonElementValue = FooRecursiveUnionAdjacent(json: __variantValueJsonElement)
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .children(__variantValue)
                break
            case "text":
                var __variantValue: String
                __variantValue = json["data"].string ?? ""
                self = .text(__variantValue)
                break
            case "shape":
                var __variantValue: FooRecursiveUnionAdjacentShape
                __variantValue = FooRecursiveUnionAdjacentShape(json: json["data"])
                self = .shape(__variantValue)
                break
            default:
                self = .children([])
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .child(let __variantValue):
                __json += "\"kind\":\"child\",\"data\":"
        __json += __variantValue.toJSONString()
                break
            case .children(let __variantValue):
                __json += "\"kind\":\"children\",\"data\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += __element.toJSONString()
            }
            __json += "]"
                break
            case .text(let __variantValue):
                __json += "\"kind\":\"text\",\"data\":"
                __json += serializeString(input: __variantValue)
                break
            case .shape(let __variantValue):
                __json += "\"kind\":\"shape\",\"data\":"
                __json += __variantValue.toJSONString()
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooRecursiveUnionAdjacent.")
        return []
    }
    public func clone() -> FooRecursiveUnionAdjacent {
        switch(self) {
            case .child(let __variantValue):
                
                return .child(__variantValue.clone())
            case .children(let __variantValue):
                var __variantValueCloned: [FooRecursiveUnionAdjacent] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement.clone())
                }
                return .children(__variantValueCloned)
            case .text(let __variantValue):
                
                return .text(__variantValue)
            case .shape(let __variantValue):
                
                return .shape(__variantValue.clone())
        }
    }
}

/// Shape node
public struct FooRecursiveUnionAdjacentShape: ArriClientModel {
    public var width: Float64 = 0.0
    public var height: Float64 = 0.0
    public var color: String = ""
    public init(
        width: Float64,
        height: Float64,
        color: String
    ) {
            self.width = width
            self.height = height
            self.color = color
    }
    public init() {}
    public init(json: JSON) {
        self.width = json["width"].double ?? 0.0
        self.height = json["height"].double ?? 0.0
        self.color = json["color"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"width\":"
        __json += "\(self.width)"
        __json += ",\"height\":"
        __json += "\(self.height)"
        __json += ",\"color\":"
        __json += serializeString(input: self.color)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "width", value: "\(self.width)"))
        __queryParts.append(URLQueryItem(name: "height", value: "\(self.height)"))
        __queryParts.append(URLQueryItem(name: "color", value: self.color))
        return __queryParts
    }
    public func clone() -> FooRecursiveUnionAdjacentShape {

        return FooRecursiveUnionAdjacentShape(
            width: self.width,
            height: self.height,
            color: self.color
        )
    }
    
}
    

public indirect enum FooRecursiveUnionExternal: ArriClientModel {
    case child(FooRecursiveUnionExternal)
    /// an array of child nodes
    case children([FooRecursiveUnionExternal])
    /// Text node
    case text(String)
    /// Shape node
    case shape(FooRecursiveUnionExternalShape)
    public init() {
        self = .children([])
    }
    public init(json: JSON) {
        if json["child"].exists() {
                var __variantValue: FooRecursiveUnionExternal
        __variantValue = FooRecursiveUnionExternal(json: json["child"])
                self = .child(__variantValue)
        } else if json["children"].exists() {
                var __variantValue: [FooRecursiveUnionExternal]
                __variantValue = []
            for __variantValueJsonElement in json["children"].array ?? [] {
                var __variantValueJsonElementValue: FooRecursiveUnionExternal
                __variantValueJsonElementValue = FooRecursiveUnionExternal(json: __variantValueJsonElement)
                __variantValue.append(__variantValueJsonElementValue)
            }
                self = .children(__variantValue)
        } else if json["text"].exists() {
                var __variantValue: String
                __variantValue = json["text"].string ?? ""
                self = .text(__variantValue)
        } else if json["shape"].exists() {
                var __variantValue: FooRecursiveUnionExternalShape
                __variantValue = FooRecursiveUnionExternalShape(json: json["shape"])
                self = .shape(__variantValue)
        } else {
            self = .children([])
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .child(let __variantValue):
                __json += "\"child\":"
        __json += __variantValue.toJSONString()
                break
            case .children(let __variantValue):
                __json += "\"children\":"
               __json += "["
            for (__index, __element) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += __element.toJSONString()
            }
            __json += "]"
                break
            case .text(let __variantValue):
                __json += "\"text\":"
                __json += serializeString(input: __variantValue)
                break
            case .shape(let __variantValue):
                __json += "\"shape\":"
                __json += __variantValue.toJSONString()
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooRecursiveUnionExternal.")
        return []
    }
    public func clone() -> FooRecursiveUnionExternal {
        switch(self) {
            case .child(let __variantValue):
                
                return .child(__variantValue.clone())
            case .children(let __variantValue):
                var __variantValueCloned: [FooRecursiveUnionExternal] = []
                for __variantValueElement in __variantValue {
                    
                    __variantValueCloned.append(__variantValueElement.clone())
                }
                return .children(__variantValueCloned)
            case .text(let __variantValue):
                
                return .text(__variantValue)
            case .shape(let __variantValue):
                
                return .shape(__variantValue.clone())
        }
    }
}

/// Shape node
public struct FooRecursiveUnionExternalShape: ArriClientModel {
    public var width: Float64 = 0.0
    public var height: Float64 = 0.0
    public var color: String = ""
    public init(
        width: Float64,
        height: Float64,
        color: String
    ) {
            self.width = width
            self.height = height
            self.color = color
    }
    public init() {}
    public init(json: JSON) {
        self.width = json["width"].double ?? 0.0
        self.height = json["height"].double ?? 0.0
        self.color = json["color"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"width\":"
        __json += "\(self.width)"
        __json += ",\"height\":"
        __json += "\(self.height)"
        __json += ",\"color\":"
        __json += serializeString(input: self.color)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "width", value: "\(self.width)"))
        __queryParts.append(URLQueryItem(name: "height", value: "\(self.height)"))
        __queryParts.append(URLQueryItem(name: "color", value: self.color))
        return __queryParts
    }
    public func clone() -> FooRecursiveUnionExternalShape {

        return FooRecursiveUnionExternalShape(
            width: self.width,
            height: self.height,
            color: self.color
        )
    }
    
}
    

public enum FooRecursiveUnionInternal: ArriClientModel {
    case child(FooRecursiveUnionInternalChild)
    case children(FooRecursiveUnionInternalChildren)
    case text(FooRecursiveUnionInternalText)
    case shape(FooRecursiveUnionInternalShape)
    public init() {
        self = .children(FooRecursiveUnionInternalChildren())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "child":
                self = .child(FooRecursiveUnionInternalChild(json: json))
                break
            case "children":
                self = .children(FooRecursiveUnionInternalChildren(json: json))
                break
            case "text":
                self = .text(FooRecursiveUnionInternalText(json: json))
                break
            case "shape":
                self = .shape(FooRecursiveUnionInternalShape(json: json))
                break
            default:
                self = .children(FooRecursiveUnionInternalChildren())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .child(let __innerVal):
                return __innerVal.toJSONString()
            case .children(let __innerVal):
                return __innerVal.toJSONString()
            case .text(let __innerVal):
                return __innerVal.toJSONString()
            case .shape(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .child(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .children(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .text(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .shape(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooRecursiveUnionInternal {
        switch(self) {
            case .child(let __innerVal):
                return .child(__innerVal.clone())
            case .children(let __innerVal):
                return .children(__innerVal.clone())
            case .text(let __innerVal):
                return .text(__innerVal.clone())
            case .shape(let __innerVal):
                return .shape(__innerVal.clone())
        }
    }
}

public final class FooRecursiveUnionInternalChild: ArriClientModel {
    let kind: String = "child"
    public var data: FooRecursiveUnionInternal = FooRecursiveUnionInternal()
    public required init(
        data: FooRecursiveUnionInternal
    ) {
            self.data = data
    }
    public required init() {}
    public required init(json: JSON) {
self.data = FooRecursiveUnionInternal(json: json["data"])
    }
    public required convenience init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public required convenience init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"child\""
        __json += ",\"data\":"
__json += self.data.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "child"))
print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /RecursiveUnionInternalChild/data.")
        return __queryParts
    }
    public func clone() -> FooRecursiveUnionInternalChild {

        return FooRecursiveUnionInternalChild(
            data: self.data.clone()
        )
    }
    public static func == (lhs: FooRecursiveUnionInternalChild, rhs: FooRecursiveUnionInternalChild) -> Bool {
            return
               lhs.kind == rhs.kind &&
               lhs.data == rhs.data
        }
}
    

public struct FooRecursiveUnionInternalChildren: ArriClientModel {
    let kind: String = "children"
    /// an array of child nodes
    public var data: [FooRecursiveUnionInternal] = []
    public init(
        data: [FooRecursiveUnionInternal]
    ) {
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.data = []
            for __dataJsonElement in json["data"].array ?? [] {
                var __dataJsonElementValue: FooRecursiveUnionInternal
                __dataJsonElementValue = FooRecursiveUnionInternal(json: __dataJsonElement)
                self.data.append(__dataJsonElementValue)
            }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"children\""
        __json += ",\"data\":"
       __json += "["
            for (__index, __element) in self.data.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += __element.toJSONString()
            }
            __json += "]"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "children"))
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /RecursiveUnionInternalChildren/data.")
        return __queryParts
    }
    public func clone() -> FooRecursiveUnionInternalChildren {
var __dataCloned: [FooRecursiveUnionInternal] = []
                for __dataElement in self.data {
                    
                    __dataCloned.append(__dataElement.clone())
                }
        return FooRecursiveUnionInternalChildren(
            data: __dataCloned
        )
    }
    
}
    

public struct FooRecursiveUnionInternalText: ArriClientModel {
    let kind: String = "text"
    /// Text node
    public var data: String = ""
    public init(
        data: String
    ) {
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.data = json["data"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"text\""
        __json += ",\"data\":"
        __json += serializeString(input: self.data)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "text"))
        __queryParts.append(URLQueryItem(name: "data", value: self.data))
        return __queryParts
    }
    public func clone() -> FooRecursiveUnionInternalText {

        return FooRecursiveUnionInternalText(
            data: self.data
        )
    }
    
}
    

public struct FooRecursiveUnionInternalShape: ArriClientModel {
    let kind: String = "shape"
    /// Shape node
    public var data: FooRecursiveUnionInternalShapeData = FooRecursiveUnionInternalShapeData()
    public init(
        data: FooRecursiveUnionInternalShapeData
    ) {
            self.data = data
    }
    public init() {}
    public init(json: JSON) {
        self.data = FooRecursiveUnionInternalShapeData(json: json["data"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"shape\""
        __json += ",\"data\":"
        __json += self.data.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "shape"))
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /RecursiveUnionInternalShape/data.")
        return __queryParts
    }
    public func clone() -> FooRecursiveUnionInternalShape {

        return FooRecursiveUnionInternalShape(
            data: self.data.clone()
        )
    }
    
}
    
/// Shape node
public struct FooRecursiveUnionInternalShapeData: ArriClientModel {
    public var width: Float64 = 0.0
    public var height: Float64 = 0.0
    public var color: String = ""
    public init(
        width: Float64,
        height: Float64,
        color: String
    ) {
            self.width = width
            self.height = height
            self.color = color
    }
    public init() {}
    public init(json: JSON) {
        self.width = json["width"].double ?? 0.0
        self.height = json["height"].double ?? 0.0
        self.color = json["color"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"width\":"
        __json += "\(self.width)"
        __json += ",\"height\":"
        __json += "\(self.height)"
        __json += ",\"color\":"
        __json += serializeString(input: self.color)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "width", value: "\(self.width)"))
        __queryParts.append(URLQueryItem(name: "height", value: "\(self.height)"))
        __queryParts.append(URLQueryItem(name: "color", value: self.color))
        return __queryParts
    }
    public func clone() -> FooRecursiveUnionInternalShapeData {

        return FooRecursiveUnionInternalShapeData(
            width: self.width,
            height: self.height,
            color: self.color
        )
    }
    
}
    

public enum FooUnionInternalGetRequest: ArriClientModel {
    case withFields(FooUnionInternalGetRequestWithFields)
    case empty(FooUnionInternalGetRequestEmpty)
    public init() {
        self = .withFields(FooUnionInternalGetRequestWithFields())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "with-fields":
                self = .withFields(FooUnionInternalGetRequestWithFields(json: json))
                break
            case "empty":
                self = .empty(FooUnionInternalGetRequestEmpty(json: json))
                break
            default:
                self = .withFields(FooUnionInternalGetRequestWithFields())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .withFields(let __innerVal):
                return __innerVal.toJSONString()
            case .empty(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .withFields(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .empty(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooUnionInternalGetRequest {
        switch(self) {
            case .withFields(let __innerVal):
                return .withFields(__innerVal.clone())
            case .empty(let __innerVal):
                return .empty(__innerVal.clone())
        }
    }
}

public struct FooUnionInternalGetRequestWithFields: ArriClientModel {
    let kind: String = "with-fields"
    public var string: String = ""
    public var nullableString: String?
    public var float64: Float64 = 0.0
    public var int64: Int64 = 0
    public var boolean: Bool = false
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public var nullableEnum: FooUnionInternalGetRequestWithFieldsNullableEnum?
    public var optionalString: String?
    public init(
        string: String,
        nullableString: String?,
        float64: Float64,
        int64: Int64,
        boolean: Bool,
        timestamp: Date,
        nullableEnum: FooUnionInternalGetRequestWithFieldsNullableEnum?,
        optionalString: String?
    ) {
            self.string = string
            self.nullableString = nullableString
            self.float64 = float64
            self.int64 = int64
            self.boolean = boolean
            self.timestamp = timestamp
            self.nullableEnum = nullableEnum
            self.optionalString = optionalString
    }
    public init() {}
    public init(json: JSON) {
        self.string = json["string"].string ?? ""
        if json["nullableString"].string != nil {
            self.nullableString = json["nullableString"].string
        }
        self.float64 = json["float64"].double ?? 0.0
        self.int64 = Int64(json["int64"].string ?? "0") ?? 0
        self.boolean = json["boolean"].bool ?? false
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        if json["nullableEnum"].string != nil {
                    self.nullableEnum = FooUnionInternalGetRequestWithFieldsNullableEnum(serialValue: json["nullableEnum"].string ?? "")
                }
        if json["optionalString"].exists() {
            self.optionalString = json["optionalString"].string    
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"with-fields\""
        __json += ",\"string\":"
        __json += serializeString(input: self.string)
        __json += ",\"nullableString\":"
        if self.nullableString != nil {
                    __json += serializeString(input: self.nullableString!)
                } else {
                    __json += "null" 
                }
        __json += ",\"float64\":"
        __json += "\(self.float64)"
        __json += ",\"int64\":"
        __json += "\"\(self.int64)\""
        __json += ",\"boolean\":"
        __json += "\(self.boolean)"
        __json += ",\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += ",\"nullableEnum\":"
        if self.nullableEnum != nil {
                    __json += "\"\(self.nullableEnum!.serialValue())\""
                } else {
                    __json += "null" 
                }
        if self.optionalString != nil {
                    __json += ",\"optionalString\":"
        __json += serializeString(input: self.optionalString!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "with-fields"))
        __queryParts.append(URLQueryItem(name: "string", value: self.string))
        if self.nullableString != nil {
                    __queryParts.append(URLQueryItem(name: "nullableString", value: self.nullableString!))
                } else {
                    __queryParts.append(URLQueryItem(name: "nullableString", value: "null")) 
                }
        __queryParts.append(URLQueryItem(name: "float64", value: "\(self.float64)"))
        __queryParts.append(URLQueryItem(name: "int64", value: "\(self.int64)"))
        __queryParts.append(URLQueryItem(name: "boolean", value: "\(self.boolean)"))
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        if self.nullableEnum != nil {
                    __queryParts.append(URLQueryItem(name: "nullableEnum", value: self.nullableEnum!.serialValue()))
                } else {
                    __queryParts.append(URLQueryItem(name: "nullableEnum", value: "null")) 
                }
        if self.optionalString != nil {
                    __queryParts.append(URLQueryItem(name: "optionalString", value: self.optionalString!))
                }
        return __queryParts
    }
    public func clone() -> FooUnionInternalGetRequestWithFields {

        return FooUnionInternalGetRequestWithFields(
            string: self.string,
            nullableString: self.nullableString,
            float64: self.float64,
            int64: self.int64,
            boolean: self.boolean,
            timestamp: self.timestamp,
            nullableEnum: self.nullableEnum,
            optionalString: self.optionalString
        )
    }
    
}
    
public enum FooUnionInternalGetRequestWithFieldsNullableEnum: ArriClientEnum {
    case a
    case b
    public init() {
        self = .a
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "A":
                self = .a
                break;
            case "B":
                self = .b
                break;
            default:
                self = .a
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .a:
                return "A"
            case .b:
                return "B"
        }
    }
}
public struct FooUnionInternalGetRequestEmpty: ArriClientModel {
    let kind: String = "empty"
    public init(

    ) {

    }
    
    public init(json: JSON) {

    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"empty\""
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "empty"))
        return __queryParts
    }
    public func clone() -> FooUnionInternalGetRequestEmpty {

        return FooUnionInternalGetRequestEmpty(

        )
    }
    
}
    

public struct FooUnionVariantShapes: ArriClientModel {
    public var `internal`: FooUnionVariantShapesInternal = FooUnionVariantShapesInternal()
    public var external: FooUnionVariantShapesExternal = FooUnionVariantShapesExternal()
    public var adjacent: FooUnionVariantShapesAdjacent = FooUnionVariantShapesAdjacent()
    public init(
        `internal`: FooUnionVariantShapesInternal,
        external: FooUnionVariantShapesExternal,
        adjacent: FooUnionVariantShapesAdjacent
    ) {
            self.`internal` = `internal`
            self.external = external
            self.adjacent = adjacent
    }
    public init() {}
    public init(json: JSON) {
        self.`internal` = FooUnionVariantShapesInternal(json: json["internal"])
        self.external = FooUnionVariantShapesExternal(json: json["external"])
        self.adjacent = FooUnionVariantShapesAdjacent(json: json["adjacent"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"internal\":"
        __json += self.`internal`.toJSONString()
        __json += ",\"external\":"
        __json += self.external.toJSONString()
        __json += ",\"adjacent\":"
        __json += self.adjacent.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantShapes/internal.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantShapes/external.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantShapes/adjacent.")
        return []
    }
    public func clone() -> FooUnionVariantShapes {



        return FooUnionVariantShapes(
            `internal`: self.`internal`.clone(),
            external: self.external.clone(),
            adjacent: self.adjacent.clone()
        )
    }
    
}
    
public enum FooUnionVariantShapesInternal: ArriClientModel {
    case empty(FooUnionVariantShapesInternalEmpty)
    case allOptional(FooUnionVariantShapesInternalAllOptional)
    case mixed(FooUnionVariantShapesInternalMixed)
    case nested(FooUnionVariantShapesInternalNested)
    public init() {
        self = .empty(FooUnionVariantShapesInternalEmpty())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "empty":
                self = .empty(FooUnionVariantShapesInternalEmpty(json: json))
                break
            case "all-optional":
                self = .allOptional(FooUnionVariantShapesInternalAllOptional(json: json))
                break
            case "mixed":
                self = .mixed(FooUnionVariantShapesInternalMixed(json: json))
                break
            case "nested":
                self = .nested(FooUnionVariantShapesInternalNested(json: json))
                break
            default:
                self = .empty(FooUnionVariantShapesInternalEmpty())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .empty(let __innerVal):
                return __innerVal.toJSONString()
            case .allOptional(let __innerVal):
                return __innerVal.toJSONString()
            case .mixed(let __innerVal):
                return __innerVal.toJSONString()
            case .nested(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .empty(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .allOptional(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .mixed(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .nested(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooUnionVariantShapesInternal {
        switch(self) {
            case .empty(let __innerVal):
                return .empty(__innerVal.clone())
            case .allOptional(let __innerVal):
                return .allOptional(__innerVal.clone())
            case .mixed(let __innerVal):
                return .mixed(__innerVal.clone())
            case .nested(let __innerVal):
                return .nested(__innerVal.clone())
        }
    }
}

public struct FooUnionVariantShapesInternalEmpty: ArriClientModel {
    let kind: String = "empty"
    public init(

    ) {

    }
    
    public init(json: JSON) {

    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"empty\""
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "empty"))
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesInternalEmpty {

        return FooUnionVariantShapesInternalEmpty(

        )
    }
    
}
    

public struct FooUnionVariantShapesInternalAllOptional: ArriClientModel {
    let kind: String = "all-optional"
    public var first: String?
    public var second: Int32?
    public init(
        first: String?,
        second: Int32?
    ) {
            self.first = first
            self.second = second
    }
    public init() {}
    public init(json: JSON) {
        if json["first"].exists() {
            self.first = json["first"].string    
        }
        if json["second"].exists() {
                    self.second = json["second"].int32
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"all-optional\""
        if self.first != nil {
                    __json += ",\"first\":"
        __json += serializeString(input: self.first!)
        }
        if self.second != nil {
                    __json += ",\"second\":"
        __json += "\(self.second!)"
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "all-optional"))
        if self.first != nil {
                    __queryParts.append(URLQueryItem(name: "first", value: self.first!))
                }
        if self.second != nil {
                    __queryParts.append(URLQueryItem(name: "second", value: "\(self.second!)"))
                }
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesInternalAllOptional {

        return FooUnionVariantShapesInternalAllOptional(
            first: self.first,
            second: self.second
        )
    }
    
}
    

public struct FooUnionVariantShapesInternalMixed: ArriClientModel {
    let kind: String = "mixed"
    public var required: String = ""
    public var nullable: String?
    public var optional: String?
    public init(
        required: String,
        nullable: String?,
        optional: String?
    ) {
            self.required = required
            self.nullable = nullable
            self.optional = optional
    }
    public init() {}
    public init(json: JSON) {
        self.required = json["required"].string ?? ""
        if json["nullable"].string != nil {
            self.nullable = json["nullable"].string
        }
        if json["optional"].exists() {
            self.optional = json["optional"].string    
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"mixed\""
        __json += ",\"required\":"
        __json += serializeString(input: self.required)
        __json += ",\"nullable\":"
        if self.nullable != nil {
                    __json += serializeString(input: self.nullable!)
                } else {
                    __json += "null" 
                }
        if self.optional != nil {
                    __json += ",\"optional\":"
        __json += serializeString(input: self.optional!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "mixed"))
        __queryParts.append(URLQueryItem(name: "required", value: self.required))
        if self.nullable != nil {
                    __queryParts.append(URLQueryItem(name: "nullable", value: self.nullable!))
                } else {
                    __queryParts.append(URLQueryItem(name: "nullable", value: "null")) 
                }
        if self.optional != nil {
                    __queryParts.append(URLQueryItem(name: "optional", value: self.optional!))
                }
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesInternalMixed {

        return FooUnionVariantShapesInternalMixed(
            required: self.required,
            nullable: self.nullable,
            optional: self.optional
        )
    }
    
}
    

public struct FooUnionVariantShapesInternalNested: ArriClientModel {
    let kind: String = "nested"
    public var array: [FooUnionVariantShapesInternalNestedArrayElement] = []
    public var record: Dictionary<String, Int64> = Dictionary()
    public var object: FooUnionVariantShapesInternalNestedObject = FooUnionVariantShapesInternalNestedObject()
    public init(
        array: [FooUnionVariantShapesInternalNestedArrayElement],
        record: Dictionary<String, Int64>,
        object: FooUnionVariantShapesInternalNestedObject
    ) {
            self.array = array
            self.record = record
            self.object = object
    }
    public init() {}
    public init(json: JSON) {
        self.array = []
            for __arrayJsonElement in json["array"].array ?? [] {
                var __arrayJsonElementValue: FooUnionVariantShapesInternalNestedArrayElement
                        __arrayJsonElementValue = FooUnionVariantShapesInternalNestedArrayElement(json: __arrayJsonElement)
                self.array.append(__arrayJsonElementValue)
            }
        self.record = Dictionary()
            for (__key, __value) in json["record"].dictionary ?? Dictionary() {
                var __parsedValue: Int64
                        __parsedValue = Int64(__value.string ?? "0") ?? 0
                self.record[__key] = __parsedValue            
            }
        self.object = FooUnionVariantShapesInternalNestedObject(json: json["object"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"nested\""
        __json += ",\"array\":"
       __json += "["
            for (__index, __element) in self.array.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += __element.toJSONString()
            }
            __json += "]"
        __json += ",\"record\":"
        __json += "{"
            for (__index, (__key, __value)) in self.record.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += "\"\(__value)\""
            }
            __json += "}"
        __json += ",\"object\":"
        __json += self.object.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "nested"))
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /UnionVariantShapesInternalNested/array.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /UnionVariantShapesInternalNested/record.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /UnionVariantShapesInternalNested/object.")
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesInternalNested {
var __arrayCloned: [FooUnionVariantShapesInternalNestedArrayElement] = []
                for __arrayElement in self.array {
                    
                    __arrayCloned.append(__arrayElement.clone())
                }
var __recordCloned: Dictionary<String, Int64> = Dictionary()
                    for (__recordKey, __recordValue) in self.record {
                        
                        __recordCloned[__recordKey] = __recordValue
                    }

        return FooUnionVariantShapesInternalNested(
            array: __arrayCloned,
            record: __recordCloned,
            object: self.object.clone()
        )
    }
    
}
    
public struct FooUnionVariantShapesInternalNestedArrayElement: ArriClientModel {
    public var id: String = ""
    public init(
        id: String
    ) {
            self.id = id
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesInternalNestedArrayElement {

        return FooUnionVariantShapesInternalNestedArrayElement(
            id: self.id
        )
    }
    
}
    

public struct FooUnionVariantShapesInternalNestedObject: ArriClientModel {
    public var timestamp: Date = Date(timeIntervalSince1970: 0)
    public init(
        timestamp: Date
    ) {
            self.timestamp = timestamp
    }
    public init() {}
    public init(json: JSON) {
        self.timestamp = parseDate(json["timestamp"].string ?? "") ?? Date(timeIntervalSince1970: 0)
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"timestamp\":"
        __json += serializeDate(self.timestamp)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "timestamp", value: serializeDate(self.timestamp, withQuotes: false)))
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesInternalNestedObject {

        return FooUnionVariantShapesInternalNestedObject(
            timestamp: self.timestamp
        )
    }
    
}
    

public enum FooUnionVariantShapesExternal: ArriClientModel {
    case empty(FooUnionVariantShapesExternalEmpty)
    case allOptional(FooUnionVariantShapesExternalAllOptional)
    case mixed(FooUnionVariantShapesExternalMixed)
    public init() {
        self = .empty(FooUnionVariantShapesExternalEmpty())
    }
    public init(json: JSON) {
        if json["empty"].exists() {
                var __variantValue: FooUnionVariantShapesExternalEmpty
                __variantValue = FooUnionVariantShapesExternalEmpty(json: json["empty"])
                self = .empty(__variantValue)
        } else if json["all-optional"].exists() {
                var __variantValue: FooUnionVariantShapesExternalAllOptional
                __variantValue = FooUnionVariantShapesExternalAllOptional(json: json["all-optional"])
                self = .allOptional(__variantValue)
        } else if json["mixed"].exists() {
                var __variantValue: FooUnionVariantShapesExternalMixed
                __variantValue = FooUnionVariantShapesExternalMixed(json: json["mixed"])
                self = .mixed(__variantValue)
        } else {
            self = .empty(FooUnionVariantShapesExternalEmpty())
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .empty(let __variantValue):
                __json += "\"empty\":"
                __json += __variantValue.toJSONString()
                break
            case .allOptional(let __variantValue):
                __json += "\"all-optional\":"
                __json += __variantValue.toJSONString()
                break
            case .mixed(let __variantValue):
                __json += "\"mixed\":"
                __json += __variantValue.toJSONString()
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantShapesExternal.")
        return []
    }
    public func clone() -> FooUnionVariantShapesExternal {
        switch(self) {
            case .empty(let __variantValue):
                
                return .empty(__variantValue.clone())
            case .allOptional(let __variantValue):
                
                return .allOptional(__variantValue.clone())
            case .mixed(let __variantValue):
                
                return .mixed(__variantValue.clone())
        }
    }
}

public struct FooUnionVariantShapesExternalEmpty: ArriClientModel {

    public init(

    ) {

    }
    
    public init(json: JSON) {

    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
      var __numKeys = 0

        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        

        return []
    }
    public func clone() -> FooUnionVariantShapesExternalEmpty {

        return FooUnionVariantShapesExternalEmpty(

        )
    }
    
}
    

public struct FooUnionVariantShapesExternalAllOptional: ArriClientModel {
    public var first: String?
    public var second: Int32?
    public init(
        first: String?,
        second: Int32?
    ) {
            self.first = first
            self.second = second
    }
    public init() {}
    public init(json: JSON) {
        if json["first"].exists() {
            self.first = json["first"].string    
        }
        if json["second"].exists() {
                    self.second = json["second"].int32
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
      var __numKeys = 0
        if self.first != nil {
                        __json += "\"first\":"
        __json += serializeString(input: self.first!)            
__numKeys += 1
        }
        if self.second != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"second\":"
        __json += "\(self.second!)"            
__numKeys += 1
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        if self.first != nil {
                    __queryParts.append(URLQueryItem(name: "first", value: self.first!))
                }
        if self.second != nil {
                    __queryParts.append(URLQueryItem(name: "second", value: "\(self.second!)"))
                }
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesExternalAllOptional {

        return FooUnionVariantShapesExternalAllOptional(
            first: self.first,
            second: self.second
        )
    }
    
}
    

public struct FooUnionVariantShapesExternalMixed: ArriClientModel {
    public var required: String = ""
    public var nullable: String?
    public var optional: String?
    public init(
        required: String,
        nullable: String?,
        optional: String?
    ) {
            self.required = required
            self.nullable = nullable
            self.optional = optional
    }
    public init() {}
    public init(json: JSON) {
        self.required = json["required"].string ?? ""
        if json["nullable"].string != nil {
            self.nullable = json["nullable"].string
        }
        if json["optional"].exists() {
            self.optional = json["optional"].string    
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"required\":"
        __json += serializeString(input: self.required)
        __json += ",\"nullable\":"
        if self.nullable != nil {
                    __json += serializeString(input: self.nullable!)
                } else {
                    __json += "null" 
                }
        if self.optional != nil {
                    __json += ",\"optional\":"
        __json += serializeString(input: self.optional!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "required", value: self.required))
        if self.nullable != nil {
                    __queryParts.append(URLQueryItem(name: "nullable", value: self.nullable!))
                } else {
                    __queryParts.append(URLQueryItem(name: "nullable", value: "null")) 
                }
        if self.optional != nil {
                    __queryParts.append(URLQueryItem(name: "optional", value: self.optional!))
                }
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesExternalMixed {

        return FooUnionVariantShapesExternalMixed(
            required: self.required,
            nullable: self.nullable,
            optional: self.optional
        )
    }
    
}
    

public enum FooUnionVariantShapesAdjacent: ArriClientModel {
    case empty(FooUnionVariantShapesAdjacentEmpty)
    case allOptional(FooUnionVariantShapesAdjacentAllOptional)
    case mixed(FooUnionVariantShapesAdjacentMixed)
    public init() {
        self = .empty(FooUnionVariantShapesAdjacentEmpty())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "empty":
                var __variantValue: FooUnionVariantShapesAdjacentEmpty
                __variantValue = FooUnionVariantShapesAdjacentEmpty(json: json["data"])
                self = .empty(__variantValue)
                break
            case "all-optional":
                var __variantValue: FooUnionVariantShapesAdjacentAllOptional
                __variantValue = FooUnionVariantShapesAdjacentAllOptional(json: json["data"])
                self = .allOptional(__variantValue)
                break
            case "mixed":
                var __variantValue: FooUnionVariantShapesAdjacentMixed
                __variantValue = FooUnionVariantShapesAdjacentMixed(json: json["data"])
                self = .mixed(__variantValue)
                break
            default:
                self = .empty(FooUnionVariantShapesAdjacentEmpty())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .empty(let __variantValue):
                __json += "\"kind\":\"empty\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .allOptional(let __variantValue):
                __json += "\"kind\":\"all-optional\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .mixed(let __variantValue):
                __json += "\"kind\":\"mixed\",\"data\":"
                __json += __variantValue.toJSONString()
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantShapesAdjacent.")
        return []
    }
    public func clone() -> FooUnionVariantShapesAdjacent {
        switch(self) {
            case .empty(let __variantValue):
                
                return .empty(__variantValue.clone())
            case .allOptional(let __variantValue):
                
                return .allOptional(__variantValue.clone())
            case .mixed(let __variantValue):
                
                return .mixed(__variantValue.clone())
        }
    }
}

public struct FooUnionVariantShapesAdjacentEmpty: ArriClientModel {

    public init(

    ) {

    }
    
    public init(json: JSON) {

    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
      var __numKeys = 0

        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        

        return []
    }
    public func clone() -> FooUnionVariantShapesAdjacentEmpty {

        return FooUnionVariantShapesAdjacentEmpty(

        )
    }
    
}
    

public struct FooUnionVariantShapesAdjacentAllOptional: ArriClientModel {
    public var first: String?
    public var second: Int32?
    public init(
        first: String?,
        second: Int32?
    ) {
            self.first = first
            self.second = second
    }
    public init() {}
    public init(json: JSON) {
        if json["first"].exists() {
            self.first = json["first"].string    
        }
        if json["second"].exists() {
                    self.second = json["second"].int32
                }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
      var __numKeys = 0
        if self.first != nil {
                        __json += "\"first\":"
        __json += serializeString(input: self.first!)            
__numKeys += 1
        }
        if self.second != nil {
                        if __numKeys > 0 {
                    __json += ","
                }
            __json += "\"second\":"
        __json += "\(self.second!)"            
__numKeys += 1
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        if self.first != nil {
                    __queryParts.append(URLQueryItem(name: "first", value: self.first!))
                }
        if self.second != nil {
                    __queryParts.append(URLQueryItem(name: "second", value: "\(self.second!)"))
                }
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesAdjacentAllOptional {

        return FooUnionVariantShapesAdjacentAllOptional(
            first: self.first,
            second: self.second
        )
    }
    
}
    

public struct FooUnionVariantShapesAdjacentMixed: ArriClientModel {
    public var required: String = ""
    public var nullable: String?
    public var optional: String?
    public init(
        required: String,
        nullable: String?,
        optional: String?
    ) {
            self.required = required
            self.nullable = nullable
            self.optional = optional
    }
    public init() {}
    public init(json: JSON) {
        self.required = json["required"].string ?? ""
        if json["nullable"].string != nil {
            self.nullable = json["nullable"].string
        }
        if json["optional"].exists() {
            self.optional = json["optional"].string    
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"required\":"
        __json += serializeString(input: self.required)
        __json += ",\"nullable\":"
        if self.nullable != nil {
                    __json += serializeString(input: self.nullable!)
                } else {
                    __json += "null" 
                }
        if self.optional != nil {
                    __json += ",\"optional\":"
        __json += serializeString(input: self.optional!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "required", value: self.required))
        if self.nullable != nil {
                    __queryParts.append(URLQueryItem(name: "nullable", value: self.nullable!))
                } else {
                    __queryParts.append(URLQueryItem(name: "nullable", value: "null")) 
                }
        if self.optional != nil {
                    __queryParts.append(URLQueryItem(name: "optional", value: self.optional!))
                }
        return __queryParts
    }
    public func clone() -> FooUnionVariantShapesAdjacentMixed {

        return FooUnionVariantShapesAdjacentMixed(
            required: self.required,
            nullable: self.nullable,
            optional: self.optional
        )
    }
    
}
    

public struct FooUnionVariantTypes: ArriClientModel {
    public var external: FooUnionVariantTypesExternal = FooUnionVariantTypesExternal()
    public var adjacent: FooUnionVariantTypesAdjacent = FooUnionVariantTypesAdjacent()
    public var `internal`: FooUnionVariantTypesInternal = FooUnionVariantTypesInternal()
    public init(
        external: FooUnionVariantTypesExternal,
        adjacent: FooUnionVariantTypesAdjacent,
        `internal`: FooUnionVariantTypesInternal
    ) {
            self.external = external
            self.adjacent = adjacent
            self.`internal` = `internal`
    }
    public init() {}
    public init(json: JSON) {
        self.external = FooUnionVariantTypesExternal(json: json["external"])
        self.adjacent = FooUnionVariantTypesAdjacent(json: json["adjacent"])
        self.`internal` = FooUnionVariantTypesInternal(json: json["internal"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"external\":"
        __json += self.external.toJSONString()
        __json += ",\"adjacent\":"
        __json += self.adjacent.toJSONString()
        __json += ",\"internal\":"
        __json += self.`internal`.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantTypes/external.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantTypes/adjacent.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantTypes/internal.")
        return []
    }
    public func clone() -> FooUnionVariantTypes {



        return FooUnionVariantTypes(
            external: self.external.clone(),
            adjacent: self.adjacent.clone(),
            `internal`: self.`internal`.clone()
        )
    }
    
}
    
public enum FooUnionVariantTypesExternal: ArriClientModel {
    case string(String)
    case int64(Int64)
    case uint64(UInt64)
    case float64(Float64)
    case enumerator(FooUnionVariantTypesExternalEnumerator)
    case record(Dictionary<String, String>)
    case any(JSON)
    case nullableString(String?)
    case nullableArray([String]?)
    case externalUnion(FooUnionVariantTypesExternalExternalUnion)
    case internalUnion(FooUnionVariantTypesExternalInternalUnion)
    case adjacentUnion(FooUnionVariantTypesExternalAdjacentUnion)
    case `class`(String)
    case `default`(String)
    public init() {
        self = .string("")
    }
    public init(json: JSON) {
        if json["string"].exists() {
                var __variantValue: String
                __variantValue = json["string"].string ?? ""
                self = .string(__variantValue)
        } else if json["int64"].exists() {
                var __variantValue: Int64
                __variantValue = Int64(json["int64"].string ?? "0") ?? 0
                self = .int64(__variantValue)
        } else if json["uint64"].exists() {
                var __variantValue: UInt64
                __variantValue = UInt64(json["uint64"].string ?? "0") ?? 0
                self = .uint64(__variantValue)
        } else if json["float64"].exists() {
                var __variantValue: Float64
                __variantValue = json["float64"].double ?? 0.0
                self = .float64(__variantValue)
        } else if json["enumerator"].exists() {
                var __variantValue: FooUnionVariantTypesExternalEnumerator
                __variantValue = FooUnionVariantTypesExternalEnumerator(serialValue: json["enumerator"].string ?? "")
                self = .enumerator(__variantValue)
        } else if json["record"].exists() {
                var __variantValue: Dictionary<String, String>
                __variantValue = Dictionary()
            for (__key, __value) in json["record"].dictionary ?? Dictionary() {
                var __parsedValue: String
                        __parsedValue = __value.string ?? ""
                __variantValue[__key] = __parsedValue            
            }
                self = .record(__variantValue)
        } else if json["any"].exists() {
                var __variantValue: JSON
                __variantValue = json["any"]
                self = .any(__variantValue)
        } else if json["nullableString"].exists() {
                var __variantValue: String?
                if json["nullableString"].string != nil {
            __variantValue = json["nullableString"].string
        }
                self = .nullableString(__variantValue)
        } else if json["nullableArray"].exists() {
                var __variantValue: [String]?
                if json["nullableArray"].array != nil {
        __variantValue = []
            for __variantValueJsonElement in json["nullableArray"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue!.append(__variantValueJsonElementValue)
            }
                }
                self = .nullableArray(__variantValue)
        } else if json["externalUnion"].exists() {
                var __variantValue: FooUnionVariantTypesExternalExternalUnion
                __variantValue = FooUnionVariantTypesExternalExternalUnion(json: json["externalUnion"])
                self = .externalUnion(__variantValue)
        } else if json["internalUnion"].exists() {
                var __variantValue: FooUnionVariantTypesExternalInternalUnion
                __variantValue = FooUnionVariantTypesExternalInternalUnion(json: json["internalUnion"])
                self = .internalUnion(__variantValue)
        } else if json["adjacentUnion"].exists() {
                var __variantValue: FooUnionVariantTypesExternalAdjacentUnion
                __variantValue = FooUnionVariantTypesExternalAdjacentUnion(json: json["adjacentUnion"])
                self = .adjacentUnion(__variantValue)
        } else if json["class"].exists() {
                var __variantValue: String
                __variantValue = json["class"].string ?? ""
                self = .`class`(__variantValue)
        } else if json["default"].exists() {
                var __variantValue: String
                __variantValue = json["default"].string ?? ""
                self = .`default`(__variantValue)
        } else {
            self = .string("")
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .string(let __variantValue):
                __json += "\"string\":"
                __json += serializeString(input: __variantValue)
                break
            case .int64(let __variantValue):
                __json += "\"int64\":"
                __json += "\"\(__variantValue)\""
                break
            case .uint64(let __variantValue):
                __json += "\"uint64\":"
                __json += "\"\(__variantValue)\""
                break
            case .float64(let __variantValue):
                __json += "\"float64\":"
                __json += "\(__variantValue)"
                break
            case .enumerator(let __variantValue):
                __json += "\"enumerator\":"
                __json += "\"\(__variantValue.serialValue())\""
                break
            case .record(let __variantValue):
                __json += "\"record\":"
                __json += "{"
            for (__index, (__key, __value)) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += serializeString(input: __value)
            }
            __json += "}"
                break
            case .any(let __variantValue):
                __json += "\"any\":"
                __json += serializeAny(input: __variantValue)
                break
            case .nullableString(let __variantValue):
                __json += "\"nullableString\":"
                if __variantValue != nil {
                    __json += serializeString(input: __variantValue!)
                } else {
                    __json += "null" 
                }
                break
            case .nullableArray(let __variantValue):
                __json += "\"nullableArray\":"
                if __variantValue != nil {
                           __json += "["
            for (__index, __element) in __variantValue!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                } else {
                    __json += "null" 
                }
                break
            case .externalUnion(let __variantValue):
                __json += "\"externalUnion\":"
                __json += __variantValue.toJSONString()
                break
            case .internalUnion(let __variantValue):
                __json += "\"internalUnion\":"
                __json += __variantValue.toJSONString()
                break
            case .adjacentUnion(let __variantValue):
                __json += "\"adjacentUnion\":"
                __json += __variantValue.toJSONString()
                break
            case .`class`(let __variantValue):
                __json += "\"class\":"
                __json += serializeString(input: __variantValue)
                break
            case .`default`(let __variantValue):
                __json += "\"default\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesExternal.")
        return []
    }
    public func clone() -> FooUnionVariantTypesExternal {
        switch(self) {
            case .string(let __variantValue):
                
                return .string(__variantValue)
            case .int64(let __variantValue):
                
                return .int64(__variantValue)
            case .uint64(let __variantValue):
                
                return .uint64(__variantValue)
            case .float64(let __variantValue):
                
                return .float64(__variantValue)
            case .enumerator(let __variantValue):
                
                return .enumerator(__variantValue)
            case .record(let __variantValue):
                var __variantValueCloned: Dictionary<String, String> = Dictionary()
                    for (__variantValueKey, __variantValueValue) in __variantValue {
                        
                        __variantValueCloned[__variantValueKey] = __variantValueValue
                    }
                return .record(__variantValueCloned)
            case .any(let __variantValue):
                
                return .any(__variantValue)
            case .nullableString(let __variantValue):
                
                return .nullableString(__variantValue)
            case .nullableArray(let __variantValue):
                var __variantValueCloned: [String]?
                if __variantValue != nil {
                    __variantValueCloned = []
                    for __variantValueElement in __variantValue! {
                        
                        __variantValueCloned!.append(__variantValueElement)
                    }
                }
                return .nullableArray(__variantValueCloned)
            case .externalUnion(let __variantValue):
                
                return .externalUnion(__variantValue.clone())
            case .internalUnion(let __variantValue):
                
                return .internalUnion(__variantValue.clone())
            case .adjacentUnion(let __variantValue):
                
                return .adjacentUnion(__variantValue.clone())
            case .`class`(let __variantValue):
                
                return .`class`(__variantValue)
            case .`default`(let __variantValue):
                
                return .`default`(__variantValue)
        }
    }
}

public enum FooUnionVariantTypesExternalEnumerator: ArriClientEnum {
    case a
    case b
    public init() {
        self = .a
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "A":
                self = .a
                break;
            case "B":
                self = .b
                break;
            default:
                self = .a
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .a:
                return "A"
            case .b:
                return "B"
        }
    }
}
public enum FooUnionVariantTypesExternalExternalUnion: ArriClientModel {
    case text(String)
    public init() {
        self = .text("")
    }
    public init(json: JSON) {
        if json["text"].exists() {
                var __variantValue: String
                __variantValue = json["text"].string ?? ""
                self = .text(__variantValue)
        } else {
            self = .text("")
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .text(let __variantValue):
                __json += "\"text\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesExternalExternalUnion.")
        return []
    }
    public func clone() -> FooUnionVariantTypesExternalExternalUnion {
        switch(self) {
            case .text(let __variantValue):
                
                return .text(__variantValue)
        }
    }
}


public enum FooUnionVariantTypesExternalInternalUnion: ArriClientModel {
    case circle(FooUnionVariantTypesExternalInternalUnionCircle)
    public init() {
        self = .circle(FooUnionVariantTypesExternalInternalUnionCircle())
    }
    public init(json: JSON) {
        let __tag = json["shape"].string ?? ""
        switch (__tag) {
            case "circle":
                self = .circle(FooUnionVariantTypesExternalInternalUnionCircle(json: json))
                break
            default:
                self = .circle(FooUnionVariantTypesExternalInternalUnionCircle())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .circle(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .circle(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooUnionVariantTypesExternalInternalUnion {
        switch(self) {
            case .circle(let __innerVal):
                return .circle(__innerVal.clone())
        }
    }
}

public struct FooUnionVariantTypesExternalInternalUnionCircle: ArriClientModel {
    let shape: String = "circle"
    public var radius: Float64 = 0.0
    public init(
        radius: Float64
    ) {
            self.radius = radius
    }
    public init() {}
    public init(json: JSON) {
        self.radius = json["radius"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"circle\""
        __json += ",\"radius\":"
        __json += "\(self.radius)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "circle"))
        __queryParts.append(URLQueryItem(name: "radius", value: "\(self.radius)"))
        return __queryParts
    }
    public func clone() -> FooUnionVariantTypesExternalInternalUnionCircle {

        return FooUnionVariantTypesExternalInternalUnionCircle(
            radius: self.radius
        )
    }
    
}
    

public enum FooUnionVariantTypesExternalAdjacentUnion: ArriClientModel {
    case text(String)
    public init() {
        self = .text("")
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "text":
                var __variantValue: String
                __variantValue = json["data"].string ?? ""
                self = .text(__variantValue)
                break
            default:
                self = .text("")
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .text(let __variantValue):
                __json += "\"kind\":\"text\",\"data\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesExternalAdjacentUnion.")
        return []
    }
    public func clone() -> FooUnionVariantTypesExternalAdjacentUnion {
        switch(self) {
            case .text(let __variantValue):
                
                return .text(__variantValue)
        }
    }
}


public enum FooUnionVariantTypesAdjacent: ArriClientModel {
    case string(String)
    case int64(Int64)
    case uint64(UInt64)
    case float64(Float64)
    case enumerator(FooUnionVariantTypesAdjacentEnumerator)
    case record(Dictionary<String, String>)
    case any(JSON)
    case nullableString(String?)
    case nullableArray([String]?)
    case externalUnion(FooUnionVariantTypesAdjacentExternalUnion)
    case internalUnion(FooUnionVariantTypesAdjacentInternalUnion)
    case adjacentUnion(FooUnionVariantTypesAdjacentAdjacentUnion)
    case `class`(String)
    case `default`(String)
    public init() {
        self = .string("")
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "string":
                var __variantValue: String
                __variantValue = json["data"].string ?? ""
                self = .string(__variantValue)
                break
            case "int64":
                var __variantValue: Int64
                __variantValue = Int64(json["data"].string ?? "0") ?? 0
                self = .int64(__variantValue)
                break
            case "uint64":
                var __variantValue: UInt64
                __variantValue = UInt64(json["data"].string ?? "0") ?? 0
                self = .uint64(__variantValue)
                break
            case "float64":
                var __variantValue: Float64
                __variantValue = json["data"].double ?? 0.0
                self = .float64(__variantValue)
                break
            case "enumerator":
                var __variantValue: FooUnionVariantTypesAdjacentEnumerator
                __variantValue = FooUnionVariantTypesAdjacentEnumerator(serialValue: json["data"].string ?? "")
                self = .enumerator(__variantValue)
                break
            case "record":
                var __variantValue: Dictionary<String, String>
                __variantValue = Dictionary()
            for (__key, __value) in json["data"].dictionary ?? Dictionary() {
                var __parsedValue: String
                        __parsedValue = __value.string ?? ""
                __variantValue[__key] = __parsedValue            
            }
                self = .record(__variantValue)
                break
            case "any":
                var __variantValue: JSON
                __variantValue = json["data"]
                self = .any(__variantValue)
                break
            case "nullableString":
                var __variantValue: String?
                if json["data"].string != nil {
            __variantValue = json["data"].string
        }
                self = .nullableString(__variantValue)
                break
            case "nullableArray":
                var __variantValue: [String]?
                if json["data"].array != nil {
        __variantValue = []
            for __variantValueJsonElement in json["data"].array ?? [] {
                var __variantValueJsonElementValue: String
                        __variantValueJsonElementValue = __variantValueJsonElement.string ?? ""
                __variantValue!.append(__variantValueJsonElementValue)
            }
                }
                self = .nullableArray(__variantValue)
                break
            case "externalUnion":
                var __variantValue: FooUnionVariantTypesAdjacentExternalUnion
                __variantValue = FooUnionVariantTypesAdjacentExternalUnion(json: json["data"])
                self = .externalUnion(__variantValue)
                break
            case "internalUnion":
                var __variantValue: FooUnionVariantTypesAdjacentInternalUnion
                __variantValue = FooUnionVariantTypesAdjacentInternalUnion(json: json["data"])
                self = .internalUnion(__variantValue)
                break
            case "adjacentUnion":
                var __variantValue: FooUnionVariantTypesAdjacentAdjacentUnion
                __variantValue = FooUnionVariantTypesAdjacentAdjacentUnion(json: json["data"])
                self = .adjacentUnion(__variantValue)
                break
            case "class":
                var __variantValue: String
                __variantValue = json["data"].string ?? ""
                self = .`class`(__variantValue)
                break
            case "default":
                var __variantValue: String
                __variantValue = json["data"].string ?? ""
                self = .`default`(__variantValue)
                break
            default:
                self = .string("")
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .string(let __variantValue):
                __json += "\"kind\":\"string\",\"data\":"
                __json += serializeString(input: __variantValue)
                break
            case .int64(let __variantValue):
                __json += "\"kind\":\"int64\",\"data\":"
                __json += "\"\(__variantValue)\""
                break
            case .uint64(let __variantValue):
                __json += "\"kind\":\"uint64\",\"data\":"
                __json += "\"\(__variantValue)\""
                break
            case .float64(let __variantValue):
                __json += "\"kind\":\"float64\",\"data\":"
                __json += "\(__variantValue)"
                break
            case .enumerator(let __variantValue):
                __json += "\"kind\":\"enumerator\",\"data\":"
                __json += "\"\(__variantValue.serialValue())\""
                break
            case .record(let __variantValue):
                __json += "\"kind\":\"record\",\"data\":"
                __json += "{"
            for (__index, (__key, __value)) in __variantValue.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += serializeString(input: __value)
            }
            __json += "}"
                break
            case .any(let __variantValue):
                __json += "\"kind\":\"any\",\"data\":"
                __json += serializeAny(input: __variantValue)
                break
            case .nullableString(let __variantValue):
                __json += "\"kind\":\"nullableString\",\"data\":"
                if __variantValue != nil {
                    __json += serializeString(input: __variantValue!)
                } else {
                    __json += "null" 
                }
                break
            case .nullableArray(let __variantValue):
                __json += "\"kind\":\"nullableArray\",\"data\":"
                if __variantValue != nil {
                           __json += "["
            for (__index, __element) in __variantValue!.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeString(input: __element)
            }
            __json += "]"
                } else {
                    __json += "null" 
                }
                break
            case .externalUnion(let __variantValue):
                __json += "\"kind\":\"externalUnion\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .internalUnion(let __variantValue):
                __json += "\"kind\":\"internalUnion\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .adjacentUnion(let __variantValue):
                __json += "\"kind\":\"adjacentUnion\",\"data\":"
                __json += __variantValue.toJSONString()
                break
            case .`class`(let __variantValue):
                __json += "\"kind\":\"class\",\"data\":"
                __json += serializeString(input: __variantValue)
                break
            case .`default`(let __variantValue):
                __json += "\"kind\":\"default\",\"data\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesAdjacent.")
        return []
    }
    public func clone() -> FooUnionVariantTypesAdjacent {
        switch(self) {
            case .string(let __variantValue):
                
                return .string(__variantValue)
            case .int64(let __variantValue):
                
                return .int64(__variantValue)
            case .uint64(let __variantValue):
                
                return .uint64(__variantValue)
            case .float64(let __variantValue):
                
                return .float64(__variantValue)
            case .enumerator(let __variantValue):
                
                return .enumerator(__variantValue)
            case .record(let __variantValue):
                var __variantValueCloned: Dictionary<String, String> = Dictionary()
                    for (__variantValueKey, __variantValueValue) in __variantValue {
                        
                        __variantValueCloned[__variantValueKey] = __variantValueValue
                    }
                return .record(__variantValueCloned)
            case .any(let __variantValue):
                
                return .any(__variantValue)
            case .nullableString(let __variantValue):
                
                return .nullableString(__variantValue)
            case .nullableArray(let __variantValue):
                var __variantValueCloned: [String]?
                if __variantValue != nil {
                    __variantValueCloned = []
                    for __variantValueElement in __variantValue! {
                        
                        __variantValueCloned!.append(__variantValueElement)
                    }
                }
                return .nullableArray(__variantValueCloned)
            case .externalUnion(let __variantValue):
                
                return .externalUnion(__variantValue.clone())
            case .internalUnion(let __variantValue):
                
                return .internalUnion(__variantValue.clone())
            case .adjacentUnion(let __variantValue):
                
                return .adjacentUnion(__variantValue.clone())
            case .`class`(let __variantValue):
                
                return .`class`(__variantValue)
            case .`default`(let __variantValue):
                
                return .`default`(__variantValue)
        }
    }
}

public enum FooUnionVariantTypesAdjacentEnumerator: ArriClientEnum {
    case a
    case b
    public init() {
        self = .a
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "A":
                self = .a
                break;
            case "B":
                self = .b
                break;
            default:
                self = .a
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .a:
                return "A"
            case .b:
                return "B"
        }
    }
}
public enum FooUnionVariantTypesAdjacentExternalUnion: ArriClientModel {
    case text(String)
    public init() {
        self = .text("")
    }
    public init(json: JSON) {
        if json["text"].exists() {
                var __variantValue: String
                __variantValue = json["text"].string ?? ""
                self = .text(__variantValue)
        } else {
            self = .text("")
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .text(let __variantValue):
                __json += "\"text\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesAdjacentExternalUnion.")
        return []
    }
    public func clone() -> FooUnionVariantTypesAdjacentExternalUnion {
        switch(self) {
            case .text(let __variantValue):
                
                return .text(__variantValue)
        }
    }
}


public enum FooUnionVariantTypesAdjacentInternalUnion: ArriClientModel {
    case circle(FooUnionVariantTypesAdjacentInternalUnionCircle)
    public init() {
        self = .circle(FooUnionVariantTypesAdjacentInternalUnionCircle())
    }
    public init(json: JSON) {
        let __tag = json["shape"].string ?? ""
        switch (__tag) {
            case "circle":
                self = .circle(FooUnionVariantTypesAdjacentInternalUnionCircle(json: json))
                break
            default:
                self = .circle(FooUnionVariantTypesAdjacentInternalUnionCircle())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .circle(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .circle(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooUnionVariantTypesAdjacentInternalUnion {
        switch(self) {
            case .circle(let __innerVal):
                return .circle(__innerVal.clone())
        }
    }
}

public struct FooUnionVariantTypesAdjacentInternalUnionCircle: ArriClientModel {
    let shape: String = "circle"
    public var radius: Float64 = 0.0
    public init(
        radius: Float64
    ) {
            self.radius = radius
    }
    public init() {}
    public init(json: JSON) {
        self.radius = json["radius"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"circle\""
        __json += ",\"radius\":"
        __json += "\(self.radius)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "circle"))
        __queryParts.append(URLQueryItem(name: "radius", value: "\(self.radius)"))
        return __queryParts
    }
    public func clone() -> FooUnionVariantTypesAdjacentInternalUnionCircle {

        return FooUnionVariantTypesAdjacentInternalUnionCircle(
            radius: self.radius
        )
    }
    
}
    

public enum FooUnionVariantTypesAdjacentAdjacentUnion: ArriClientModel {
    case text(String)
    public init() {
        self = .text("")
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "text":
                var __variantValue: String
                __variantValue = json["data"].string ?? ""
                self = .text(__variantValue)
                break
            default:
                self = .text("")
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .text(let __variantValue):
                __json += "\"kind\":\"text\",\"data\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesAdjacentAdjacentUnion.")
        return []
    }
    public func clone() -> FooUnionVariantTypesAdjacentAdjacentUnion {
        switch(self) {
            case .text(let __variantValue):
                
                return .text(__variantValue)
        }
    }
}


public enum FooUnionVariantTypesInternal: ArriClientModel {
    case `class`(FooUnionVariantTypesInternalClass)
    case `default`(FooUnionVariantTypesInternalDefault)
    public init() {
        self = .`class`(FooUnionVariantTypesInternalClass())
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "class":
                self = .`class`(FooUnionVariantTypesInternalClass(json: json))
                break
            case "default":
                self = .`default`(FooUnionVariantTypesInternalDefault(json: json))
                break
            default:
                self = .`class`(FooUnionVariantTypesInternalClass())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .`class`(let __innerVal):
                return __innerVal.toJSONString()
            case .`default`(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .`class`(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .`default`(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooUnionVariantTypesInternal {
        switch(self) {
            case .`class`(let __innerVal):
                return .`class`(__innerVal.clone())
            case .`default`(let __innerVal):
                return .`default`(__innerVal.clone())
        }
    }
}

public struct FooUnionVariantTypesInternalClass: ArriClientModel {
    let kind: String = "class"
    public var `for`: String = ""
    public var `default`: String = ""
    public init(
        `for`: String,
        `default`: String
    ) {
            self.`for` = `for`
            self.`default` = `default`
    }
    public init() {}
    public init(json: JSON) {
        self.`for` = json["for"].string ?? ""
        self.`default` = json["default"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"class\""
        __json += ",\"for\":"
        __json += serializeString(input: self.`for`)
        __json += ",\"default\":"
        __json += serializeString(input: self.`default`)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "class"))
        __queryParts.append(URLQueryItem(name: "for", value: self.`for`))
        __queryParts.append(URLQueryItem(name: "default", value: self.`default`))
        return __queryParts
    }
    public func clone() -> FooUnionVariantTypesInternalClass {

        return FooUnionVariantTypesInternalClass(
            for: self.`for`,
            default: self.`default`
        )
    }
    
}
    

public struct FooUnionVariantTypesInternalDefault: ArriClientModel {
    let kind: String = "default"
    public var `class`: String = ""
    public var internalUnion: FooUnionVariantTypesInternalDefaultInternalUnion = FooUnionVariantTypesInternalDefaultInternalUnion()
    public var adjacentUnion: FooUnionVariantTypesInternalDefaultAdjacentUnion = FooUnionVariantTypesInternalDefaultAdjacentUnion()
    public var externalUnion: FooUnionVariantTypesInternalDefaultExternalUnion = FooUnionVariantTypesInternalDefaultExternalUnion()
    public init(
        `class`: String,
        internalUnion: FooUnionVariantTypesInternalDefaultInternalUnion,
        adjacentUnion: FooUnionVariantTypesInternalDefaultAdjacentUnion,
        externalUnion: FooUnionVariantTypesInternalDefaultExternalUnion
    ) {
            self.`class` = `class`
            self.internalUnion = internalUnion
            self.adjacentUnion = adjacentUnion
            self.externalUnion = externalUnion
    }
    public init() {}
    public init(json: JSON) {
        self.`class` = json["class"].string ?? ""
        self.internalUnion = FooUnionVariantTypesInternalDefaultInternalUnion(json: json["internalUnion"])
        self.adjacentUnion = FooUnionVariantTypesInternalDefaultAdjacentUnion(json: json["adjacentUnion"])
        self.externalUnion = FooUnionVariantTypesInternalDefaultExternalUnion(json: json["externalUnion"])
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"kind\":\"default\""
        __json += ",\"class\":"
        __json += serializeString(input: self.`class`)
        __json += ",\"internalUnion\":"
        __json += self.internalUnion.toJSONString()
        __json += ",\"adjacentUnion\":"
        __json += self.adjacentUnion.toJSONString()
        __json += ",\"externalUnion\":"
        __json += self.externalUnion.toJSONString()
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "kind", value: "default"))
        __queryParts.append(URLQueryItem(name: "class", value: self.`class`))
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantTypesInternalDefault/internalUnion.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantTypesInternalDefault/adjacentUnion.")
        print("[WARNING] nested unions cannot be serialized to query params. Skipping field at /UnionVariantTypesInternalDefault/externalUnion.")
        return __queryParts
    }
    public func clone() -> FooUnionVariantTypesInternalDefault {



        return FooUnionVariantTypesInternalDefault(
            class: self.`class`,
            internalUnion: self.internalUnion.clone(),
            adjacentUnion: self.adjacentUnion.clone(),
            externalUnion: self.externalUnion.clone()
        )
    }
    
}
    
public enum FooUnionVariantTypesInternalDefaultInternalUnion: ArriClientModel {
    case circle(FooUnionVariantTypesInternalDefaultInternalUnionCircle)
    public init() {
        self = .circle(FooUnionVariantTypesInternalDefaultInternalUnionCircle())
    }
    public init(json: JSON) {
        let __tag = json["shape"].string ?? ""
        switch (__tag) {
            case "circle":
                self = .circle(FooUnionVariantTypesInternalDefaultInternalUnionCircle(json: json))
                break
            default:
                self = .circle(FooUnionVariantTypesInternalDefaultInternalUnionCircle())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .circle(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .circle(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooUnionVariantTypesInternalDefaultInternalUnion {
        switch(self) {
            case .circle(let __innerVal):
                return .circle(__innerVal.clone())
        }
    }
}

public struct FooUnionVariantTypesInternalDefaultInternalUnionCircle: ArriClientModel {
    let shape: String = "circle"
    public var radius: Float64 = 0.0
    public init(
        radius: Float64
    ) {
            self.radius = radius
    }
    public init() {}
    public init(json: JSON) {
        self.radius = json["radius"].double ?? 0.0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"shape\":\"circle\""
        __json += ",\"radius\":"
        __json += "\(self.radius)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "shape", value: "circle"))
        __queryParts.append(URLQueryItem(name: "radius", value: "\(self.radius)"))
        return __queryParts
    }
    public func clone() -> FooUnionVariantTypesInternalDefaultInternalUnionCircle {

        return FooUnionVariantTypesInternalDefaultInternalUnionCircle(
            radius: self.radius
        )
    }
    
}
    

public enum FooUnionVariantTypesInternalDefaultAdjacentUnion: ArriClientModel {
    case text(String)
    public init() {
        self = .text("")
    }
    public init(json: JSON) {
        let __tag = json["kind"].string ?? ""
        switch (__tag) {
            case "text":
                var __variantValue: String
                __variantValue = json["data"].string ?? ""
                self = .text(__variantValue)
                break
            default:
                self = .text("")
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .text(let __variantValue):
                __json += "\"kind\":\"text\",\"data\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesInternalDefaultAdjacentUnion.")
        return []
    }
    public func clone() -> FooUnionVariantTypesInternalDefaultAdjacentUnion {
        switch(self) {
            case .text(let __variantValue):
                
                return .text(__variantValue)
        }
    }
}


public enum FooUnionVariantTypesInternalDefaultExternalUnion: ArriClientModel {
    case text(String)
    public init() {
        self = .text("")
    }
    public init(json: JSON) {
        if json["text"].exists() {
                var __variantValue: String
                __variantValue = json["text"].string ?? ""
                self = .text(__variantValue)
        } else {
            self = .text("")
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"
        switch(self) {
            case .text(let __variantValue):
                __json += "\"text\":"
                __json += serializeString(input: __variantValue)
                break
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        print("[WARNING] unions cannot be serialized to query params. Skipping FooUnionVariantTypesInternalDefaultExternalUnion.")
        return []
    }
    public func clone() -> FooUnionVariantTypesInternalDefaultExternalUnion {
        switch(self) {
            case .text(let __variantValue):
                
                return .text(__variantValue)
        }
    }
}


public struct FooAutoReconnectParams: ArriClientModel {
    public var messageCount: UInt8 = 0
    public init(
        messageCount: UInt8
    ) {
            self.messageCount = messageCount
    }
    public init() {}
    public init(json: JSON) {
        self.messageCount = json["messageCount"].uInt8 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"messageCount\":"
        __json += "\(self.messageCount)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "messageCount", value: "\(self.messageCount)"))
        return __queryParts
    }
    public func clone() -> FooAutoReconnectParams {

        return FooAutoReconnectParams(
            messageCount: self.messageCount
        )
    }
    
}
    

public struct FooAutoReconnectResponse: ArriClientModel {
    public var count: UInt8 = 0
    public var message: String = ""
    public init(
        count: UInt8,
        message: String
    ) {
            self.count = count
            self.message = message
    }
    public init() {}
    public init(json: JSON) {
        self.count = json["count"].uInt8 ?? 0
        self.message = json["message"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"count\":"
        __json += "\(self.count)"
        __json += ",\"message\":"
        __json += serializeString(input: self.message)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "count", value: "\(self.count)"))
        __queryParts.append(URLQueryItem(name: "message", value: self.message))
        return __queryParts
    }
    public func clone() -> FooAutoReconnectResponse {

        return FooAutoReconnectResponse(
            count: self.count,
            message: self.message
        )
    }
    
}
    

public struct FooStreamLargeObjectsResponse: ArriClientModel {
    public var numbers: [Float64] = []
    public var objects: [FooStreamLargeObjectsResponseObjectsElement] = []
    public init(
        numbers: [Float64],
        objects: [FooStreamLargeObjectsResponseObjectsElement]
    ) {
            self.numbers = numbers
            self.objects = objects
    }
    public init() {}
    public init(json: JSON) {
        self.numbers = []
            for __numbersJsonElement in json["numbers"].array ?? [] {
                var __numbersJsonElementValue: Float64
                        __numbersJsonElementValue = __numbersJsonElement.double ?? 0.0
                self.numbers.append(__numbersJsonElementValue)
            }
        self.objects = []
            for __objectsJsonElement in json["objects"].array ?? [] {
                var __objectsJsonElementValue: FooStreamLargeObjectsResponseObjectsElement
                        __objectsJsonElementValue = FooStreamLargeObjectsResponseObjectsElement(json: __objectsJsonElement)
                self.objects.append(__objectsJsonElementValue)
            }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"numbers\":"
       __json += "["
            for (__index, __element) in self.numbers.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += "\(__element)"
            }
            __json += "]"
        __json += ",\"objects\":"
       __json += "["
            for (__index, __element) in self.objects.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += __element.toJSONString()
            }
            __json += "]"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /StreamLargeObjectsResponse/numbers.")
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /StreamLargeObjectsResponse/objects.")
        return []
    }
    public func clone() -> FooStreamLargeObjectsResponse {
var __numbersCloned: [Float64] = []
                for __numbersElement in self.numbers {
                    
                    __numbersCloned.append(__numbersElement)
                }
var __objectsCloned: [FooStreamLargeObjectsResponseObjectsElement] = []
                for __objectsElement in self.objects {
                    
                    __objectsCloned.append(__objectsElement.clone())
                }
        return FooStreamLargeObjectsResponse(
            numbers: __numbersCloned,
            objects: __objectsCloned
        )
    }
    
}
    
public struct FooStreamLargeObjectsResponseObjectsElement: ArriClientModel {
    public var id: String = ""
    public var name: String = ""
    public var email: String = ""
    public init(
        id: String,
        name: String,
        email: String
    ) {
            self.id = id
            self.name = name
            self.email = email
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.name = json["name"].string ?? ""
        self.email = json["email"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"name\":"
        __json += serializeString(input: self.name)
        __json += ",\"email\":"
        __json += serializeString(input: self.email)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "name", value: self.name))
        __queryParts.append(URLQueryItem(name: "email", value: self.email))
        return __queryParts
    }
    public func clone() -> FooStreamLargeObjectsResponseObjectsElement {

        return FooStreamLargeObjectsResponseObjectsElement(
            id: self.id,
            name: self.name,
            email: self.email
        )
    }
    
}
    

public struct FooChatMessageParams: ArriClientModel {
    public var channelId: String = ""
    public init(
        channelId: String
    ) {
            self.channelId = channelId
    }
    public init() {}
    public init(json: JSON) {
        self.channelId = json["channelId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"channelId\":"
        __json += serializeString(input: self.channelId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "channelId", value: self.channelId))
        return __queryParts
    }
    public func clone() -> FooChatMessageParams {

        return FooChatMessageParams(
            channelId: self.channelId
        )
    }
    
}
    

public enum FooChatMessage: ArriClientModel {
    case text(FooChatMessageText)
    case image(FooChatMessageImage)
    case url(FooChatMessageUrl)
    public init() {
        self = .text(FooChatMessageText())
    }
    public init(json: JSON) {
        let __tag = json["messageType"].string ?? ""
        switch (__tag) {
            case "TEXT":
                self = .text(FooChatMessageText(json: json))
                break
            case "IMAGE":
                self = .image(FooChatMessageImage(json: json))
                break
            case "URL":
                self = .url(FooChatMessageUrl(json: json))
                break
            default:
                self = .text(FooChatMessageText())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .text(let __innerVal):
                return __innerVal.toJSONString()
            case .image(let __innerVal):
                return __innerVal.toJSONString()
            case .url(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .text(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .image(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .url(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooChatMessage {
        switch(self) {
            case .text(let __innerVal):
                return .text(__innerVal.clone())
            case .image(let __innerVal):
                return .image(__innerVal.clone())
            case .url(let __innerVal):
                return .url(__innerVal.clone())
        }
    }
}

public struct FooChatMessageText: ArriClientModel {
    let messageType: String = "TEXT"
    public var id: String = ""
    public var channelId: String = ""
    public var userId: String = ""
    public var date: Date = Date(timeIntervalSince1970: 0)
    public var text: String = ""
    public init(
        id: String,
        channelId: String,
        userId: String,
        date: Date,
        text: String
    ) {
            self.id = id
            self.channelId = channelId
            self.userId = userId
            self.date = date
            self.text = text
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.channelId = json["channelId"].string ?? ""
        self.userId = json["userId"].string ?? ""
        self.date = parseDate(json["date"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.text = json["text"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"messageType\":\"TEXT\""
        __json += ",\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"channelId\":"
        __json += serializeString(input: self.channelId)
        __json += ",\"userId\":"
        __json += serializeString(input: self.userId)
        __json += ",\"date\":"
        __json += serializeDate(self.date)
        __json += ",\"text\":"
        __json += serializeString(input: self.text)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "messageType", value: "TEXT"))
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "channelId", value: self.channelId))
        __queryParts.append(URLQueryItem(name: "userId", value: self.userId))
        __queryParts.append(URLQueryItem(name: "date", value: serializeDate(self.date, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "text", value: self.text))
        return __queryParts
    }
    public func clone() -> FooChatMessageText {

        return FooChatMessageText(
            id: self.id,
            channelId: self.channelId,
            userId: self.userId,
            date: self.date,
            text: self.text
        )
    }
    
}
    

public struct FooChatMessageImage: ArriClientModel {
    let messageType: String = "IMAGE"
    public var id: String = ""
    public var channelId: String = ""
    public var userId: String = ""
    public var date: Date = Date(timeIntervalSince1970: 0)
    public var image: String = ""
    public init(
        id: String,
        channelId: String,
        userId: String,
        date: Date,
        image: String
    ) {
            self.id = id
            self.channelId = channelId
            self.userId = userId
            self.date = date
            self.image = image
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.channelId = json["channelId"].string ?? ""
        self.userId = json["userId"].string ?? ""
        self.date = parseDate(json["date"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.image = json["image"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"messageType\":\"IMAGE\""
        __json += ",\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"channelId\":"
        __json += serializeString(input: self.channelId)
        __json += ",\"userId\":"
        __json += serializeString(input: self.userId)
        __json += ",\"date\":"
        __json += serializeDate(self.date)
        __json += ",\"image\":"
        __json += serializeString(input: self.image)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "messageType", value: "IMAGE"))
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "channelId", value: self.channelId))
        __queryParts.append(URLQueryItem(name: "userId", value: self.userId))
        __queryParts.append(URLQueryItem(name: "date", value: serializeDate(self.date, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "image", value: self.image))
        return __queryParts
    }
    public func clone() -> FooChatMessageImage {

        return FooChatMessageImage(
            id: self.id,
            channelId: self.channelId,
            userId: self.userId,
            date: self.date,
            image: self.image
        )
    }
    
}
    

public struct FooChatMessageUrl: ArriClientModel {
    let messageType: String = "URL"
    public var id: String = ""
    public var channelId: String = ""
    public var userId: String = ""
    public var date: Date = Date(timeIntervalSince1970: 0)
    public var url: String = ""
    public init(
        id: String,
        channelId: String,
        userId: String,
        date: Date,
        url: String
    ) {
            self.id = id
            self.channelId = channelId
            self.userId = userId
            self.date = date
            self.url = url
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.channelId = json["channelId"].string ?? ""
        self.userId = json["userId"].string ?? ""
        self.date = parseDate(json["date"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.url = json["url"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"messageType\":\"URL\""
        __json += ",\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"channelId\":"
        __json += serializeString(input: self.channelId)
        __json += ",\"userId\":"
        __json += serializeString(input: self.userId)
        __json += ",\"date\":"
        __json += serializeDate(self.date)
        __json += ",\"url\":"
        __json += serializeString(input: self.url)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "messageType", value: "URL"))
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "channelId", value: self.channelId))
        __queryParts.append(URLQueryItem(name: "userId", value: self.userId))
        __queryParts.append(URLQueryItem(name: "date", value: serializeDate(self.date, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "url", value: self.url))
        return __queryParts
    }
    public func clone() -> FooChatMessageUrl {

        return FooChatMessageUrl(
            id: self.id,
            channelId: self.channelId,
            userId: self.userId,
            date: self.date,
            url: self.url
        )
    }
    
}
    

public struct FooStreamResumableParams: ArriClientModel {
    public var total: UInt16 = 0
    public var perConnection: UInt16 = 0
    public init(
        total: UInt16,
        perConnection: UInt16
    ) {
            self.total = total
            self.perConnection = perConnection
    }
    public init() {}
    public init(json: JSON) {
        self.total = json["total"].uInt16 ?? 0
        self.perConnection = json["perConnection"].uInt16 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"total\":"
        __json += "\(self.total)"
        __json += ",\"perConnection\":"
        __json += "\(self.perConnection)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "total", value: "\(self.total)"))
        __queryParts.append(URLQueryItem(name: "perConnection", value: "\(self.perConnection)"))
        return __queryParts
    }
    public func clone() -> FooStreamResumableParams {

        return FooStreamResumableParams(
            total: self.total,
            perConnection: self.perConnection
        )
    }
    
}
    

public struct FooStreamResumableResponse: ArriClientModel {
    public var index: UInt16 = 0
    public init(
        index: UInt16
    ) {
            self.index = index
    }
    public init() {}
    public init(json: JSON) {
        self.index = json["index"].uInt16 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"index\":"
        __json += "\(self.index)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "index", value: "\(self.index)"))
        return __queryParts
    }
    public func clone() -> FooStreamResumableResponse {

        return FooStreamResumableResponse(
            index: self.index
        )
    }
    
}
    

public struct FooStreamRetryWithNewCredentialsResponse: ArriClientModel {
    public var message: String = ""
    public init(
        message: String
    ) {
            self.message = message
    }
    public init() {}
    public init(json: JSON) {
        self.message = json["message"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"message\":"
        __json += serializeString(input: self.message)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "message", value: self.message))
        return __queryParts
    }
    public func clone() -> FooStreamRetryWithNewCredentialsResponse {

        return FooStreamRetryWithNewCredentialsResponse(
            message: self.message
        )
    }
    
}
    

public struct FooStreamThenFailParams: ArriClientModel {
    public var itemCount: UInt8 = 0
    public init(
        itemCount: UInt8
    ) {
            self.itemCount = itemCount
    }
    public init() {}
    public init(json: JSON) {
        self.itemCount = json["itemCount"].uInt8 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"itemCount\":"
        __json += "\(self.itemCount)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "itemCount", value: "\(self.itemCount)"))
        return __queryParts
    }
    public func clone() -> FooStreamThenFailParams {

        return FooStreamThenFailParams(
            itemCount: self.itemCount
        )
    }
    
}
    

public struct FooStreamThenFailResponse: ArriClientModel {
    public var index: UInt8 = 0
    public init(
        index: UInt8
    ) {
            self.index = index
    }
    public init() {}
    public init(json: JSON) {
        self.index = json["index"].uInt8 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"index\":"
        __json += "\(self.index)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "index", value: "\(self.index)"))
        return __queryParts
    }
    public func clone() -> FooStreamThenFailResponse {

        return FooStreamThenFailResponse(
            index: self.index
        )
    }
    
}
    

public struct FooStreamUntilCancelledResponse: ArriClientModel {
    public var index: UInt32 = 0
    public init(
        index: UInt32
    ) {
            self.index = index
    }
    public init() {}
    public init(json: JSON) {
        self.index = json["index"].uInt32 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"index\":"
        __json += "\(self.index)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "index", value: "\(self.index)"))
        return __queryParts
    }
    public func clone() -> FooStreamUntilCancelledResponse {

        return FooStreamUntilCancelledResponse(
            index: self.index
        )
    }
    
}
    

public struct FooStreamWithPauseParams: ArriClientModel {
    public var pauseMs: UInt32 = 0
    public init(
        pauseMs: UInt32
    ) {
            self.pauseMs = pauseMs
    }
    public init() {}
    public init(json: JSON) {
        self.pauseMs = json["pauseMs"].uInt32 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"pauseMs\":"
        __json += "\(self.pauseMs)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "pauseMs", value: "\(self.pauseMs)"))
        return __queryParts
    }
    public func clone() -> FooStreamWithPauseParams {

        return FooStreamWithPauseParams(
            pauseMs: self.pauseMs
        )
    }
    
}
    

public struct FooStreamWithPauseResponse: ArriClientModel {
    public var index: UInt8 = 0
    public init(
        index: UInt8
    ) {
            self.index = index
    }
    public init() {}
    public init(json: JSON) {
        self.index = json["index"].uInt8 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"index\":"
        __json += "\(self.index)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "index", value: "\(self.index)"))
        return __queryParts
    }
    public func clone() -> FooStreamWithPauseResponse {

        return FooStreamWithPauseResponse(
            index: self.index
        )
    }
    
}
    

public struct FooUploadChatMessagesResult: ArriClientModel {
    public var count: UInt32 = 0
    public var messages: [FooChatMessage] = []
    public init(
        count: UInt32,
        messages: [FooChatMessage]
    ) {
            self.count = count
            self.messages = messages
    }
    public init() {}
    public init(json: JSON) {
        self.count = json["count"].uInt32 ?? 0
        self.messages = []
            for __messagesJsonElement in json["messages"].array ?? [] {
                var __messagesJsonElementValue: FooChatMessage
                        __messagesJsonElementValue = FooChatMessage(json: __messagesJsonElement)
                self.messages.append(__messagesJsonElementValue)
            }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"count\":"
        __json += "\(self.count)"
        __json += ",\"messages\":"
       __json += "["
            for (__index, __element) in self.messages.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += __element.toJSONString()
            }
            __json += "]"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "count", value: "\(self.count)"))
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /UploadChatMessagesResult/messages.")
        return __queryParts
    }
    public func clone() -> FooUploadChatMessagesResult {
var __messagesCloned: [FooChatMessage] = []
                for __messagesElement in self.messages {
                    
                    __messagesCloned.append(__messagesElement.clone())
                }
        return FooUploadChatMessagesResult(
            count: self.count,
            messages: __messagesCloned
        )
    }
    
}
    

public struct FooUploadThenFailResponse: ArriClientModel {
    public var count: UInt32 = 0
    public init(
        count: UInt32
    ) {
            self.count = count
    }
    public init() {}
    public init(json: JSON) {
        self.count = json["count"].uInt32 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"count\":"
        __json += "\(self.count)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "count", value: "\(self.count)"))
        return __queryParts
    }
    public func clone() -> FooUploadThenFailResponse {

        return FooUploadThenFailResponse(
            count: self.count
        )
    }
    
}
    

public struct FooUploadUntilCancelledItem: ArriClientModel {
    public var index: UInt32 = 0
    public init(
        index: UInt32
    ) {
            self.index = index
    }
    public init() {}
    public init(json: JSON) {
        self.index = json["index"].uInt32 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"index\":"
        __json += "\(self.index)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "index", value: "\(self.index)"))
        return __queryParts
    }
    public func clone() -> FooUploadUntilCancelledItem {

        return FooUploadUntilCancelledItem(
            index: self.index
        )
    }
    
}
    

public struct FooUploadUntilCancelledResponse: ArriClientModel {
    public var count: UInt32 = 0
    public init(
        count: UInt32
    ) {
            self.count = count
    }
    public init() {}
    public init(json: JSON) {
        self.count = json["count"].uInt32 ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"count\":"
        __json += "\(self.count)"
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "count", value: "\(self.count)"))
        return __queryParts
    }
    public func clone() -> FooUploadUntilCancelledResponse {

        return FooUploadUntilCancelledResponse(
            count: self.count
        )
    }
    
}
    

public struct FooUsersWatchUserInput: ArriClientModel {
    public var userId: String = ""
    public init(
        userId: String
    ) {
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.userId = json["userId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"userId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "userId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooUsersWatchUserInput {

        return FooUsersWatchUserInput(
            userId: self.userId
        )
    }
    
}
    

public struct FooUsersWatchUserOutput: ArriClientModel {
    public var id: String = ""
    public var role: FooUsersWatchUserOutputRole = FooUsersWatchUserOutputRole.standard
    /// A profile picture
    public var photo: FooUserPhoto?
    public var createdAt: Date = Date(timeIntervalSince1970: 0)
    public var numFollowers: Int32 = 0
    public var settings: FooUserSettings = FooUserSettings()
    public var recentNotifications: [FooUsersWatchUserOutputRecentNotificationsElement] = []
    public var bookmarks: Dictionary<String, FooUsersWatchUserOutputBookmarksValue> = Dictionary()
    public var metadata: Dictionary<String, JSON> = Dictionary()
    public var randomList: [JSON] = []
    public var bio: String?
    public init(
        id: String,
        role: FooUsersWatchUserOutputRole,
        photo: FooUserPhoto?,
        createdAt: Date,
        numFollowers: Int32,
        settings: FooUserSettings,
        recentNotifications: [FooUsersWatchUserOutputRecentNotificationsElement],
        bookmarks: Dictionary<String, FooUsersWatchUserOutputBookmarksValue>,
        metadata: Dictionary<String, JSON>,
        randomList: [JSON],
        bio: String?
    ) {
            self.id = id
            self.role = role
            self.photo = photo
            self.createdAt = createdAt
            self.numFollowers = numFollowers
            self.settings = settings
            self.recentNotifications = recentNotifications
            self.bookmarks = bookmarks
            self.metadata = metadata
            self.randomList = randomList
            self.bio = bio
    }
    public init() {}
    public init(json: JSON) {
        self.id = json["id"].string ?? ""
        self.role = FooUsersWatchUserOutputRole(serialValue: json["role"].string ?? "")
        if json["photo"].dictionary != nil {
                    self.photo = FooUserPhoto(json: json["photo"])
                }
        self.createdAt = parseDate(json["createdAt"].string ?? "") ?? Date(timeIntervalSince1970: 0)
        self.numFollowers = json["numFollowers"].int32 ?? 0
        self.settings = FooUserSettings(json: json["settings"])
        self.recentNotifications = []
            for __recentNotificationsJsonElement in json["recentNotifications"].array ?? [] {
                var __recentNotificationsJsonElementValue: FooUsersWatchUserOutputRecentNotificationsElement
                        __recentNotificationsJsonElementValue = FooUsersWatchUserOutputRecentNotificationsElement(json: __recentNotificationsJsonElement)
                self.recentNotifications.append(__recentNotificationsJsonElementValue)
            }
        self.bookmarks = Dictionary()
            for (__key, __value) in json["bookmarks"].dictionary ?? Dictionary() {
                var __parsedValue: FooUsersWatchUserOutputBookmarksValue
                        __parsedValue = FooUsersWatchUserOutputBookmarksValue(json: __value)
                self.bookmarks[__key] = __parsedValue            
            }
        self.metadata = Dictionary()
            for (__key, __value) in json["metadata"].dictionary ?? Dictionary() {
                var __parsedValue: JSON
                        __parsedValue = __value
                self.metadata[__key] = __parsedValue            
            }
        self.randomList = []
            for __randomListJsonElement in json["randomList"].array ?? [] {
                var __randomListJsonElementValue: JSON
                        __randomListJsonElementValue = __randomListJsonElement
                self.randomList.append(__randomListJsonElementValue)
            }
        if json["bio"].exists() {
            self.bio = json["bio"].string    
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"id\":"
        __json += serializeString(input: self.id)
        __json += ",\"role\":"
        __json += "\"\(self.role.serialValue())\""
        __json += ",\"photo\":"
        if self.photo != nil {
                    __json += self.photo!.toJSONString()
                } else {
                    __json += "null" 
                }
        __json += ",\"createdAt\":"
        __json += serializeDate(self.createdAt)
        __json += ",\"numFollowers\":"
        __json += "\(self.numFollowers)"
        __json += ",\"settings\":"
        __json += self.settings.toJSONString()
        __json += ",\"recentNotifications\":"
       __json += "["
            for (__index, __element) in self.recentNotifications.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += __element.toJSONString()
            }
            __json += "]"
        __json += ",\"bookmarks\":"
        __json += "{"
            for (__index, (__key, __value)) in self.bookmarks.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += __value.toJSONString()
            }
            __json += "}"
        __json += ",\"metadata\":"
        __json += "{"
            for (__index, (__key, __value)) in self.metadata.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                __json += "\(serializeString(input: __key)):"
                        __json += serializeAny(input: __value)
            }
            __json += "}"
        __json += ",\"randomList\":"
       __json += "["
            for (__index, __element) in self.randomList.enumerated() {
                if __index > 0 {
                    __json += ","
                }
                        __json += serializeAny(input: __element)
            }
            __json += "]"
        if self.bio != nil {
                    __json += ",\"bio\":"
        __json += serializeString(input: self.bio!)
        }
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "id", value: self.id))
        __queryParts.append(URLQueryItem(name: "role", value: self.role.serialValue()))
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /UsersWatchUserOutput/photo.")
        __queryParts.append(URLQueryItem(name: "createdAt", value: serializeDate(self.createdAt, withQuotes: false)))
        __queryParts.append(URLQueryItem(name: "numFollowers", value: "\(self.numFollowers)"))
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /UsersWatchUserOutput/settings.")
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /UsersWatchUserOutput/recentNotifications.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /UsersWatchUserOutput/bookmarks.")
        print("[WARNING] nested objects cannot be serialized to query params. Skipping field at /UsersWatchUserOutput/metadata.")
        print("[WARNING] arrays cannot be serialized to query params. Skipping field at /UsersWatchUserOutput/randomList.")
        if self.bio != nil {
                    __queryParts.append(URLQueryItem(name: "bio", value: self.bio!))
                }
        return __queryParts
    }
    public func clone() -> FooUsersWatchUserOutput {


var __recentNotificationsCloned: [FooUsersWatchUserOutputRecentNotificationsElement] = []
                for __recentNotificationsElement in self.recentNotifications {
                    
                    __recentNotificationsCloned.append(__recentNotificationsElement.clone())
                }
var __bookmarksCloned: Dictionary<String, FooUsersWatchUserOutputBookmarksValue> = Dictionary()
                    for (__bookmarksKey, __bookmarksValue) in self.bookmarks {
                        
                        __bookmarksCloned[__bookmarksKey] = __bookmarksValue.clone()
                    }
var __metadataCloned: Dictionary<String, JSON> = Dictionary()
                    for (__metadataKey, __metadataValue) in self.metadata {
                        
                        __metadataCloned[__metadataKey] = __metadataValue
                    }
var __randomListCloned: [JSON] = []
                for __randomListElement in self.randomList {
                    
                    __randomListCloned.append(__randomListElement)
                }
        return FooUsersWatchUserOutput(
            id: self.id,
            role: self.role,
            photo: self.photo?.clone(),
            createdAt: self.createdAt,
            numFollowers: self.numFollowers,
            settings: self.settings.clone(),
            recentNotifications: __recentNotificationsCloned,
            bookmarks: __bookmarksCloned,
            metadata: __metadataCloned,
            randomList: __randomListCloned,
            bio: self.bio
        )
    }
    
}
    
public enum FooUsersWatchUserOutputRole: ArriClientEnum {
    case standard
    case admin
    public init() {
        self = .standard
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "standard":
                self = .standard
                break;
            case "admin":
                self = .admin
                break;
            default:
                self = .standard
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .standard:
                return "standard"
            case .admin:
                return "admin"
        }
    }
}
/// A profile picture
public struct FooUserPhoto: ArriClientModel {
    public var url: String = ""
    public var width: Float64 = 0.0
    public var height: Float64 = 0.0
    public var bytes: Int64 = 0
    /// When the photo was last updated in nanoseconds
    public var nanoseconds: UInt64 = 0
    public init(
        url: String,
        width: Float64,
        height: Float64,
        bytes: Int64,
        nanoseconds: UInt64
    ) {
            self.url = url
            self.width = width
            self.height = height
            self.bytes = bytes
            self.nanoseconds = nanoseconds
    }
    public init() {}
    public init(json: JSON) {
        self.url = json["url"].string ?? ""
        self.width = json["width"].double ?? 0.0
        self.height = json["height"].double ?? 0.0
        self.bytes = Int64(json["bytes"].string ?? "0") ?? 0
        self.nanoseconds = UInt64(json["nanoseconds"].string ?? "0") ?? 0
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"url\":"
        __json += serializeString(input: self.url)
        __json += ",\"width\":"
        __json += "\(self.width)"
        __json += ",\"height\":"
        __json += "\(self.height)"
        __json += ",\"bytes\":"
        __json += "\"\(self.bytes)\""
        __json += ",\"nanoseconds\":"
        __json += "\"\(self.nanoseconds)\""
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "url", value: self.url))
        __queryParts.append(URLQueryItem(name: "width", value: "\(self.width)"))
        __queryParts.append(URLQueryItem(name: "height", value: "\(self.height)"))
        __queryParts.append(URLQueryItem(name: "bytes", value: "\(self.bytes)"))
        __queryParts.append(URLQueryItem(name: "nanoseconds", value: "\(self.nanoseconds)"))
        return __queryParts
    }
    public func clone() -> FooUserPhoto {

        return FooUserPhoto(
            url: self.url,
            width: self.width,
            height: self.height,
            bytes: self.bytes,
            nanoseconds: self.nanoseconds
        )
    }
    
}
    

public struct FooUserSettings: ArriClientModel {
    public var notificationsEnabled: Bool = false
    public var preferredTheme: FooUserSettingsPreferredTheme = FooUserSettingsPreferredTheme.darkMode
    public init(
        notificationsEnabled: Bool,
        preferredTheme: FooUserSettingsPreferredTheme
    ) {
            self.notificationsEnabled = notificationsEnabled
            self.preferredTheme = preferredTheme
    }
    public init() {}
    public init(json: JSON) {
        self.notificationsEnabled = json["notificationsEnabled"].bool ?? false
        self.preferredTheme = FooUserSettingsPreferredTheme(serialValue: json["preferredTheme"].string ?? "")
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"notificationsEnabled\":"
        __json += "\(self.notificationsEnabled)"
        __json += ",\"preferredTheme\":"
        __json += "\"\(self.preferredTheme.serialValue())\""
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "notificationsEnabled", value: "\(self.notificationsEnabled)"))
        __queryParts.append(URLQueryItem(name: "preferredTheme", value: self.preferredTheme.serialValue()))
        return __queryParts
    }
    public func clone() -> FooUserSettings {

        return FooUserSettings(
            notificationsEnabled: self.notificationsEnabled,
            preferredTheme: self.preferredTheme
        )
    }
    
}
    
public enum FooUserSettingsPreferredTheme: ArriClientEnum {
    case darkMode
    case lightMode
    case system
    public init() {
        self = .darkMode
    }
    public init(serialValue: String) {
        switch(serialValue) {
            case "dark-mode":
                self = .darkMode
                break;
            case "light-mode":
                self = .lightMode
                break;
            case "system":
                self = .system
                break;
            default:
                self = .darkMode
        }
    }
    public func serialValue() -> String {
        switch (self) {
            case .darkMode:
                return "dark-mode"
            case .lightMode:
                return "light-mode"
            case .system:
                return "system"
        }
    }
}
public enum FooUsersWatchUserOutputRecentNotificationsElement: ArriClientModel {
    case postLike(FooUsersWatchUserOutputRecentNotificationsElementPostLike)
    case postComment(FooUsersWatchUserOutputRecentNotificationsElementPostComment)
    public init() {
        self = .postLike(FooUsersWatchUserOutputRecentNotificationsElementPostLike())
    }
    public init(json: JSON) {
        let __tag = json["notificationType"].string ?? ""
        switch (__tag) {
            case "POST_LIKE":
                self = .postLike(FooUsersWatchUserOutputRecentNotificationsElementPostLike(json: json))
                break
            case "POST_COMMENT":
                self = .postComment(FooUsersWatchUserOutputRecentNotificationsElementPostComment(json: json))
                break
            default:
                self = .postLike(FooUsersWatchUserOutputRecentNotificationsElementPostLike())
                break
        }
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        switch(self) {
            case .postLike(let __innerVal):
                return __innerVal.toJSONString()
            case .postComment(let __innerVal):
                return __innerVal.toJSONString()
        }
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        switch(self) {
            case .postLike(let __innerVal):
                return __innerVal.toURLQueryParts()
            case .postComment(let __innerVal):
                return __innerVal.toURLQueryParts()
        }
    }
    public func clone() -> FooUsersWatchUserOutputRecentNotificationsElement {
        switch(self) {
            case .postLike(let __innerVal):
                return .postLike(__innerVal.clone())
            case .postComment(let __innerVal):
                return .postComment(__innerVal.clone())
        }
    }
}

public struct FooUsersWatchUserOutputRecentNotificationsElementPostLike: ArriClientModel {
    let notificationType: String = "POST_LIKE"
    public var postId: String = ""
    public var userId: String = ""
    public init(
        postId: String,
        userId: String
    ) {
            self.postId = postId
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.postId = json["postId"].string ?? ""
        self.userId = json["userId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"notificationType\":\"POST_LIKE\""
        __json += ",\"postId\":"
        __json += serializeString(input: self.postId)
        __json += ",\"userId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "notificationType", value: "POST_LIKE"))
        __queryParts.append(URLQueryItem(name: "postId", value: self.postId))
        __queryParts.append(URLQueryItem(name: "userId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooUsersWatchUserOutputRecentNotificationsElementPostLike {

        return FooUsersWatchUserOutputRecentNotificationsElementPostLike(
            postId: self.postId,
            userId: self.userId
        )
    }
    
}
    

public struct FooUsersWatchUserOutputRecentNotificationsElementPostComment: ArriClientModel {
    let notificationType: String = "POST_COMMENT"
    public var postId: String = ""
    public var userId: String = ""
    public var commentText: String = ""
    public init(
        postId: String,
        userId: String,
        commentText: String
    ) {
            self.postId = postId
            self.userId = userId
            self.commentText = commentText
    }
    public init() {}
    public init(json: JSON) {
        self.postId = json["postId"].string ?? ""
        self.userId = json["userId"].string ?? ""
        self.commentText = json["commentText"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"notificationType\":\"POST_COMMENT\""
        __json += ",\"postId\":"
        __json += serializeString(input: self.postId)
        __json += ",\"userId\":"
        __json += serializeString(input: self.userId)
        __json += ",\"commentText\":"
        __json += serializeString(input: self.commentText)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "notificationType", value: "POST_COMMENT"))
        __queryParts.append(URLQueryItem(name: "postId", value: self.postId))
        __queryParts.append(URLQueryItem(name: "userId", value: self.userId))
        __queryParts.append(URLQueryItem(name: "commentText", value: self.commentText))
        return __queryParts
    }
    public func clone() -> FooUsersWatchUserOutputRecentNotificationsElementPostComment {

        return FooUsersWatchUserOutputRecentNotificationsElementPostComment(
            postId: self.postId,
            userId: self.userId,
            commentText: self.commentText
        )
    }
    
}
    

public struct FooUsersWatchUserOutputBookmarksValue: ArriClientModel {
    public var postId: String = ""
    public var userId: String = ""
    public init(
        postId: String,
        userId: String
    ) {
            self.postId = postId
            self.userId = userId
    }
    public init() {}
    public init(json: JSON) {
        self.postId = json["postId"].string ?? ""
        self.userId = json["userId"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"postId\":"
        __json += serializeString(input: self.postId)
        __json += ",\"userId\":"
        __json += serializeString(input: self.userId)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "postId", value: self.postId))
        __queryParts.append(URLQueryItem(name: "userId", value: self.userId))
        return __queryParts
    }
    public func clone() -> FooUsersWatchUserOutputBookmarksValue {

        return FooUsersWatchUserOutputBookmarksValue(
            postId: self.postId,
            userId: self.userId
        )
    }
    
}
    

public struct FooManuallyAddedModel: ArriClientModel {
    public var hello: String = ""
    public init(
        hello: String
    ) {
            self.hello = hello
    }
    public init() {}
    public init(json: JSON) {
        self.hello = json["hello"].string ?? ""
    }
    public init(JSONData: Data) {
        do {
            let json = try JSON(data: JSONData)
            self.init(json: json)
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public init(JSONString: String) {
        do {
            let json = try JSON(data: JSONString.data(using: .utf8) ?? Data())
            self.init(json: json) 
        } catch {
            print("[WARNING] Error parsing JSON: \(error)")
            self.init()
        }
    }
    public func toJSONString() -> String {
        var __json = "{"

        __json += "\"hello\":"
        __json += serializeString(input: self.hello)
        __json += "}"
        return __json
    }
    public func toURLQueryParts() -> [URLQueryItem] {
        var __queryParts: [URLQueryItem] = []
        __queryParts.append(URLQueryItem(name: "hello", value: self.hello))
        return __queryParts
    }
    public func clone() -> FooManuallyAddedModel {

        return FooManuallyAddedModel(
            hello: self.hello
        )
    }
    
}
    
