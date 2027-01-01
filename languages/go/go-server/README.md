# Arri RPC - Go Server

Go implementation of [Arri RPC](/README.md). The app itself doesn't depend on a transport. Transports are adapters that you register with it:

- `arriserver.HttpAdapter` serves every procedure kind over HTTP. It's a plain `http.Handler`, so it works with `net/http` and anything built on it.
- `arriserver.WebSocketAdapter` serves every procedure kind over WebSockets. It runs on top of a WebSocket library through a small shim. The first shim is for [coder/websocket](https://github.com/coder/websocket): `github.com/modiimedia/arri/languages/go/adapters/coderws`.

Requires Go 1.24 or later.

## Table of Contents

- [Quickstart](#quickstart)
- [Basic Example](#basic-example)
- [Procedures](#procedures)
    - [Rpc Options](#rpc-options)
    - [Output Streams](#output-streams)
    - [Input Streams](#input-streams)
    - [Duplex Streams](#duplex-streams)
    - [Cancellation](#cancellation)
- [Errors](#errors)
- [Middleware](#middleware)
- [Transports](#transports)
    - [HTTP](#http)
    - [WebSockets](#websockets)
    - [Attaching and Mounting](#attaching-and-mounting)
    - [Authentication](#authentication)
- [The App Definition](#the-app-definition)
- [Shutting Down](#shutting-down)
- [Defining Messages](#defining-messages)
    - [Primitive Types](#primitive-types)
    - [Enums](#enums)
    - [Arrays and Slices](#arrays-and-slices)
    - [Objects](#objects)
        - [Struct Field Tags](#struct-field-tags)
    - [Maps](#maps)
    - [Tagged Unions](#tagged-unions)
    - [Recursive Types](#recursive-types)
    - [Optional Fields](#optional-fields)
    - [Nullable Types](#nullable-types)
- [Helper Types](#helper-types)
    - [Pair](#pair)
    - [OrderedMap](#ordered-map)
- [Custom Call Types](#custom-call-types)

## Quickstart

The Arri CLI comes with an initialization script that will scaffold a basic go server for Arri RPC.

```bash
# npm
npx arri init [project-name]
cd [project-name]
npm install
npm run dev

# pnpm
pnpm dlx arri init [project-name]
cd [project-name]
pnpm install
pnpm run dev
```

Follow the prompts and be sure to select go as your language of choice:

```terminal
What kind of project do you want to initialize?
-> application
   generator plugin

What language do you want to use?
   typescript
-> go
```

## Basic Example

```go
package main

import (
	"log"
	"net/http"
	"os"

	arri "github.com/modiimedia/arri/languages/go/go-core"
	"github.com/modiimedia/arri/languages/go/adapters/coderws"
	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

// Every handler and middleware receives a *Call. See "Custom Call Types"
type Call struct {
	*arriserver.RpcCall
}

func main() {
	app := arriserver.NewApp(arriserver.AppOptions[Call]{
		// creates the call type from what the server knows about the call
		NewCall: func(call *arriserver.RpcCall) *Call { return &Call{RpcCall: call} },
		Info:    arriserver.AppInfo{Version: "1"},
	})

	httpAdapter := arriserver.NewHttpAdapter(arriserver.HttpAdapterOptions{})
	app.Transport(httpAdapter)
	wsAdapter := arriserver.NewWebSocketAdapter(arriserver.WebSocketAdapterOptions{})
	app.Transport(wsAdapter)

	// procedures are registered with their full name. Dots group them into services in the generated clients
	arriserver.Rpc(app, "greeter.sayHello", SayHello)
	arriserver.Rpc(app, "greeter.sayGoodbye", SayGoodbye)

	// lets the arri CLI read the app definition: `server def --output __definition.json`
	if handled, err := arriserver.HandleCli(app, os.Args[1:]); handled || err != nil {
		if err != nil {
			log.Fatal(err)
		}
		return
	}

	mux := http.NewServeMux()
	mux.Handle(wsAdapter.Path(), coderws.Handler(wsAdapter))
	mux.Handle("/", httpAdapter)
	log.Fatal(http.ListenAndServe(":3000", mux))
}

// Procedure inputs and outputs are structs
type GreetingParams struct {
	Name string
}

type GreetingResponse struct {
	Message string
}

func SayHello(params GreetingParams, call *Call) (GreetingResponse, error) {
	return GreetingResponse{Message: "Hello " + params.Name}, nil
}

func SayGoodbye(params GreetingParams, call *Call) (GreetingResponse, error) {
	return GreetingResponse{Message: "Goodbye " + params.Name}, nil
}
```

## Procedures

Arri has four kinds of procedures. Each has its own registration function:

| Function                        | Kind            | Handler                                                           |
| ------------------------------- | --------------- | ----------------------------------------------------------------- |
| `arriserver.Rpc`                | `unary`         | `func(input In, call *T) (Out, error)`                            |
| `arriserver.OutStreamRpc`       | `out_stream`    | `func(input In, stream *arriserver.OutStream[Out], call *T) error` |
| `arriserver.InStreamRpc`        | `in_stream`     | `func(input iter.Seq2[In, error], call *T) (Out, error)`          |
| `arriserver.DuplexStreamRpc`    | `duplex_stream` | `func(input iter.Seq2[In, error], stream *arriserver.OutStream[Out], call *T) error` |

Use `arri.EmptyMessage` for a procedure with no input or no output.

```go
func Ping(_ arri.EmptyMessage, _ *Call) (arri.EmptyMessage, error) {
	return arri.EmptyMessage{}, nil
}
```

Names are made of letters, digits, `_` and `.`. Names that start with `arri.` are reserved. Registering an invalid or duplicate name panics.

### Rpc Options

```go
arriserver.Rpc(app, "users.getUser", GetUser, arriserver.RpcOptions{
	Description:     "Gets a user by id",
	IsDeprecated:    true,
	DeprecatedNote:  "use users.getUserV2",
	DeprecatedSince: "2",
})
```

The description and deprecation show up in the generated clients. The options are optional: leave them out for a procedure that needs none. Passing more than one panics.

### Output Streams

Output stream handlers send items with `stream.Send`. The stream ends when the handler returns `nil`, and fails with the handler's error otherwise, even after items were sent.

```go
func WatchPrices(params WatchPricesParams, stream *arriserver.OutStream[Price], call *Call) error {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			if err := stream.Send(Price{Value: latestPrice(params.Symbol)}); err != nil {
				return err
			}
		case <-call.Context().Done():
			return nil
		}
	}
}

arriserver.OutStreamRpc(app, "prices.watch", WatchPrices)
```

`Send` blocks while the transport is backed up, and fails once the call is over, so a handler that returns `Send`'s error stops when it should.

#### Resuming streams

Send items with `stream.SendWithMsgId(item, msgId)` to let clients resume the stream. A client that reconnects sends the id of the last item it received, which the handler reads from `call.LastMsgId` (empty on a fresh call).

```go
func StreamEvents(params EventParams, stream *arriserver.OutStream[Event], call *Call) error {
	for _, event := range eventsAfter(call.LastMsgId) {
		if err := stream.SendWithMsgId(event, event.Id); err != nil {
			return err
		}
	}
	return nil
}
```

### Input Streams

Input stream handlers read their input as an `iter.Seq2[In, error]` and respond once.

```go
func UploadMessages(input iter.Seq2[Message, error], call *Call) (UploadResult, error) {
	count := 0
	for message, err := range input {
		if err != nil {
			return UploadResult{}, err
		}
		save(message)
		count++
	}
	return UploadResult{Count: count}, nil
}

arriserver.InStreamRpc(app, "messages.upload", UploadMessages)
```

The loop ends when the client ends its input. An item that doesn't match the input type comes out as an `INVALID_INPUT` error. Returning it fails the call with it. A handler can also stop reading early and respond.

### Duplex Streams

Duplex stream handlers combine the two:

```go
func Echo(input iter.Seq2[Message, error], stream *arriserver.OutStream[Message], call *Call) error {
	for message, err := range input {
		if err != nil {
			return err
		}
		if err := stream.Send(message); err != nil {
			return err
		}
	}
	return nil
}

arriserver.DuplexStreamRpc(app, "chat.echo", Echo)
```

### Cancellation

`call.Context()` is cancelled when a call ends before its handler does: the client cancelled it, the connection closed, or the app is shutting down. `context.Cause(call.Context())` is the `*arri.Error` it ended with. Pass the context to anything that should stop with the call.

## Errors

Return an `*arri.Error` to send an error to the client:

```go
return GreetingResponse{}, arri.NewError(arri.CodeNotFound, "no user with that id")
return GreetingResponse{}, arri.Errorf(arri.CodeInvalidInput, "%s is not a valid email", params.Email)
return GreetingResponse{}, &arri.Error{
	Code:    arri.CodeFailedPrecondition,
	Message: "the account is locked",
	Data:    map[string]string{"reason": "too many attempts"},
}
```

Error codes are strings. See [the error codes](/specifications/arri_rpc.md) for the full list and their HTTP statuses.

Any other error, and any panic, is unexpected: the client gets `INTERNAL` with the message `internal server error`, and the original error goes to `AppOptions.OnError` (logged by default). Set `ExposeUnexpectedErrors: true` while developing to send the original message (and the stack, for panics) to clients instead.

```go
app := arriserver.NewApp(arriserver.AppOptions[Call]{
	NewCall: newCall,
	OnError: func(err error, context arriserver.ErrorContext) {
		log.Printf("[%s] %v", context.Source, err)
	},
})
```

## Middleware

Middleware runs before every call's handler. It receives the call and a `next` function, which runs the rest of the chain and the handler and returns the call's error, or `nil` if it succeeded.

- Return an error to fail the call with it. If `next` hasn't been called, the handler never runs.
- Return `nil` to keep the result of `next`.
- A middleware has to call `next` or return an error.

```go
arriserver.Use(app, func(call *Call, next func() *arri.Error) error {
	token, _ := call.Headers.Get("authorization")
	user, err := getUser(call.Context(), token)
	if err != nil {
		return arri.NewError(arri.CodeUnauthenticated, "invalid token")
	}
	call.User = user
	started := time.Now()
	callErr := next()
	log.Printf("%s took %s (error: %v)", call.RpcName, time.Since(started), callErr)
	return nil
})
```

Middleware runs in the order it was registered. For streams it runs once, around the whole call.

## Transports

### HTTP

```go
httpAdapter := arriserver.NewHttpAdapter(arriserver.HttpAdapterOptions{
	// prepended to every procedure's path
	Prefix: "/rpcs",
	// origins allowed to call the server from a browser
	AllowedOrigins: []string{"https://example.com"},
})
app.Transport(httpAdapter)
http.Handle("/rpcs/", httpAdapter)
```

Every call is a `POST` to the procedure's path, e.g. `users.getUser` is served at `/rpcs/users/get-user`. Output streams respond with server sent events. Input and duplex streams are sent over several requests that share a logical connection.

Options that can be turned off, such as limits and intervals, are `arri.Option[arri.Nullable[T]]`. Leave them out to keep the default, set them with `arri.Enabled`, or turn them off with `arri.Disabled`:

```go
arriserver.HttpAdapterOptions{
	HeartbeatInterval: arri.Enabled(10 * time.Second),
}
arriserver.HttpAdapterOptions{
	HeartbeatInterval: arri.Disabled[time.Duration](), // no heartbeats
}
```

The same goes for `AppOptions.MaxConcurrentCalls` and `MaxQueuedInputItems`, and the WebSocket adapter's `HeartbeatInterval` and `MaxBufferedOutputBytes`.

### WebSockets

The WebSocket adapter has the protocol logic. A shim connects it to a WebSocket library. With coder/websocket:

```go
wsAdapter := arriserver.NewWebSocketAdapter(arriserver.WebSocketAdapterOptions{
	Path:           "/rpcs/arri/ws",
	AllowedOrigins: []string{"https://example.com"},
	OnConnectionOpen: func(event arriserver.WebSocketConnectionOpenEvent) error {
		// reject a connection by returning an *arri.Error
		return nil
	},
})
app.Transport(wsAdapter)
http.Handle(wsAdapter.Path(), coderws.Handler(wsAdapter))
```

The HTTP adapter's `Prefix` doesn't apply here: the WebSocket path is set on its own, so include the prefix in it if you want one (`/rpcs/arri/ws` above). The app definition lists it, so clients find it either way.

A shim for another library calls `wsAdapter.CheckUpgrade(w, r)` before it accepts the upgrade, then `wsAdapter.ServeSocket(socket, r)` with a value that implements `arriserver.WebSocket`:

```go
type WebSocket interface {
	Read(ctx context.Context) ([]byte, error)
	Write(ctx context.Context, data []byte) error
	Close(code int, reason string) error
}
```

Custom transports implement `arriserver.TransportAdapter`. See `transport.go` for what the engine expects of them.

### Attaching and Mounting

An adapter is an `http.Handler` and never listens on its own. Each one takes two steps, and both are needed:

- `app.Transport(adapter)` attaches it to the app, so it knows the procedures and the app definition lists it.
- `mux.Handle(path, adapter)` mounts it on your server, so requests reach it.

An adapter that's mounted but not attached answers every call with UNAVAILABLE ("not attached to an app"). One that's attached but not mounted never sees a request, so your mux answers with its own 404.

### Authentication

Check credentials in middleware, so every transport shares one check. Middleware sees `call.Headers` and `call.Connection.Data`:

```go
arriserver.Use(app, func(call *Call, next func() *arri.Error) error {
	token, _ := call.Headers.Get("authorization")
	if token == "" {
		// browsers send credentials for a WebSocket only with its upgrade request
		token, _ = call.Connection.Data["token"].(string)
	}
	user, ok := getUserFromToken(token)
	if !ok {
		return arri.NewError(arri.CodeUnauthenticated, "sign in first")
	}
	call.User = arri.Some(user)
	next()
	return nil
})
```

The transport hooks are for what middleware can't see:

- **WebSocket `OnConnectionOpen`:** browsers can't set headers on a WebSocket, and only send cookies with the upgrade request. Copy what middleware needs into `event.Connection.Data()` here. Returning an `*arri.Error` rejects the whole socket, and the client can report why.
- **WebSocket `OnUpgradeRequest`:** rejects the upgrade before the socket opens. Browsers don't let a page see why an upgrade failed, so clients there only get a CONNECTION_ERROR. Prefer `OnConnectionOpen` for anything a user should be told.
- **HTTP `OnConnectionOpen`:** the same as on WebSockets, for the request that opens a connection.
- **HTTP `GetConnectionIdentity`:** binds an input or duplex stream's logical connection to whoever opened it, so a leaked connection id can't be used by someone else. Return the user or session id.

```go
wsAdapter := arriserver.NewWebSocketAdapter(arriserver.WebSocketAdapterOptions{
	OnConnectionOpen: func(event arriserver.WebSocketConnectionOpenEvent) error {
		if cookie, err := event.Request.Cookie("session"); err == nil {
			event.Connection.Data()["token"] = cookie.Value
		}
		return nil
	},
})
```

## The App Definition

Clients are generated from the app definition, which lists the app's procedures, types and transports. `arriserver.HandleCli` lets the arri CLI read it:

- `./server def --output __definition.json` writes it and exits.
- `./server --def-out=__definition.json` writes it and keeps running (used by `arri dev`).

You can also get it with `app.AppDefinition()`. Clients can fetch it from the built-in `arri.describe` procedure unless `DisableDiscovery` is set.

Types that no procedure uses can be added with `app.RegisterDefinition(MyType{}, arriserver.DefinitionOptions{})`. Registering a procedure's input or output type replaces the definition the procedure produced, which is how to give the type itself a description or mark it deprecated:

```go
app.RegisterDefinition(GetUserParams{}, arriserver.DefinitionOptions{IsDeprecated: true})
```

## Shutting Down

`app.Shutdown(ctx)` sends `GOAWAY` to every connection, so clients stop starting calls on them and reconnect, waits for in-flight calls to finish, then closes every connection. If `ctx` ends first, the remaining calls are cancelled. `app.Close()` closes everything right away.

```go
ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
defer cancel()
app.Shutdown(ctx)
server.Shutdown(ctx)
```

## Defining Messages

All parameters and responses are structs. Arri uses the Go reflect library to validate incoming requests based on these structs. It also automatically convert these structs into [Arri Type Definitions (ATD)](/specifications/arri_type_definition.md) which the client generators can use during client generation. This means you don't need to do any additional work to get type-safe clients.

For example this struct:

```go
type User struct {
	Id string
	Name string
	IsAdmin bool
}
```

will be converted to this

```json
{
    "properties": {
        "id": {
            "type": "string"
        },
        "name": {
            "type": "string"
        },
        "isAdmin": {
            "type": "boolean"
        }
    },
    "metadata": {
        "id": "User"
    }
}
```

which the TS client generator will use to create this: (See [here](/README.md#client-generators) for a complete list of generators)

```ts
export interface User {
    id: string;
    name: string;
    isAdmin: boolean;
}
```

### Primitive Types

The following primitive types are supported:

| Go        | Arri Type Definition (ATD) |
| --------- | -------------------------- |
| string    | {"type": "string"}         |
| bool      | {"type": "boolean"}        |
| time.Time | {"type": "timestamp"}      |
| float32   | {"type": "float32"}        |
| float64   | {"type": "float64"}        |
| int8      | {"type": "int8"}           |
| int16     | {"type": "int16"}          |
| int32     | {"type": "int32"}          |
| int64     | {"type": "int64"}          |
| int       | {"type": "int64"}          |
| uint8     | {"type": "uint8"}          |
| uint16    | {"type": "uint16"}         |
| uint32    | {"type": "uint32"}         |
| uint64    | {"type": "uint64"}         |
| uint      | {"type": "uint64"}         |

### Enums

Use the `enum` tag on `string` fields to define enums for the generated clients. Enums must be a `string`.

Also note that the first defined value will be treated as the default value by generated clients.

```go
type User struct {
	Id string
	Name string
	Role string `enum:"STANDARD,ADMIN"`
}
```

Outputted ATD:

```json
{
    "enum": ["STANDARD", "ADMIN"],
    "metadata": {
        "id": "UserRole"
    }
}
```

You can also manually defined the name of the enum in generated clients using the `enumName` tag

```go
type User struct {
	Id string
	Name string
	Role string `enum:"STANDARD,ADMIN" enumName:"Role"`
}
```

Outputted JTD:

```json
{
    "enum": ["STANDARD", "ADMIN"],
    "metadata": {
        "id": "Role"
    }
}
```

### Arrays and Slices

Both arrays and slices are supported

```go
[]string
```

Outputted ATD:

```json
{
    "elements": {
        "type": "string"
    }
}
```

### Objects

Arri supports structs so long as all the fields are one of arri's supported types

```go
type User struct {
    Id string
    Name string
}

type Post struct {
    Id string
    Author User     // nested structs are okay too
    Content string
}
```

#### Inlined Structs

Inlined (anonymous) structs are supported anywhere. An anonymous struct that is a procedure's input or output is named after the procedure, e.g. the input of `posts.getPost` becomes `PostsGetPostInput` and its output `PostsGetPostOutput`. Nested anonymous structs are inlined into their parent's definition.

```go
type Post struct {
    Id string
    // nested inlined struct
    Author struct {
        Id string
        Name string
    }
}

// the input is named "PostsGetPostInput" in the app definition
func GetPost(params struct{ PostId string }, call *arriserver.RpcCall) (Post, error) {
    // rpc content
}
```

#### Struct Field Tags

Arri comes with a number of struct field tags which provide additional metadata to Arri.

```go
type Foo struct {
    // manually specify the serialized key name
    Foo string `key:"foo_foo"`

    // add a description which will become doc comments in the target client(s)
    Bar string `description:"this is a description"`

    // set this field as deprecated
    Baz bool `arri:"deprecated"`
}
```

### Maps

Arri supports maps with string keys. Attempting to use non-string keys for RPC inputs/outputs will cause a panic when the server starts.

Map values can be any of the supported go types.

```go
map[string]bool
```

outputted ATD:

```json
{
    "values": {
        "type": "boolean"
    }
}
```

### Tagged Unions

Go doesn't have tagged unions so Arri uses the following convention for defining them:

- Embed `arri.Union` in a struct to mark it as a union
- Every other field is a variant. Variants must be pointers. They can point to any supported type.
- The non-nil field is the active variant. Only one variant may be set at a time.

```go
type Shape struct {
	arri.Union
	Rectangle *Rectangle
	Circle    *Circle
}
type Rectangle struct {
	Width  float64
	Height float64
}
type Circle struct {
	Radius float64
}

// initialize a circle
shape := Shape{Circle: &Circle{Radius: 2.5}}

// check which variant is active
switch {
case shape.Rectangle != nil:
	fmt.Println(shape.Rectangle.Width * shape.Rectangle.Height)
case shape.Circle != nil:
	fmt.Println(math.Pi * shape.Circle.Radius * shape.Circle.Radius)
}
```

Variants aren't limited to structs:

```go
type CategoryFilter struct {
	arri.Union
	One  *string
	Many *[]string
	// use arri.Nullable for variants that can be null
	None *arri.Nullable[bool]
}
```

#### Variant Names

By default the variant name is the field name with the key casing applied (`Rectangle` becomes `"rectangle"` when using camelCase). You can override it with the `tag` field tag. The `description`, `arri:"deprecated"`, and `enum` field tags are also supported on variants.

```go
type Shape struct {
	arri.Union
	Rectangle *Rectangle `tag:"RECTANGLE"`
	Circle    *Circle    `tag:"CIRCLE" description:"A perfectly round shape"`
}
```

#### Serialization Options

How a union is represented in JSON is configured with tags on the embedded `arri.Union` field.

**Externally Tagged (default)**

The variant name is the only key of a wrapping object.

```go
type Shape struct {
	arri.Union
	Rectangle *Rectangle
	Circle    *Circle
}
```

```json
{ "rectangle": { "width": 10, "height": 20 } }
```

**Internally Tagged**

Use `tagKey` to put the variant name alongside the variant's own fields. All variants must be pointers to structs and they cannot have a field with the same key as the `tagKey`.

```go
type Shape struct {
	arri.Union `tagKey:"type"`
	Rectangle  *Rectangle
	Circle     *Circle
}
```

```json
{ "type": "rectangle", "width": 10, "height": 20 }
```

**Adjacently Tagged**

Use `tagKey` and `valueKey` to put the variant name and the variant's value side by side.

```go
type Shape struct {
	arri.Union `tagKey:"kind" valueKey:"data"`
	Rectangle  *Rectangle
	Circle     *Circle
}
```

```json
{ "kind": "rectangle", "data": { "width": 10, "height": 20 } }
```

#### Encoding Behavior

- `arri.EncodeJSON()` returns an error if more than one variant is set
- If no variant is set the first variant is encoded with its zero value. (Recursive variants are skipped.)

#### Legacy Discriminators (Deprecated)

Structs using the `discriminator` and `discriminatorKey` tags are still supported, but they are deprecated and are output as internally tagged unions. They can be migrated like so:

```go
// before
type Shape struct {
	arri.DiscriminatorKey `discriminatorKey:"kind"`
	Rectangle *Rectangle  `discriminator:"RECTANGLE"`
	Circle    *Circle     `discriminator:"CIRCLE"`
}

// after
type Shape struct {
	arri.Union `tagKey:"kind"`
	Rectangle  *Rectangle `tag:"RECTANGLE"`
	Circle     *Circle    `tag:"CIRCLE"`
}
```

When `discriminatorKey` isn't specified the tag key is `"type"`. A struct cannot use both `arri.Union` and the `discriminator` tags.

### Recursive Types

Recursive types are supported so long as all of the field types are supported by arri

```go
type BinaryTree struct {
	Left: *BinaryTree
	Right: *BinaryTree
}
```

Outputted JTD:

```json
{
    "properties": {
        "left": {
            "ref": "BinaryTree",
            "nullable": true
        },
        "right": {
            "ref": "BinaryTree",
            "nullable": true
        }
    },
    "metadata": {
        "id": "BinaryTree"
    }
}
```

### Optional Fields

By default arri treats all fields as required. You can define optional fields using the `arri.Option` type

```go
type User struct {
    Id string
    Name arri.Option[string]
    Email arri.Option[string]
}
```

Outputted ATD:

```json
{
    "properties": {
        "id": { "type": "string" }
    },
    "optionalProperties": {
        "name": { "type": "string" },
        "email": { "type": "string" }
    },
    "metadata": {
        "id": "User"
    }
}
```

Example outputted JSON:

```json
// with set optional values
{
    "id": "1",
    "name": "john doe",
    "email": "johndoe@gmail.com"
}

// with unset optional values
{
    "id": "1",
}
```

#### Working With `arri.Option`

```go
// initializing options
optionalString := arri.Some("hello world") // initialize optional with value
optionalString := arri.None[string]() // initialize optional with no value

// working with options
optionalString.Unwrap() // extract the inner value. panics if there is no value
optionalString.UnwrapOr("some-fallback") // extract the inner value if it exist. otherwise use the fallback
optionalString.IsSome() // returns true if inner value has been set
optionalString.IsNone() // returns true if inner value has not been set
optionalString.Set("hello world again") // update the inner value
optionalString.Unset() // unset the inner value
```

```go
type Option[T] interface {
    Unwrap() T bool
    Set(val T)
    Unset()
}
```

### Nullable Types

All pointers are treated as nullable with the exception of maps and arrays which will be serialized as empty objects and empty arrays respectively.

In cases where you don't want to use pointers you can use the `arri.Nullable` type.

```go
type User struct {
    Id string
    Name *string // this is treated as nullable during encoding/decoding
    Email arri.Nullable[string] // this is also treated as nullable during encoding/decoding
}
```

Outputted ATD:

```json
{
    "properties": {
        "id": {
            "type": "string"
        },
        "name": {
            "type": "string",
            "nullable": true
        },
        "email": {
            "type": "string",
            "nullable": true
        }
    },
    "metadata": {
        "id": "User"
    }
}
```

Example outputted JSON:

```json
// with set nullable values / set pointers
{
    "id": "1",
    "name": "john doe",
    "email": "johndoe@gmail.com"
}

// with unset nullable values / unset pointers
{
    "id": "1",
    "name": null,
    "email": null
}
```

#### Working with `arri.Nullable`

```go
// initializing nullable types
nullableString := arri.NotNull("hello world") // initialize nullable with value
nullableString := arri.Null[string]() // initialize nullable without value

// working with nullables
nullableString.Unwrap() // extract the inner value. panics if not set
nullableString.UnwrapOr("some-fallback") // extract the inner value if it exists. if it doesn't exists return the fallback
nullableString.IsNull() // returns true if null
nullableString.Set("hello world again") // update the inner value
nullableString.Unset() // unset the inner value
```

## Helper Types

### Pair

Represents a key-value pair

```go
arri.Pair("foo", "bar")
arri.Pair(0, true)
arri.Pair("baz", []string{})
```

### Ordered Map

A replacement for map that preserves the key order. Only string keys are supported. Key order is also preserved during serialization.

```go
m := arri.OrderedMap[bool]{}

m.Add(arri.Pair("Foo", true))
m.Add(arri.Pair("Bar", false))

m.Get("Foo") // returns *true
m.Get("Bar") // returns *false
m.Get("Baz") // returns nil

m.Set("Foo", false)
m.Get("Foo") // returns *false

m.Len() // returns 2
m.Keys() // returns ["Foo", "Bar"]
m.Values() // returns [true, false]
m.Entries() // returns [arri.Pair["Foo":true], arri.Pair["Bar":false]]
```

You can also initialize an ordered map with data

```go
m := arri.OrderedMapWithData(
    arri.Pair("Foo", true),
    arri.Pair("Bar", false),
)
```

## Custom Call Types

Every handler and middleware receives a `*T`, where `T` is the app's call type. `AppOptions.NewCall` makes one for every call from the `*arriserver.RpcCall`, which has what the server knows about the call: its name, headers, connection, client version and context. Embed it in your own type to add fields that middleware fills in:

```go
type Call struct {
	*arriserver.RpcCall
	User arri.Option[User]
	DB   *sql.DB
}

app := arriserver.NewApp(arriserver.AppOptions[Call]{
	NewCall: func(call *arriserver.RpcCall) *Call {
		return &Call{RpcCall: call, DB: db}
	},
})

arriserver.Use(app, func(call *Call, next func() *arri.Error) error {
	token, _ := call.Headers.Get("authorization")
	if user, ok := getUserFromToken(token); ok {
		call.User = arri.Some(user)
	}
	next()
	return nil
})

func GetProfile(_ arri.EmptyMessage, call *Call) (Profile, error) {
	if call.User.IsNone() {
		return Profile{}, arri.NewError(arri.CodeUnauthenticated, "sign in first")
	}
	return loadProfile(call.DB, call.User.Unwrap().Id)
}
```

If you don't need extra fields, use `arriserver.RpcCall` itself:

```go
app := arriserver.NewApp(arriserver.AppOptions[arriserver.RpcCall]{
	NewCall: func(call *arriserver.RpcCall) *arriserver.RpcCall { return call },
})
```

`call.Connection.Data` is a map that lives as long as the connection, for state that several calls on it share, like a session a middleware looked up once.
