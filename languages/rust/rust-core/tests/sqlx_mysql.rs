//! MySQL integration tests for arri's `sqlx` support.
//!
//! These need a running database, so they're `#[ignore]`d during `cargo test`. Run them with
//! `pnpm db-tests` from the repo root, or start the databases with `pnpm db-tests:up` and then run
//! `pnpm nx db-test rust-core`. Set `ARRI_TEST_MYSQL_URL` to test against another database.
#![deny(warnings)]

#[cfg(all(feature = "sqlx-mysql", feature = "derive"))]
mod sqlx_common;

#[cfg(all(feature = "sqlx-mysql", feature = "derive"))]
mod mysql_integration {
    use arri::{Null, Nullable, Present, Timestamp, Value, sqlx::Json};
    use sqlx::{AssertSqlSafe, Connection, FromRow, MySqlConnection, Row};

    use crate::sqlx_common::{
        TIMESTAMPS, UserSettings, connect_error, database_url, sample_extra, sample_settings, ts,
    };

    async fn connect() -> MySqlConnection {
        let url = database_url(
            "ARRI_TEST_MYSQL_URL",
            "mysql://arri:arri@127.0.0.1:53306/arri?ssl-mode=disabled",
        );
        MySqlConnection::connect(&url)
            .await
            .unwrap_or_else(|err| panic!("{}", connect_error("MySQL", &url, err)))
    }

    fn unix_micros(ts: Timestamp) -> i64 {
        ts.unix_seconds() * 1_000_000 + (ts.subsec_nanos() / 1_000) as i64
    }

    #[derive(FromRow, Debug)]
    struct UserRow {
        id: i64,
        bio: Nullable<String>,
        settings: Json<UserSettings>,
        settings_text: Json<UserSettings>,
        settings_blob: Json<UserSettings>,
        optional_settings: Nullable<Json<UserSettings>>,
        extra: Value,
        nullable_extra: Nullable<Value>,
        created_at: Timestamp,
        updated_at: Timestamp,
        deleted_at: Nullable<Timestamp>,
    }

    #[tokio::test]
    #[ignore = "requires MySQL: run `pnpm db-tests`"]
    async fn round_trip_with_from_row() {
        let mut conn = connect().await;
        sqlx::query(
            r#"
            CREATE TEMPORARY TABLE users (
                id BIGINT PRIMARY KEY,
                bio TEXT NULL,
                settings JSON NOT NULL,
                settings_text TEXT NOT NULL,
                settings_blob BLOB NOT NULL,
                optional_settings JSON NULL,
                extra JSON NOT NULL,
                nullable_extra JSON NULL,
                created_at DATETIME(6) NOT NULL,
                updated_at TIMESTAMP(6) NOT NULL,
                deleted_at DATETIME(6) NULL
            )
            "#,
        )
        .execute(&mut conn)
        .await
        .unwrap();

        let settings = sample_settings();
        let extra = sample_extra();
        let created_at = ts("2024-02-29T12:30:45.123456Z");
        let deleted_at = ts("2025-01-01T00:00:00Z");
        let insert = "INSERT INTO users VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)";

        // Row 1: nullable fields are Null, extra is an object
        sqlx::query(insert)
            .bind(1i64)
            .bind(Nullable::<String>::Null)
            .bind(Json(&settings))
            .bind(Json(&settings))
            .bind(Json(&settings))
            .bind(Nullable::<Json<&UserSettings>>::Null)
            .bind(&extra)
            .bind(Nullable::<Value>::Null)
            .bind(created_at)
            .bind(created_at)
            .bind(Nullable::<Timestamp>::Null)
            .execute(&mut conn)
            .await
            .unwrap();

        // Row 2: nullable fields are Present, and Value::Null is JSON null (not SQL NULL)
        sqlx::query(insert)
            .bind(2i64)
            .bind(Present("systems engineer"))
            .bind(Json(&settings))
            .bind(Json(&settings))
            .bind(Json(&settings))
            .bind(Present(Json(&settings)))
            .bind(Value::Null)
            .bind(Present(Value::Null))
            .bind(created_at)
            .bind(created_at)
            .bind(Present(deleted_at))
            .execute(&mut conn)
            .await
            .unwrap();

        let rows: Vec<UserRow> = sqlx::query_as("SELECT * FROM users ORDER BY id")
            .fetch_all(&mut conn)
            .await
            .unwrap();
        let [row1, row2] = &rows[..] else {
            panic!("expected 2 rows, got {}", rows.len());
        };

        assert_eq!(row1.id, 1);
        assert_eq!(row1.bio, Null);
        assert_eq!(*row1.settings, settings);
        assert_eq!(*row1.settings_text, settings);
        assert_eq!(*row1.settings_blob, settings);
        assert_eq!(row1.optional_settings, Null);
        assert_eq!(row1.extra, extra);
        assert_eq!(row1.nullable_extra, Null);
        assert_eq!(row1.created_at, created_at);
        assert_eq!(row1.updated_at, created_at);
        assert_eq!(row1.deleted_at, Null);

        assert_eq!(row2.id, 2);
        assert_eq!(row2.bio, Present("systems engineer".to_string()));
        assert_eq!(
            row2.optional_settings.as_ref().map(|j| &**j),
            Present(&settings)
        );
        assert_eq!(row2.extra, Value::Null);
        assert_eq!(row2.nullable_extra, Present(Value::Null));
        assert_eq!(row2.deleted_at, Present(deleted_at));

        // The server parsed what arri sent as the expected JSON (i64/u64 as strings, JSON null
        // vs. SQL NULL) and stored the expected UTC instant in both column types
        let checks: Vec<(String, String, String, i64, String, i64)> = sqlx::query_as(
            r#"
            SELECT
                settings->>'$.maxItems',
                settings->>'$.limits.requests',
                JSON_TYPE(extra),
                nullable_extra IS NULL,
                CAST(created_at AS CHAR),
                CAST(UNIX_TIMESTAMP(updated_at) * 1000000 AS SIGNED)
            FROM users ORDER BY id
            "#,
        )
        .fetch_all(&mut conn)
        .await
        .unwrap();
        let min = "-9223372036854775808".to_string();
        let max = "18446744073709551615".to_string();
        let local = "2024-02-29 12:30:45.123456".to_string();
        let micros = unix_micros(created_at);
        assert_eq!(
            checks,
            [
                (
                    min.clone(),
                    max.clone(),
                    "OBJECT".into(),
                    1,
                    local.clone(),
                    micros
                ),
                (min, max, "NULL".into(), 0, local, micros),
            ]
        );
    }

    /// `Timestamp` assumes the session time zone is UTC, which `sqlx` sets on connect.
    #[tokio::test]
    #[ignore = "requires MySQL: run `pnpm db-tests`"]
    async fn session_time_zone_is_utc() {
        let mut conn = connect().await;
        let tz: String = sqlx::query_scalar("SELECT @@session.time_zone")
            .fetch_one(&mut conn)
            .await
            .unwrap();
        assert_eq!(tz, "+00:00");
    }

    #[tokio::test]
    #[ignore = "requires MySQL: run `pnpm db-tests`"]
    async fn timestamp_encoding_matches_server() {
        let mut conn = connect().await;
        // The server computes the expected value itself from the Unix epoch and a microsecond
        // offset, which also works before 1970 (unlike `FROM_UNIXTIME`).
        let sql = r#"
            SELECT
                CAST(? AS DATETIME(6)) = TIMESTAMPADD(MICROSECOND, ?, CAST('1970-01-01' AS DATETIME(6))),
                TIMESTAMPADD(MICROSECOND, ?, CAST('1970-01-01' AS DATETIME(6)))
        "#;

        for input in TIMESTAMPS {
            let expected = ts(input);
            let micros = unix_micros(expected);
            let (equal, decoded): (i64, Timestamp) = sqlx::query_as(sql)
                .bind(expected)
                .bind(micros)
                .bind(micros)
                .fetch_one(&mut conn)
                .await
                .unwrap();
            assert_eq!(equal, 1, "server disagrees with the encoding of {input}");
            assert_eq!(decoded, expected, "{input}");
        }

        // MySQL stores microseconds, so nanoseconds are truncated
        let equal: i64 =
            sqlx::query_scalar("SELECT CAST(? AS DATETIME(6)) = '2001-01-01 00:00:00.123456'")
                .bind(ts("2001-01-01T00:00:00.123456789Z"))
                .fetch_one(&mut conn)
                .await
                .unwrap();
        assert_eq!(equal, 1);

        // DATETIME without fractional seconds, and DATE (binary values without a time part)
        let (no_fraction, date): (Timestamp, Timestamp) = sqlx::query_as(
            "SELECT CAST('2024-02-29 12:30:45' AS DATETIME), CAST('2024-02-29' AS DATETIME)",
        )
        .fetch_one(&mut conn)
        .await
        .unwrap();
        assert_eq!(no_fraction, ts("2024-02-29T12:30:45Z"));
        assert_eq!(date, ts("2024-02-29T00:00:00Z"));

        let null: Nullable<Timestamp> = sqlx::query_scalar("SELECT CAST(NULL AS DATETIME(6))")
            .fetch_one(&mut conn)
            .await
            .unwrap();
        assert_eq!(null, Null);
    }

    /// `raw_sql` uses the text protocol, so every value comes back as text.
    #[tokio::test]
    #[ignore = "requires MySQL: run `pnpm db-tests`"]
    async fn text_protocol_decoding() {
        let mut conn = connect().await;
        let settings = sample_settings();
        let settings_json = arri::json::to_string(&settings).unwrap();

        // The text protocol has no bind parameters, so the JSON is inlined. It's arri's own output
        // for `sample_settings()`, which has no single quotes or backslashes.
        assert!(!settings_json.contains(['\'', '\\']));
        let row = sqlx::raw_sql(AssertSqlSafe(format!(
            r#"
            SELECT
                CAST('2024-02-29 12:30:45.123456' AS DATETIME(6)) AS dt,
                CAST('2024-02-29 12:30:45' AS DATETIME) AS dt_no_fraction,
                CAST('{settings_json}' AS JSON) AS json_doc,
                JSON_ARRAY(1, NULL, 'a') AS value_doc,
                CAST(NULL AS JSON) AS null_doc,
                CAST('null' AS JSON) AS json_null_doc
            "#
        )))
        .fetch_one(&mut conn)
        .await
        .unwrap();

        assert_eq!(
            row.get::<Timestamp, _>("dt"),
            ts("2024-02-29T12:30:45.123456Z")
        );
        assert_eq!(
            row.get::<Timestamp, _>("dt_no_fraction"),
            ts("2024-02-29T12:30:45Z")
        );
        assert_eq!(*row.get::<Json<UserSettings>, _>("json_doc"), settings);
        assert_eq!(
            row.get::<Value, _>("value_doc"),
            Value::List(vec![Value::from(1), Value::Null, Value::String("a".into())])
        );
        assert_eq!(row.get::<Nullable<Value>, _>("null_doc"), Null);
        assert_eq!(
            row.get::<Nullable<Value>, _>("json_null_doc"),
            Present(Value::Null)
        );
    }

    #[tokio::test]
    #[ignore = "requires MySQL: run `pnpm db-tests`"]
    async fn decode_errors_propagate_arri_errors() {
        let mut conn = connect().await;
        let err =
            sqlx::query_scalar::<_, Json<UserSettings>>(r#"SELECT CAST('{"theme":123}' AS JSON)"#)
                .fetch_one(&mut conn)
                .await
                .unwrap_err();
        let msg = err.to_string();
        assert!(msg.contains("expected string"), "unexpected error: {msg}");
    }
}
