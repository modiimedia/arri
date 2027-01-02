# Arri App Definition

This document specifies the Arri app definition. The current schema version is `0.1.0`.

The definition format is still evolving (see [#219](https://github.com/modiimedia/arri/issues/219)), and the schema version changes whenever it does.

## Table of Contents

- [Overview](#overview)
- [Key Order](#key-order)
- [Fields](#fields)
    - [Info Object](#info-object)
    - [Transports Object](#transports-object)
    - [Procedures Object](#procedures-object)
    - [Definitions Object](#definitions-object)
- [Complete Example](#complete-example)

## Overview

An app definition is a JSON document that describes an [Arri RPC](/specifications/arri_rpc.md) server: its procedures, the types they send and receive, and the transports it can be reached over. Client generators read it to generate clients, and servers serve it through the built-in `arri.describe` procedure.

Procedures and types don't depend on the transport. Everything a particular transport's clients need to know (paths, limits) is in [`transports`](#transports-object).

## Key Order

The order of keys in an object is significant: [`transports`](#transports-object) lists the server's transports in its order of preference, and generators keep the order of procedures and type properties in the code they generate. Producers must write keys in a deliberate order, and consumers must preserve the order they read them in, even though JSON itself doesn't require it.

## Fields

| Field Name    | Type                                      | Required | Description                                                                                                                         |
| ------------- | ----------------------------------------- | -------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| schemaVersion | string                                    | yes      | The version of this specification the definition follows (`"0.1.0"`)                                                                |
| info          | [Info Object](#info-object)               | no       | Metadata about the API                                                                                                              |
| externalDocs  | object                                    | no       | A link to further documentation: `url` (required) and `description`                                                                 |
| transports    | [Transports Object](#transports-object)   | no       | The transports the server offers, in its order of preference                                                                        |
| procedures    | [Procedures Object](#procedures-object)   | yes      | Every procedure the server serves, except [built-in procedures](/specifications/arri_rpc.md#reserved-names), which are never listed |
| definitions   | [Definitions Object](#definitions-object) | yes      | The types procedures send and receive, and any other types generators should create                                                 |

### Info Object

| Field Name  | Type   | Required | Description                                                                                                                                            |
| ----------- | ------ | -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| title       | string | no       | The name of the API                                                                                                                                    |
| description | string | no       | A description of the API                                                                                                                               |
| version     | string | no       | The API's version. Generated clients send it with every call in the `client-version` header, so servers can tell which version a client was built from |

Other string fields may be added and are ignored by consumers that don't know them.

### Transports Object

Keys are transport names (e.g. `http`, `ws`), matching the names servers and clients use for their transport adapters and dispatchers. Values are [transport entries](#transport-entry). Each server adapter writes its own entry. Code generators copy the whole object into generated clients unchanged, so a custom transport's settings reach its client dispatcher without generator support.

The keys are in the server's order of preference. A client that isn't told which transport to use picks the first one it can use that carries the call's kind. See [Choosing a Transport](/specifications/arri_rpc.md#choosing-a-transport).

A definition without `transports` describes procedures and types only, e.g. one written by hand for generating types.

#### Transport Entry

Every entry can have these fields. Each binding's specification defines the rest of its entry: see [HTTP](/specifications/arri_rpc_http.md) (`prefix`) and [WebSocket](/specifications/arri_rpc_ws.md) (`path`).

| Field Name     | Type     | Required | Description                                                                                                                                             |
| -------------- | -------- | -------- | ------------------------------------------------------------------------------------------------------------------------------------------------------- |
| supportedKinds | string[] | yes      | The [kinds](#procedure-object) of procedure the server serves over this transport. Calls of other kinds over it fail with `UNIMPLEMENTED`. Never empty. |

`supportedKinds` is required even when a transport carries every kind, so each entry says exactly what it carries and there's no default to misread. It lists what is supported rather than what isn't, so a kind added to the protocol later isn't assumed to work over a transport written before it existed. Clients treat an entry without it as carrying nothing.

```json
{
    "http": {
        "prefix": "/rpcs",
        "supportedKinds": ["unary", "out_stream"]
    },
    "ws": {
        "path": "/rpcs/arri/ws",
        "supportedKinds": ["unary", "out_stream", "in_stream", "duplex_stream"]
    }
}
```

Here the server prefers HTTP, but doesn't serve input or bidirectional streams over it (e.g. because it runs behind a load balancer without sticky sessions). Clients use HTTP for unary calls and output streams, and WebSockets for the rest.

### Procedures Object

Keys are procedure names, following the [procedure name rules](/specifications/arri_rpc.md#procedure-names). Dots group procedures into services: `users.getUser` and `users.createUser` become `client.users.getUser()` and `client.users.createUser()` in generated clients. Values are [procedure objects](#procedure-object).

#### Procedure Object

| Field Name      | Type    | Required | Description                                                                                                                                                                                   |
| --------------- | ------- | -------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| kind            | string  | yes      | `unary` (one input, one output), `out_stream` (one input, a stream of outputs), `in_stream` (a stream of inputs, one output), or `duplex_stream` (a stream of inputs and a stream of outputs) |
| input           | string  | no       | The name of the input type in [`definitions`](#definitions-object), or of each item of the input stream. Omitted if the procedure takes no input.                                             |
| output          | string  | no       | The name of the output type in [`definitions`](#definitions-object), or of each item of the output stream. Omitted if the procedure returns nothing.                                          |
| description     | string  | no       | Becomes the doc comment of the generated method                                                                                                                                               |
| isDeprecated    | boolean | no       | Marks the procedure as deprecated                                                                                                                                                             |
| deprecatedNote  | string  | no       | Why it's deprecated, or what to use instead                                                                                                                                                   |
| deprecatedSince | string  | no       | The API version it was deprecated in                                                                                                                                                          |
| httpPath        | string  | no       | The procedure's path over the [HTTP binding](/specifications/arri_rpc_http.md), including the HTTP prefix (e.g. `/rpcs/users/get-user`). Present whenever the server serves HTTP.             |

`httpPath` is the only transport-specific field on a procedure, because HTTP is the only binding that gives each procedure its own route. Clients use it instead of deriving a path from the procedure name.

### Definitions Object

Keys are type names. Values are [Arri Type Definitions](/specifications/arri_type_definition.md). If a type has `metadata.id`, it must equal its key.

The server names every type, including ones that are anonymous in its own code (e.g. an inline input object). Generators use the names as given, adjusted only to the target language's naming conventions, so every generated client agrees on them. The TypeScript server uses `metadata.id` when a schema has one, and otherwise the procedure name followed by `Input` or `Output` in PascalCase (`users.getUser` → `UsersGetUserInput`).

```json
{
    "UsersGetUserInput": {
        "properties": {
            "userId": { "type": "string" }
        }
    },
    "User": {
        "properties": {
            "id": { "type": "string" },
            "name": { "type": "string" }
        },
        "metadata": { "id": "User" }
    }
}
```

## Complete Example

The definition the TypeScript server produces for three procedures, served over HTTP (with split calls turned off) and WebSockets. Empty `metadata` objects are left out.

```json
{
    "schemaVersion": "0.1.0",
    "info": {
        "title": "My API",
        "version": "12"
    },
    "transports": {
        "http": {
            "prefix": "/rpcs",
            "supportedKinds": ["unary", "out_stream"]
        },
        "ws": {
            "path": "/rpcs/arri/ws",
            "supportedKinds": [
                "unary",
                "out_stream",
                "in_stream",
                "duplex_stream"
            ]
        }
    },
    "procedures": {
        "users.getUser": {
            "kind": "unary",
            "input": "UsersGetUserInput",
            "output": "User",
            "description": "Get a user by id",
            "httpPath": "/rpcs/users/get-user"
        },
        "users.watchUser": {
            "kind": "out_stream",
            "input": "UsersWatchUserInput",
            "output": "User",
            "httpPath": "/rpcs/users/watch-user"
        },
        "users.importUsers": {
            "kind": "in_stream",
            "input": "User",
            "output": "UsersImportUsersOutput",
            "isDeprecated": true,
            "deprecatedNote": "Use users.createUsers",
            "deprecatedSince": "11",
            "httpPath": "/rpcs/users/import-users"
        }
    },
    "definitions": {
        "UsersGetUserInput": {
            "properties": {
                "userId": { "type": "string" }
            }
        },
        "User": {
            "properties": {
                "id": { "type": "string" },
                "name": { "type": "string" },
                "role": {
                    "enum": ["STANDARD", "ADMIN"],
                    "metadata": { "id": "UserRole" }
                },
                "createdAt": { "type": "timestamp" }
            },
            "metadata": { "id": "User" }
        },
        "UsersWatchUserInput": {
            "properties": {
                "userId": { "type": "string" }
            }
        },
        "UsersImportUsersOutput": {
            "properties": {
                "count": { "type": "uint32" }
            }
        }
    }
}
```

Clients built from it call `users.getUser` and `users.watchUser` over HTTP, and `users.importUsers` over WebSockets, since HTTP doesn't carry input streams on this server.
