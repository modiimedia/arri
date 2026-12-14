//! PostgreSQL integration tests for arri's `sqlx` support.
//!
//! These need a running database, so they're `#[ignore]`d during `cargo test`. Run them with
//! `pnpm db-tests` from the repo root, or start the databases with `pnpm db-tests:up` and then run
//! `pnpm nx db-test rust-core`. Set `ARRI_TEST_POSTGRES_URL` to test against another database.
#![deny(warnings)]

#[cfg(all(feature = "sqlx-postgres", feature = "derive"))]
mod sqlx_common;

#[cfg(all(feature = "sqlx-postgres", feature = "derive"))]
mod postgres_integration {
    use arri::{Null, Nullable, Present, Timestamp, Value, sqlx::Json};
    use sqlx::{AssertSqlSafe, Connection, FromRow, PgConnection, Row};

    use crate::sqlx_common::{
        Shape, TIMESTAMPS, UserSettings, connect_error, database_url, sample_extra,
        sample_settings, ts,
    };

    async fn connect() -> PgConnection {
        let url = database_url(
            "ARRI_TEST_POSTGRES_URL",
            "postgres://arri:arri@127.0.0.1:55432/arri?sslmode=disable",
        );
        PgConnection::connect(&url)
            .await
            .unwrap_or_else(|err| panic!("{}", connect_error("PostgreSQL", &url, err)))
    }

    #[derive(FromRow, Debug)]
    struct UserRow {
        id: i64,
        bio: Nullable<String>,
        settings: Json<UserSettings>,
        settings_json: Json<UserSettings>,
        optional_settings: Nullable<Json<UserSettings>>,
        extra: Value,
        nullable_extra: Nullable<Value>,
        created_at: Timestamp,
        deleted_at: Nullable<Timestamp>,
    }

    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn round_trip_with_from_row() {
        let mut conn = connect().await;
        sqlx::query(
            r#"
            CREATE TEMPORARY TABLE users (
                id BIGINT PRIMARY KEY,
                bio TEXT,
                settings JSONB NOT NULL,
                settings_json JSON NOT NULL,
                optional_settings JSONB,
                extra JSONB NOT NULL,
                nullable_extra JSONB,
                created_at TIMESTAMPTZ NOT NULL,
                deleted_at TIMESTAMPTZ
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
        let insert = "INSERT INTO users VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)";

        // Row 1: nullable fields are Null, extra is an object
        sqlx::query(insert)
            .bind(1i64)
            .bind(Nullable::<String>::Null)
            .bind(Json(&settings))
            .bind(Json(&settings))
            .bind(Nullable::<Json<&UserSettings>>::Null)
            .bind(&extra)
            .bind(Nullable::<Value>::Null)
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
            .bind(Present(Json(&settings)))
            .bind(Value::Null)
            .bind(Present(Value::Null))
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
        assert_eq!(*row1.settings_json, settings);
        assert_eq!(row1.optional_settings, Null);
        assert_eq!(row1.extra, extra);
        assert_eq!(row1.nullable_extra, Null);
        assert_eq!(row1.created_at, created_at);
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
        // vs. SQL NULL)
        let checks: Vec<(String, String, String, bool)> = sqlx::query_as(
            r#"
            SELECT
                settings->>'maxItems',
                settings_json->'limits'->>'requests',
                jsonb_typeof(extra),
                nullable_extra IS NULL
            FROM users ORDER BY id
            "#,
        )
        .fetch_all(&mut conn)
        .await
        .unwrap();
        let min = "-9223372036854775808".to_string();
        let max = "18446744073709551615".to_string();
        assert_eq!(
            checks,
            [
                (min.clone(), max.clone(), "object".into(), true),
                (min, max, "null".into(), false),
            ]
        );
    }

    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn json_and_value_arrays() {
        let mut conn = connect().await;
        sqlx::query(
            r#"
            CREATE TEMPORARY TABLE docs (
                jsonb_docs JSONB[] NOT NULL,
                json_docs JSON[] NOT NULL,
                vals JSONB[] NOT NULL,
                nullable_vals JSONB[] NOT NULL
            )
            "#,
        )
        .execute(&mut conn)
        .await
        .unwrap();

        let shapes = vec![Json(Shape::Circle { radius: 1.5 }), Json(Shape::Empty)];
        let vals = vec![Value::from(1), Value::Null, Value::String("a".into())];
        let nullable_vals = vec![Present(Value::Bool(true)), Null];

        sqlx::query("INSERT INTO docs VALUES ($1, $2, $3, $4)")
            .bind(&shapes)
            .bind(&shapes)
            .bind(&vals)
            .bind(&nullable_vals)
            .execute(&mut conn)
            .await
            .unwrap();

        type Docs = (
            Vec<Json<Shape>>,
            Vec<Json<Shape>>,
            Vec<Value>,
            Vec<Nullable<Value>>,
        );
        let (jsonb_docs, json_docs, vals_back, nullable_back): Docs =
            sqlx::query_as("SELECT * FROM docs")
                .fetch_one(&mut conn)
                .await
                .unwrap();
        assert_eq!(jsonb_docs, shapes);
        assert_eq!(json_docs, shapes);
        assert_eq!(vals_back, vals);
        assert_eq!(nullable_back, nullable_vals);

        let (kind, second_is_sql_null, second_val_type): (String, bool, String) =
            sqlx::query_as(
                "SELECT jsonb_docs[1]->>'kind', nullable_vals[2] IS NULL, jsonb_typeof(vals[2]) FROM docs",
            )
            .fetch_one(&mut conn)
            .await
            .unwrap();
        assert_eq!(kind, "circle");
        assert!(second_is_sql_null);
        assert_eq!(second_val_type, "null");
    }

    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn json_in_domain_over_jsonb() {
        let mut conn = connect().await;
        sqlx::raw_sql(
            r#"
            CREATE DOMAIN pg_temp.settings_doc AS JSONB CHECK (jsonb_typeof(VALUE) = 'object');
            CREATE TEMPORARY TABLE domain_docs (doc pg_temp.settings_doc NOT NULL);
            "#,
        )
        .execute(&mut conn)
        .await
        .unwrap();

        let settings = sample_settings();
        sqlx::query("INSERT INTO domain_docs VALUES ($1)")
            .bind(Json(&settings))
            .execute(&mut conn)
            .await
            .unwrap();
        let back: Json<UserSettings> = sqlx::query_scalar("SELECT doc FROM domain_docs")
            .fetch_one(&mut conn)
            .await
            .unwrap();
        assert_eq!(*back, settings);
    }

    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn timestamp_encoding_matches_server() {
        let mut conn = connect().await;

        for input in TIMESTAMPS {
            let expected = ts(input);
            // `$1` is arri's binary encoding; `$2` is the server parsing the RFC 3339 text itself
            let (equal, decoded): (bool, Timestamp) =
                sqlx::query_as("SELECT $1 = $2::timestamptz, $2::timestamptz")
                    .bind(expected)
                    .bind(*input)
                    .fetch_one(&mut conn)
                    .await
                    .unwrap();
            assert!(equal, "server disagrees with the encoding of {input}");
            assert_eq!(decoded, expected, "{input}");
        }

        // Postgres stores microseconds, so nanoseconds are truncated
        let equal: bool =
            sqlx::query_scalar("SELECT $1 = '2001-01-01 00:00:00.123456+00'::timestamptz")
                .bind(ts("2001-01-01T00:00:00.123456789Z"))
                .fetch_one(&mut conn)
                .await
                .unwrap();
        assert!(equal);

        // The edges of arri's range (year 0 is 1 BC in Postgres)
        for (input, literal) in [
            ("0000-01-01T00:00:00Z", "0001-01-01 00:00:00+00 BC"),
            (
                "9999-12-31T23:59:59.999999Z",
                "9999-12-31 23:59:59.999999+00",
            ),
        ] {
            let expected = ts(input);
            let (equal, decoded): (bool, Timestamp) =
                sqlx::query_as("SELECT $1 = $2::timestamptz, $1")
                    .bind(expected)
                    .bind(literal)
                    .fetch_one(&mut conn)
                    .await
                    .unwrap();
            assert!(equal, "server disagrees with the encoding of {input}");
            assert_eq!(decoded, expected, "{input}");
        }

        // Values Postgres can store but arri can't represent are decode errors, not panics
        for literal in ["infinity", "-infinity", "10000-01-01 00:00:00+00"] {
            let result = sqlx::query_scalar::<_, Timestamp>("SELECT $1::timestamptz")
                .bind(literal)
                .fetch_one(&mut conn)
                .await;
            assert!(result.is_err(), "{literal} should fail to decode");
        }
    }

    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn timestamp_arrays_and_nullable() {
        let mut conn = connect().await;

        let all: Vec<Timestamp> = TIMESTAMPS.iter().map(|s| ts(s)).collect();
        let (back, len): (Vec<Timestamp>, i32) =
            sqlx::query_as("SELECT $1::timestamptz[], array_length($1::timestamptz[], 1)")
                .bind(&all)
                .fetch_one(&mut conn)
                .await
                .unwrap();
        assert_eq!(back, all);
        assert_eq!(len as usize, all.len());

        let nullable = vec![Present(all[0]), Null, Present(all[1])];
        let back: Vec<Nullable<Timestamp>> = sqlx::query_scalar("SELECT $1")
            .bind(&nullable)
            .fetch_one(&mut conn)
            .await
            .unwrap();
        assert_eq!(back, nullable);

        let null: Nullable<Timestamp> = sqlx::query_scalar("SELECT NULL::timestamptz")
            .fetch_one(&mut conn)
            .await
            .unwrap();
        assert_eq!(null, Null);
    }

    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn timestamp_without_time_zone_is_rejected() {
        let mut conn = connect().await;
        let err = sqlx::query_scalar::<_, Timestamp>("SELECT '2001-01-01 00:00:00'::timestamp")
            .fetch_one(&mut conn)
            .await
            .unwrap_err();
        assert!(
            err.to_string().contains("mismatched types"),
            "unexpected error: {err}"
        );

        // The documented workaround: cast to timestamptz in the query
        let cast: Timestamp =
            sqlx::query_scalar("SELECT '2001-01-01 00:00:00'::timestamp AT TIME ZONE 'UTC'")
                .fetch_one(&mut conn)
                .await
                .unwrap();
        assert_eq!(cast, ts("2001-01-01T00:00:00Z"));
    }

    /// `raw_sql` uses the simple query protocol, so every value comes back in text format.
    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn text_protocol_decoding() {
        let mut conn = connect().await;
        let settings = sample_settings();
        let settings_json = arri::json::to_string(&settings).unwrap();

        // Historical local mean time offsets have seconds (e.g. `+05:21:10`; the exact value depends
        // on the server's tz database)
        sqlx::raw_sql("SET TIME ZONE 'Asia/Kolkata'")
            .execute(&mut conn)
            .await
            .unwrap();
        // The text protocol has no bind parameters, so the JSON is inlined. It's arri's own output
        // for `sample_settings()`, which has no single quotes.
        assert!(!settings_json.contains('\''));
        let row = sqlx::raw_sql(AssertSqlSafe(format!(
            r#"
            SELECT
                '1900-01-01 00:00:00+00'::timestamptz AS lmt,
                '1900-01-01 00:00:00+00'::timestamptz::text AS lmt_text,
                '2001-01-01 16:00:00.5+00'::timestamptz AS ist,
                '{settings_json}'::jsonb AS jsonb_doc,
                '{settings_json}'::json AS json_doc,
                '[1, null, "a"]'::jsonb AS value_doc,
                NULL::jsonb AS null_doc,
                'null'::jsonb AS json_null_doc
            "#
        )))
        .fetch_one(&mut conn)
        .await
        .unwrap();

        let lmt_text: String = row.get("lmt_text");
        let offset = &lmt_text[lmt_text.len() - 9..];
        assert!(
            offset.starts_with(['+', '-']) && offset.matches(':').count() == 2,
            "expected an offset with seconds (+/-HH:MM:SS), got {lmt_text:?}"
        );
        let lmt: Timestamp = row.get("lmt");
        assert_eq!(lmt, ts("1900-01-01T00:00:00Z"));
        let ist: Timestamp = row.get("ist");
        assert_eq!(ist, ts("2001-01-01T16:00:00.5Z"));
        assert_eq!(ist.offset_minutes(), 330);

        assert_eq!(*row.get::<Json<UserSettings>, _>("jsonb_doc"), settings);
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

        // Whole-hour offsets are sent as `-05` (no minutes)
        sqlx::raw_sql("SET TIME ZONE 'America/New_York'")
            .execute(&mut conn)
            .await
            .unwrap();
        let row = sqlx::raw_sql(
            "SELECT '2001-01-01 16:00:00+00'::timestamptz AS ts, '2001-01-01 16:00:00+00'::timestamptz::text AS ts_text",
        )
        .fetch_one(&mut conn)
        .await
        .unwrap();
        assert_eq!(row.get::<String, _>("ts_text"), "2001-01-01 11:00:00-05");
        let est: Timestamp = row.get("ts");
        assert_eq!(est, ts("2001-01-01T16:00:00Z"));
        assert_eq!(est.offset_minutes(), -300);
    }

    #[tokio::test]
    #[ignore = "requires PostgreSQL: run `pnpm db-tests`"]
    async fn decode_errors_propagate_arri_errors() {
        let mut conn = connect().await;
        let err = sqlx::query_scalar::<_, Json<UserSettings>>(r#"SELECT '{"theme":123}'::jsonb"#)
            .fetch_one(&mut conn)
            .await
            .unwrap_err();
        let msg = err.to_string();
        assert!(msg.contains("expected string"), "unexpected error: {msg}");
    }
}
