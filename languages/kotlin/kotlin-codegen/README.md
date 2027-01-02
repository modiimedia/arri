# Arri Kotlin Codegen

## Setup

### 1) Add the generator to your arri config

```ts
// arri.config.ts
import { defineConfig, generators } from 'arri';

export default defineConfig({
    generators: [
        generators.kotlinClient({
            clientName: 'MyClient',
            outputFile: './client/src/MyClient.g.kt',
        }),
    ],
});
```

**Options:**

| Name                  | Description                                                   |
| --------------------- | ------------------------------------------------------------- |
| outputFile (required) | Path to the file that will be created by the generator        |
| clientName            | The name of the generated client class (Defaults to "Client") |
| typePrefix            | Add a prefix to the generated class names                     |
| rootService           | The root service of the generated client                      |

### 2) Install dependencies

The generated code depends on the Arri client runtime (`com.arrirpc:arri-client`, in [languages/kotlin/kotlin-client](../kotlin-client)), which brings in [ktor client](https://ktor.io/docs/client-dependencies.html) and [kotlinx.serialization](https://github.com/Kotlin/kotlinx.serialization). You also need a ktor engine, for example `io.ktor:ktor-client-cio`.

## Using the Generated Code

### Initialize the client

```kotlin
fun main() = runBlocking {
    // the client name will match whatever options you passed into your arri config
    val client = MyClient(
        ArriClientConfig(
            baseUrl = "https://example.com",
            // called before every call, and again before every reconnect
            headers = { mapOf("Authorization" to "Bearer ${getToken()}") },
        ),
    )
    val result = client.users.getUser(GetUserParams(userId = "1"))
    client.close()
}
```

#### Client options

| Name          | Type                                   | Description                                                                                                       |
| ------------- | -------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| baseUrl       | `String`                               | Where the server is. Used by the first-party transports the app definition lists                                  |
| transport     | `String?`                              | The transport calls use. Defaults to the first first-party transport in the app definition                        |
| headers       | `(suspend () -> Map<String, String>)?` | Headers sent with every call. If it throws, the call fails with `CONNECTION_ERROR` (or the `ArriClientError` it threw) |
| timeout       | `Duration?`                            | How long unary and input stream calls may take. Defaults to no timeout                                            |
| idleTimeout   | `Duration?`                            | How long an unused connection stays open. Defaults to 60 seconds. `null` keeps it open                            |
| autoReconnect | `Boolean`                              | Whether output streams reconnect when they drop. Defaults to `true`                                               |
| dispatchers   | `List<RpcDispatcher>`                  | Dispatchers to use instead of the default ones, e.g. an `HttpDispatcher(httpClient = ...)`, or a custom transport |
| onError       | `((ArriClientError) -> Unit)?`         | Called with every error a call fails with, except `CANCELLED` (which only comes from the client)                 |

### Calling procedures

Every procedure takes these named arguments after its input. Each defaults to the client's option of the same name:

- `headers: Map<String, String>`: merged over the client's headers
- `timeout: Duration?`: `null` turns the timeout off for this call (unary and input streams)
- `transport: String?`: the transport to use for this call

Failed calls throw an `ArriClientError`, with the error's `code`, `message` and `data`. Cancelling the calling coroutine cancels the call.

```kotlin
// unary
val user = client.users.getUser(GetUserParams(userId = "1"), timeout = 5.seconds)

// output stream: a cold Flow. Collecting it opens the stream, and stopping collection closes it
client.users.watchUser(WatchUserParams(userId = "1"), onOpen = { println("open") })
    .take(10)
    .collect { println(it) }

// input stream: sends every item of the Flow, then returns the result
val result = client.chat.uploadMessages(messages.asFlow())

// duplex stream: sends the input Flow while collecting the outputs
val input = Channel<ChatMessage>()
client.chat.chat(input.consumeAsFlow()).collect { println(it) }
```

Output streams reconnect with backoff when the connection drops, resuming after the last item they received (`lastMsgId`). Pass `autoReconnect = false` to surface the error instead, or `lastMsgId` to resume from a known item. Input and duplex streams never reconnect.

### Using Arri Models

All generated models will be data classes. They will have access to the following features:

**Methods**:

- `toJson(): String`
- `toUrlQueryParams(): String`

**Factory Methods**:

- `new()`
- `fromJson(input: String)`
- `fromJsonElement(input: JsonElement, instancePath: String)`

**Other Notes**

- All Enums will have a `serialValue` property.
- Union and discriminator schemas are converted to sealed interfaces

## Development

```bash
# build the library
pnpm nx build codegen-kotlin

# test
pnpm nx test codegen-kotlin

# lint
pnpm nx lint codegen-lint
```
