# Arri Swift Codegen

_Please note: The generated code does not yet support `swift-tools-version 6` or greater. Please track the status of this issue [here](https://github.com/modiimedia/arri/issues/167). In the meantime please set your `swift-tools-version` to `5.10` or lower._

## Setup

### 1) Add the Swift client generator to your arri config

```ts
// arri.config.ts
import { defineConfig, generators } from 'arri';

export default defineConfig({
    generators: [
        generators.swiftClient({
            clientName: 'MyClient',
            outputFile: './client/Sources/MyClient.g.swift',
        }),
    ],
});
```

**Options:**

| Name                  | Description                                            |
| --------------------- | ------------------------------------------------------ |
| outputFile (required) | Path to the file that will be created by the generator |
| clientName            | The name of the generated client                       |
| typePrefix            | Add a prefix to all of the generated types             |
| rootService           | The root service of the generated client               |

### 2) Install the Swift client library

The generated code relies on the [Arri Swift Client](/languages/swift/swift-client) library, so be sure to add it to your swift project. The version number should match your Arri CLI version.

#### Swift Package Manager

Add the `arri-client-swift` git repo to your package dependencies

```swift
.package(
    url: "https://github.com/modiimedia/arri-client-swift.git",
    from: "<your-arri-cli-version>"
)
```

then add `ArriClient` as a dependency to your target

```swift
.target(
    name: "MyApp",
    dependencies: [
        .product(name: "ArriClient", package: "arri-client-swift")
    ]
)
```

## Using the Generated Code

The generated code needs macOS 10.15, iOS 13, tvOS 13, watchOS 6 or later.

### Initialize the client

```swift
let client = try MyClient(ArriClientConfig(
    baseURL: "https://example.com",
    // read before every call, and again before an output stream reconnects
    headers: { ["authorization": await getToken()] }
))

let user = try await client.users.getUser(GetUserParams(userId: "1"))

// cancels every call in progress and closes connections
await client.close()
```

`MyClient(_:)` throws if one of the `dispatchers` you pass can't be set up.

**Options** (all optional):

| Name          | Description                                                                                                                                                                                       |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| baseURL       | Where the server is. The built-in `http` and `ws` dispatchers need it                                                                                                                             |
| transport     | The transport every call uses unless it says otherwise. Calls fail with `UNIMPLEMENTED` rather than switch if it can't carry them. Defaults to the first transport in the app definition that can |
| headers       | An async closure returning headers for each call. If it throws, the call fails with `CONNECTION_ERROR` (or the `ArriClientError` it threw)                                                        |
| timeout       | How long unary calls and input streams may take. `.milliseconds(n)` or `.disabled`. No timeout by default                                                                                         |
| idleTimeout   | How long a connection with no calls stays open. Defaults to 60 seconds; `.disabled` keeps it open                                                                                                 |
| autoReconnect | Whether output streams reconnect after the connection drops. Defaults to `true`                                                                                                                   |
| onError       | Called with every error a call throws, except `CANCELLED` (which only comes from the client: a cancelled call or task, or `close()`)                                                              |
| dispatchers   | Dispatchers to use in place of the built-in ones, or for transports of your own. See [Transports](#transports)                                                                                    |

Each service can also be created on its own. Services created from the same `ArriClientContext` share its configuration and connections.

```swift
let context = try ArriClientContext(config: config, clientVersion: "1", transports: MyClient.transports)
let users = MyClientUsersService(context: context)
```

### Errors

Every call throws `ArriClientError`, which carries a string `code` (e.g. `.notFound`, `.unauthenticated`, or the raw value of a custom code), a `message`, optional `data`, the HTTP status for HTTP calls, and the original error as `cause` when there is one.

```swift
do {
    try await client.users.getUser(params)
} catch let error as ArriClientError where error.code == .notFound {
    // ...
}
```

Cancelling the task awaiting a call cancels the call, which then throws `CANCELLED`.

### Per-call options

```swift
try await client.users.getUser(params, options: ArriCallOptions(
    headers: ["x-request-source": "settings"], // merged over the client's headers
    transport: "ws",
    timeout: .milliseconds(5000)
))
```

### Using the Generated Types

All the generated structs and tagged unions implement the `ArriClientModel` protocol, which looks like this:

```swift
public protocol ArriClientModel: Equatable {
    init()
    init(json: JSON)
    init(JSONString: String)
    func toJSONString() -> String
    func toURLQueryParts() -> [URLQueryItem]
    func clone() -> Self
}
```

All generated standard enums implement the `ArriClientEnum` protocol, which looks like this:

```swift
public protocol ArriClientEnum: Equatable {
    init()
    init(serialValue: String)
    func serialValue() -> String
}
```

### `any` fields

Fields with an `any` schema are `JSON` values: an enum you can match on, with accessors that return `nil` when the value is something else. Looking up a key that isn't there returns `nil`, and a key set to `null` returns `.null`.

```swift
switch model.metadata {
case .object(let object):
    for (key, value) in object { print(key, value) } // keys stay in the order the server sent them
case .string(let text):
    print(text)
default:
    break
}

let count = model.metadata["count"]?.int32 // nil unless it's a number an Int32 can hold
let value: JSON = ["name": "arri", "tags": ["rpc"], "stars": 5]
let parsed = try JSON(parsing: #"{"ok":true}"#)
print(value.toJSONString())
```

Numbers keep the digits they were sent with, so large integers and long decimals survive a round trip.

### Output streams

Output streams are `AsyncSequence`s. Breaking out of the loop, cancelling the task, or calling `cancel()` ends the stream; the loop then ends without an error.

```swift
let stream = client.users.watchUser(params, options: ArriOutStreamOptions(
    onOpen: { print("connected") }
))
for try await user in stream {
    print(user)
}
```

If the connection drops or the server says it's unavailable, the stream reconnects with backoff and resumes after the last item it received (`stream.lastMsgId`). Other errors are thrown from the loop. Pass `autoReconnect: false` to throw those too. A stream can only be iterated once.

### Input streams

```swift
let call = client.chats.uploadMessages()
try await call.send(message)
try await call.send(contentsOf: someAsyncSequence)
let result = try await call.end() // or `try await call.result` if the server ends it
```

Input streams never reconnect. `call.cancel()` stops them.

### Bidirectional streams

```swift
let call = client.chats.chat()
Task {
    for try await message in call {
        print(message)
    }
}
try await call.send(message)
try await call.end()
```

Bidirectional streams never reconnect either.

### Transports

The client talks to the server over the transports listed in its app definition (`MyClient.transports`). It has built-in dispatchers for `http` (using [AsyncHTTPClient](https://github.com/swift-server/async-http-client)) and `ws` (using `URLSessionWebSocketTask`). Pass your own to change their settings, or to use a transport of your own by implementing `ArriDispatcher`:

```swift
let client = try MyClient(ArriClientConfig(
    baseURL: "https://example.com",
    dispatchers: [WsDispatcher(url: "wss://ws.example.com/rpcs/arri/ws")]
))
```
