//! Models and sample values shared by the `sqlx_*` integration tests.
#![allow(dead_code)]

use std::collections::BTreeMap;

use arri::{Arri, Null, Nullable, Timestamp, Value};

#[derive(Arri, Debug, PartialEq)]
#[arri(rename_all = "camelCase")]
pub struct UserSettings {
    pub theme: String,
    pub max_items: i64,
    pub nickname: Nullable<String>,
    pub note: Option<String>,
    pub tags: Vec<String>,
    pub limits: BTreeMap<String, u64>,
    pub role: Role,
    pub shape: Shape,
}

#[derive(Arri, Debug, PartialEq)]
#[arri(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum Role {
    Admin,
    Member,
}

#[derive(Arri, Debug, PartialEq)]
#[arri(tag_key = "kind", rename_all = "camelCase")]
pub enum Shape {
    Circle { radius: f64 },
    Empty,
}

/// Settings that exercise i64/u64 extremes (encoded as JSON strings), nullable and optional
/// fields, enums, and internally tagged unions.
pub fn sample_settings() -> UserSettings {
    let mut limits = BTreeMap::new();
    limits.insert("requests".to_string(), u64::MAX);
    UserSettings {
        theme: "dark".into(),
        max_items: i64::MIN,
        nickname: Null,
        note: Some("hello".into()),
        tags: vec!["rust".into(), "arri".into()],
        limits,
        role: Role::Admin,
        shape: Shape::Circle { radius: 2.5 },
    }
}

pub fn sample_extra() -> Value {
    Value::Object(vec![
        ("ok".into(), Value::Bool(true)),
        (
            "items".into(),
            Value::List(vec![Value::from(1), Value::Null]),
        ),
    ])
}

pub fn ts(input: &str) -> Timestamp {
    Timestamp::parse(input).unwrap()
}

/// Instants that cover the edges of each database's timestamp encoding: the Unix and PostgreSQL
/// (2000-01-01) epochs, the instants just before them, leap days, and microsecond precision.
pub const TIMESTAMPS: &[&str] = &[
    "1970-01-01T00:00:00Z",
    "1969-12-31T23:59:59.999999Z",
    "2000-01-01T00:00:00Z",
    "1999-12-31T23:59:59.000001Z",
    "2024-02-29T12:30:45.123456Z",
    "2038-01-19T03:14:07Z",
    "2001-01-01T08:00:00.5-08:00",
];

/// Read a database URL from `var`, falling back to the database in `tests/databases/docker-compose.yml`.
pub fn database_url(var: &str, default: &str) -> String {
    std::env::var(var).unwrap_or_else(|_| default.to_string())
}

pub fn connect_error(db: &str, url: &str, err: impl std::fmt::Display) -> String {
    format!(
        "failed to connect to {db} at {url}: {err}\n\
         start the test databases with `pnpm db-tests:up` (see tests/databases/docker-compose.yml)"
    )
}
