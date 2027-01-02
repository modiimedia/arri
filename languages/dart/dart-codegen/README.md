# Arri Dart Codegen

## Setup

### 1) Add the generator to your arri config

```ts
// arri.config.ts
import { defineConfig, generators } from 'arri';

export default defineConfig({
    generators: [
        generators.dartClient({
            clientName: 'MyClient',
            outputFile: './client/src/my_client.g.dart',
        }),
    ],
});
```

**Options:**

| Name                  | Description                                                                                                   |
| --------------------- | ------------------------------------------------------------------------------------------------------------- |
| outputFile (required) | Path to the file that will be created by the generator                                                        |
| clientName            | The name of the generated client class (Defaults to "Client")                                                 |
| format                | Run `dart format` on the generated file (Defaults to `true`)                                                  |
| formatLanguageVersion | Language version passed to `dart format`. When unset, `dart format` infers it from the nearest package config |
| typePrefix            | Add a prefix to the generated class names                                                                     |
| rootService           | The root service of the generated client                                                                      |

### 2) Install the Dart client library

The generated code relies on the Dart [arri_client](/languages/dart/dart-client/README.md) library. So be sure to install it wherever the generated code is being used. The version number should match your Arri CLI version. (run `arri version` to check).

```bash
dart pub add arri_client
```

## Using the Generated Code

### Initialize the client

```dart
// this will match whatever you put in the arri config
import "./my_client.g.dart";

main() async {
    final client = MyClient(
        baseUrl: "https://example.com",
        headers: () async {
            return {
                "authorization": "<some-token>",
            };
        },
    );
    await client.myProcedure();
    // cancels every call in progress and closes open connections
    await client.close();
}
```

The root client holds every service and procedure. Services share the root client's connections, so reach them through it (`client.users.getUser(...)`). To share connections between clients, create an `ArriClientContext` and pass it to `MyClient.fromContext(context)`.

#### Client Options

| name          | Type                                        | description                                                                                                                            |
| ------------- | ------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| baseUrl       | `String?`                                   | The server's address. The built-in dispatchers work out their own urls from it and the app definition                                  |
| transport     | `String?`                                   | The transport every call uses, such as `"http"` or `"ws"`. Defaults to the first transport in the app definition that carries the call |
| headers       | `FutureOr<Map<String, String>> Function()?` | Headers sent with every call. It runs again before each call and each reconnect. If it throws, the call fails with `CONNECTION_ERROR` (or the `ArriError` it threw) |
| dispatchers   | `List<RpcDispatcher>`                       | Dispatchers to use instead of the built-in ones, such as `HttpDispatcher(httpClient: myClient)` or a custom transport                  |
| onError       | `void Function(ArriError)?`                 | Called with every error a call fails with, except `CANCELLED` (which only comes from the client: a cancelled call, or `close()`)       |
| autoReconnect | `bool`                                      | Whether output streams reconnect after the connection is lost. Defaults to `true`                                                      |
| timeout       | `Duration?`                                 | How long unary calls and input streams wait for their result. Defaults to none                                                         |

Every procedure also takes `headers`, `abortTrigger` (a `Future` that cancels the call when it completes) and `transport`. Unary calls and input streams take a `timeout`, which overrides the client's. Leave it out to use the client's; `null` turns it off for that call.

### Calling procedures

```dart
// unary
final user = await client.users.getUser(GetUserParams(id: "1"));

// output stream: a Dart Stream. Breaking out of the loop cancels the call
await for (final message in client.chat.watchMessages(WatchParams(channelId: "1"))) {
    print(message);
}

// input stream
final upload = client.chat.uploadMessages();
await upload.send(message1);
await upload.send(message2);
final result = await upload.end();

// duplex stream: a Dart Stream you can also send to
final chat = client.chat.connect();
chat.listen(print);
await chat.send(message1);
await chat.end();
```

Errors are thrown (or emitted by the stream) as `ArriError`, which has a string `code` (see `ArriErrorCode`), a `message`, and optional `data`. Output streams reconnect on `CONNECTION_ERROR` and `UNAVAILABLE`, resuming after the last message they received. Nothing else is retried.

### Using Arri Models

All generated models will be immutable. They will have access to the following features:

**Methods**:

- `Map<String, dynamic> toJson()`
- `String toJsonString()`
- `String toUrlQueryParams()`
- `copyWith()`

**Factory Methods**:

- `empty()`
- `fromJson(Map<String, dynamic> input)`
- `fromJsonString(String input)`

**Overrides**:

- `==` operator (allows for deep equality checking)
- `hashMap` (allows for deep equality checking)
- `toString` (will print out all properties and values instead of `Instance of X`)

This library was generated with [Nx](https://nx.dev).

## Development

```bash
# build the library
pnpm nx build codegen-dart

# test
pnpm nx test codegen-dart

# lint
pnpm nx lint codegen-dart
```
