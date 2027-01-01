//! Core building blocks for Arri RPC models in Rust.
//!
//! This crate provides three capabilities for your types:
//!
//! - [`Type`]: produce an [Arri Type Definition](https://github.com/modiimedia/arri/blob/master/specifications/arri_type_definition.md)
//! - [`Encode`]: write the type using any [`Encoder`] (currently [JSON](json))
//! - [`Decode`]: read the type using any [`Decoder`] (currently [JSON](json))
//!
//! All three are normally implemented with `#[derive(Arri)]`:
//!
//! ```
//! use arri::{Arri, Nullable, Timestamp};
//!
//! /// A user of the application
//! #[derive(Arri)]
//! struct User {
//!     id: String,
//!     name: Nullable<String>,
//!     created_at: Timestamp,
//!     /// The user's biography
//!     bio: Option<String>,
//! }
//!
//! let user: User = arri::json::from_str(
//!     r#"{"id":"1","name":null,"created_at":"2001-01-01T16:00:00.000Z"}"#,
//! )
//! .unwrap();
//! assert_eq!(
//!     arri::json::to_string(&user).unwrap(),
//!     r#"{"id":"1","name":null,"created_at":"2001-01-01T16:00:00.000Z"}"#,
//! );
//! ```
//!
//! The [`rpc`] module has the pieces of the Arri RPC protocol every client and server shares: the
//! message format, error codes, headers and procedure kinds.
//!
//! # Optional vs nullable
//!
//! - `Option<T>` fields may be omitted from the payload. They are placed under `optionalProperties`.
//! - [`Nullable<T>`] values must be present but may be `null`. They are marked with `isNullable`.
//! - `Option<Nullable<T>>` fields may be omitted, `null`, or `T`.
//!
//! `Option<T>` is only meaningful as a struct field, so it does not implement the arri traits itself.
//!
//! # Supporting new formats
//!
//! The [`Encoder`] / [`Decoder`] traits describe values in terms of the Arri type system
//! (int64, timestamp, objects with known lengths, etc.) rather than in terms of JSON tokens.
//! How a value is represented is decided by the format. For example the JSON format writes
//! `int64` values as strings while a binary format could write them natively.
//!
//! # Features
//!
//! | feature    | default | description |
//! | ---------- | ------- | ----------- |
//! | `derive`   | yes     | `#[derive(Arri)]` |
//! | `chrono`   | no      | arri traits for `chrono::DateTime<Utc>` and `chrono::DateTime<FixedOffset>` |
//! | `time`     | no      | arri traits for `time::OffsetDateTime` and `time::UtcDateTime` |
//! | `indexmap`      | no      | arri traits for `indexmap::IndexMap<String, V>` |
//! | `serde`         | no      | serde `Serialize` / `Deserialize` for arri's own types ([`Timestamp`], [`Nullable`], [`Value`], [`Number`], [`Primitive`]) and `Serialize` for [`TypeDef`] / [`Metadata`] / [`AppDef`] |
//! | `sqlx-postgres` | no      | `sqlx` 0.9 `Type` / `Encode` / `Decode` (and `PgHasArrayType`) for [`sqlx::Json`], [`Value`], [`Nullable`], and [`Timestamp`] on PostgreSQL |
//! | `sqlx-mysql`    | no      | `sqlx` 0.9 `Type` / `Encode` / `Decode` for [`sqlx::Json`], [`Value`], [`Nullable`], and [`Timestamp`] on MySQL |
//! | `sqlx-sqlite`   | no      | `sqlx` 0.9 `Type` / `Encode` / `Decode` for [`sqlx::Json`], [`Value`], [`Nullable`], and [`Timestamp`] on SQLite |

// allows the derive macro output (which references `::arri`) to be used inside this crate
extern crate self as arri;

// runs the examples in the README as doc tests so they stay up to date
#[cfg(doctest)]
#[doc = include_str!("../README.md")]
struct ReadmeDoctests;

mod app_def;
mod decode;
mod encode;
mod impls;
pub mod json;
mod nullable;
pub mod rpc;
mod schema;
#[cfg(any(
    feature = "sqlx-postgres",
    feature = "sqlx-mysql",
    feature = "sqlx-sqlite"
))]
pub mod sqlx;
mod timestamp;
mod type_def;
mod value;

#[doc(hidden)]
pub mod __private;

pub use app_def::{AppDef, AppDefBuilder, AppInfo, ExternalDocs, SCHEMA_VERSION};
/// Derives [`Type`], [`Encode`], and [`Decode`] for a struct or enum.
///
/// # Mapping
///
/// | Rust                                    | Arri schema form                         |
/// | --------------------------------------- | ---------------------------------------- |
/// | struct with named fields                | `properties`                             |
/// | struct with a single unnamed field      | the schema of the inner type             |
/// | enum where every variant is a unit      | `enum`                                   |
/// | any other enum                          | `union`                                  |
///
/// Union variants are mapped as follows:
///
/// - unit variants are empty objects (`{"properties": {}}`)
/// - newtype variants (`Variant(T)`) use the schema of `T`
/// - struct variants are anonymous objects
///
/// The variants of internally tagged unions (`#[arri(tag_key = "...")]`) share an object with the
/// tag, so they must be objects: struct variants, or newtype variants holding a struct with named
/// fields or a type that wraps one (a newtype struct, `Box<T>`, etc.). None of their fields can
/// use the tag's key. Breaking either rule is a compile error. For a generic union whose newtype variant holds a type parameter, the check
/// happens when the union is encoded with a specific type, so it shows up in `cargo build`
/// and `cargo test` but not in `cargo check`:
///
/// ```compile_fail,E0080
/// use arri::Arri;
///
/// #[derive(Arri)]
/// struct Shape {
///     kind: String,
/// }
///
/// #[derive(Arri)]
/// #[arri(tag_key = "kind")]
/// enum Message<T> {
///     Data(T),
/// }
///
/// // `Shape` has a field named "kind", which conflicts with the tag
/// let json = arri::json::to_string(&Message::Data(Shape { kind: "circle".into() }));
/// ```
///
/// # Metadata
///
/// - The type name becomes `metadata.id`. For generic types the [generic name](Type::generic_name)
///   of each type argument comes first (`Page<User>` becomes `UserPage` and `Page<Vec<User>>`
///   becomes `UserArrayPage`).
/// - Doc comments become `metadata.description` (on types, fields, and union variants)
/// - `#[deprecated]` becomes `metadata.isDeprecated`, and the deprecation note becomes `metadata.deprecatedNote`
///
/// # Attributes
///
/// Container attributes:
///
/// - `#[arri(id = "...")]`: override the type id
/// - `#[arri(rename_all = "...")]`: rename every field (structs) or variant (enums). Accepts
///   `snake_case`, `camelCase`, `PascalCase`, `SCREAMING_SNAKE_CASE`, `kebab-case`,
///   `SCREAMING-KEBAB-CASE`, `lowercase`, and `UPPERCASE`
/// - `#[arri(strict)]`: reject unknown keys when decoding (sets `isStrict` for structs)
/// - `#[arri(tag_key = "...")]`: make an enum an internally tagged union
/// - `#[arri(tag_key = "...", value_key = "...")]`: make an enum an adjacently tagged union
/// - `#[arri(crate = "...")]`: path to the `arri` crate, if it has been re-exported elsewhere
///
/// Variant attributes:
///
/// - `#[arri(rename = "...")]`: override the variant's serial value
/// - `#[arri(rename_all = "...")]`: rename every field of a struct variant
///
/// Field attributes:
///
/// - `#[arri(rename = "...")]`: override the field's key
/// - `#[arri(skip)]`: exclude the field from the schema and from encoding. When decoding the field
///   is set to `Default::default()`. The field's type doesn't need to implement any arri traits.
///   Type parameters that are only used by skipped fields don't need to implement them either,
///   and aren't part of the type's id.
/// - `#[arri(skip, default = "path::to::fn")]`: same as `skip` but the value comes from calling `fn()`
///
/// ```
/// use arri::Arri;
///
/// #[derive(Default)]
/// struct Connection;
///
/// #[derive(Arri)]
/// struct Session {
///     id: String,
///     #[arri(skip)]
///     connection: Connection,
///     #[arri(skip, default = "default_retries")]
///     retries: u8,
/// }
///
/// fn default_retries() -> u8 {
///     3
/// }
///
/// let session: Session = arri::json::from_str(r#"{"id":"1"}"#).unwrap();
/// assert_eq!(session.retries, 3);
/// assert_eq!(arri::json::to_string(&session).unwrap(), r#"{"id":"1"}"#);
/// ```
#[cfg(feature = "derive")]
pub use arri_derive::Arri;
pub use decode::{Decode, DecodeError, DecodeErrorKind, Decoder, PathSegment};
pub use encode::{Encode, EncodeError, Encoder};
pub use nullable::Nullable;
/// The variants of [`Nullable`] are exported so they can be used without a prefix (like `Some` and `None`)
pub use nullable::Nullable::{Null, Present};
pub use schema::{SchemaCollision, SchemaContext, SchemaError, Type, definitions_of, type_def_of};
pub use timestamp::{Timestamp, TimestampError};
pub use type_def::{Form, Metadata, Primitive, Properties, TypeDef, Union};
pub use value::{Number, Value, ValueDecoder, ValueEncoder, from_value, to_value};

/// Marker trait for types that can describe, encode, and decode themselves.
///
/// Implemented automatically for every type that implements [`Type`], [`Encode`], and [`Decode`].
pub trait Arri: Type + Encode + Decode {}

impl<T: Type + Encode + Decode> Arri for T {}

/// Commonly used items.
///
/// ```
/// use arri::prelude::*;
///
/// #[derive(Arri)]
/// struct User {
///     id: String,
///     name: Nullable<String>,
///     created_at: Timestamp,
/// }
///
/// let user = User {
///     id: "1".to_string(),
///     name: Null,
///     created_at: Timestamp::now(),
/// };
/// assert!(matches!(user.name, Null));
/// ```
pub mod prelude {
    pub use crate::{Arri, Null, Nullable, Present, Timestamp, Value};
}
