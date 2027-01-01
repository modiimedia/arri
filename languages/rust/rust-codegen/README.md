# Arri Rust Codegen

## Setup

### 1) Add the generator to your arri config

```ts
// arri.config.ts
import { defineConfig, generators } from 'arri';

export default defineConfig({
    generators: [
        generators.rustClient({
            clientName: 'MyClient',
            outputFile: './some-project/my_client.g.rs',
        }),
    ],
});
```

**Options**

| Name                  | Descriptions                                                               |
| --------------------- | -------------------------------------------------------------------------- |
| outputFile (required) | Path to the file that will be created by the generator                     |
| clientName            | The named of the generated client struct (Defaults to "Client")            |
| typePrefix            | Add a prefix to the generated struct names                                 |
| format                | Whether to run `rustfmt` on the generated file or not (Defaults to "true") |
| rootService           | The root service of the generated client                                   |

### 2) Install the Rust client library

The generated code relies on the [arri_client](/languages/rust/rust-client/README.md) library. So make sure it's installed wherever the generated code is being used. The version number should match your arri cli version. (Run `arri version` to check)

```bash
cargo add arri_client
```

## Using the generated code

Procedures are async, so you need an async runtime. The built-in transports run on [tokio](https://tokio.rs/).

### Initializing the client

```rust
use arri_client::{ArriClientConfig, CallOptions, Headers};

let client = MyClient::new(
    ArriClientConfig::new()
        .base_url("https://example.com")
        .headers(Headers::from_pairs([("authorization", "Bearer abc123")])?),
);

// start calling procedures
let user = client.users.get_user(GetUserParams { id: "1".to_string() }, CallOptions::new()).await?;
```

The root client is a struct containing all of the services and procedures. If you only need one service you can create just that service. Clients and services made from the same `ArriClientContext` share their connections:

```rust
let users_service = MyClientUsersService::new(config);
// or
let users_service = MyClientUsersService::from_context(context.clone());
```

`MyClient::new()` panics if a dispatcher in the config can't be set up (for example one without a url). Use `ArriClientContext::new()` and `MyClient::from_context()` to handle that error instead.

**Config options**

| Method                 | Description                                                                                                                                                                              |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `base_url(url)`        | The server's origin. Paths from the app definition are relative to it                                                                                                                    |
| `transport(name)`      | The transport every call uses unless it says otherwise (`http`, `ws`, or a custom one). By default each call uses the first of the server's transports that this client can use and that carries the call |
| `headers(headers)`     | Headers sent with every call                                                                                                                                                             |
| `headers_fn(f)`        | An async function that computes the headers for every call (e.g. to read a fresh token). Output streams call it again when they reconnect                                               |
| `timeout(duration)`    | Fail unary calls and input streams that take longer with `TIMEOUT`. `None` (the default) turns it off                                                                                    |
| `auto_reconnect(bool)` | Reconnect output streams after `CONNECTION_ERROR` and `UNAVAILABLE`, resuming after the last item received. Defaults to `true`                                                           |
| `idle_timeout(d)`      | How long connections stay open with no calls in progress. Defaults to 60 seconds. `None` keeps them open until `close()`                                                                 |
| `on_error(f)`          | Called with every error a call fails with (not for `CANCELLED`)                                                                                                                          |
| `dispatcher(d)`        | A dispatcher for a custom transport, or a built-in one configured your way (e.g. `HttpDispatcher::new().http_client(my_reqwest_client)`)                                                |

Every procedure takes an options argument last (`CallOptions`, `OutStreamOptions` or `DuplexStreamOptions`) for per-call headers, transport, and timeout. Pass `::new()` for the defaults.

### Errors

Procedures return `Result<T, ArriClientError>`. `ArriClientError` has the error `code` (an `ErrorCode`), `message`, and optionally `data`, `error_type`, `http_status`, and the `cause` (reachable with `std::error::Error::source()`).

### Cancelling calls

Dropping a call cancels it, and the server stops working on it. Input and bidirectional streams also have `cancel()`.

### Output streams

Output streams return an `OutputStream`, a `futures::Stream` of `Result<T, ArriClientError>`. It ends when the server ends the stream, or after one error.

```rust
use arri_client::StreamExt;

let mut stream = client.users.watch_user(params, OutStreamOptions::new().on_open(|| println!("open")));
while let Some(user) = stream.next().await {
    println!("{:?}", user?);
}
// stream.last_msg_id() is the id of the last item, for resuming later with
// OutStreamOptions::new().last_msg_id(..)
```

### Input streams

```rust
let call = client.books.upload_books(CallOptions::new());
call.send(book_1).await?;
call.send(book_2).await?;
let result = call.end().await?;
```

### Bidirectional streams

`DuplexStreamCall` is a `Stream` of outputs, with `send()` and `end()` for inputs. `sender()` gives a cloneable handle for sending from another task.

```rust
let mut call = client.chat.connect(DuplexStreamOptions::new());
let sender = call.sender();
tokio::spawn(async move {
    sender.send(message).await.unwrap();
    sender.end().await.unwrap();
});
while let Some(reply) = call.next().await {
    println!("{:?}", reply?);
}
```

### Using the generated types

All the generated types will have the following methods implemented

- `from_json_string(String input) -> Self`
- `from_json(serde_json::Value input) -> Self`
- `to_json(&Self) -> serde_json::Value`
- `to_json_string(&Self) -> String`
- `to_query_params_string(&Self) -> String`

`serde_json` is used for parsing JSON. However we do not rely on `serde` itself for serializing and deserializing.

The generated types also derive the following traits

- Clone
- Debug
- PartialEq

# Development

```bash
# run unit tests
nx test rust-codegen
```
