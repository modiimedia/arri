#![deny(warnings)]

#[cfg(all(feature = "sqlx-sqlite", feature = "derive"))]
mod sqlite_integration {
    use std::collections::BTreeMap;

    use arri::{Arri, Null, Nullable, Present, Timestamp, Value, sqlx::Json};
    use sqlx::{FromRow, SqlitePool};

    #[derive(Arri, Debug, PartialEq)]
    #[arri(rename_all = "camelCase")]
    struct UserSettings {
        theme: String,
        max_items: i64,
        nickname: Nullable<String>,
        note: Option<String>,
        tags: Vec<String>,
        limits: BTreeMap<String, u64>,
        role: Role,
        shape: Shape,
    }

    #[derive(Arri, Debug, PartialEq)]
    #[arri(rename_all = "SCREAMING_SNAKE_CASE")]
    enum Role {
        Admin,
        Member,
    }

    #[derive(Arri, Debug, PartialEq)]
    #[arri(tag_key = "kind", rename_all = "camelCase")]
    enum Shape {
        Circle { radius: f64 },
        Empty,
    }

    #[derive(FromRow, Debug, PartialEq)]
    struct UserRow {
        id: i64,
        bio: Nullable<String>,
        settings: Json<UserSettings>,
        optional_settings: Nullable<Json<UserSettings>>,
        extra: Value,
        nullable_extra: Nullable<Value>,
        created_at: Timestamp,
        deleted_at: Nullable<Timestamp>,
    }

    #[tokio::test]
    async fn sqlite_round_trip_with_from_row() {
        let pool = SqlitePool::connect("sqlite::memory:").await.unwrap();
        sqlx::query(
            r#"
            CREATE TABLE users (
                id INTEGER PRIMARY KEY,
                bio TEXT,
                settings TEXT NOT NULL,
                optional_settings TEXT,
                extra TEXT NOT NULL,
                nullable_extra TEXT,
                created_at DATETIME NOT NULL,
                deleted_at DATETIME
            )
            "#,
        )
        .execute(&pool)
        .await
        .unwrap();

        let mut limits = BTreeMap::new();
        limits.insert("requests".to_string(), u64::MAX);
        let settings = UserSettings {
            theme: "dark".into(),
            max_items: i64::MIN,
            nickname: Null,
            note: Some("hello".into()),
            tags: vec!["rust".into(), "arri".into()],
            limits,
            role: Role::Admin,
            shape: Shape::Circle { radius: 2.5 },
        };
        let extra = Value::Object(vec![
            ("ok".into(), Value::Bool(true)),
            (
                "items".into(),
                Value::List(vec![Value::from(1), Value::Null]),
            ),
        ]);
        let created_at = Timestamp::parse("2024-02-29T12:30:45.123456Z").unwrap();

        // Row 1: nullable fields are Null, extra is an object
        sqlx::query(
            r#"
            INSERT INTO users (id, bio, settings, optional_settings, extra, nullable_extra, created_at, deleted_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            "#,
        )
        .bind(1i64)
        .bind(Nullable::<String>::Null)
        .bind(Json(&settings))
        .bind(Nullable::<Json<&UserSettings>>::Null)
        .bind(&extra)
        .bind(Nullable::<Value>::Null)
        .bind(created_at)
        .bind(Nullable::<Timestamp>::Null)
        .execute(&pool)
        .await
        .unwrap();

        let row: UserRow = sqlx::query_as("SELECT * FROM users WHERE id = 1")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(row.id, 1);
        assert_eq!(row.bio, Null);
        assert_eq!(*row.settings, settings);
        assert_eq!(row.optional_settings, Null);
        assert_eq!(row.extra, extra);
        assert_eq!(row.nullable_extra, Null);
        assert_eq!(row.created_at, created_at);
        assert_eq!(row.deleted_at, Null);

        // Verify stored JSON matches Arri wire format (i64/u64 as strings)
        let raw_json: String = sqlx::query_scalar("SELECT settings FROM users WHERE id = 1")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert!(raw_json.contains(r#""maxItems":"-9223372036854775808""#));
        assert!(raw_json.contains(r#""requests":"18446744073709551615""#));

        // Row 2: nullable fields are Present, and Value::Null is JSON null (not SQL NULL)
        let deleted_at = Timestamp::parse("2025-01-01T00:00:00Z").unwrap();
        sqlx::query(
            r#"
            INSERT INTO users (id, bio, settings, optional_settings, extra, nullable_extra, created_at, deleted_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            "#,
        )
        .bind(2i64)
        .bind(Present("systems engineer"))
        .bind(Json(&settings))
        .bind(Present(Json(&settings)))
        .bind(Value::Null)
        .bind(Present(Value::Null))
        .bind(created_at)
        .bind(Present(deleted_at))
        .execute(&pool)
        .await
        .unwrap();

        let row2: UserRow = sqlx::query_as("SELECT * FROM users WHERE id = 2")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(row2.bio, Present("systems engineer".to_string()));
        assert_eq!(
            row2.optional_settings.as_ref().map(|j| &**j),
            Present(&settings)
        );
        assert_eq!(row2.extra, Value::Null);
        assert_eq!(row2.nullable_extra, Present(Value::Null));
        assert_eq!(row2.deleted_at, Present(deleted_at));
    }

    #[tokio::test]
    async fn sqlite_timestamp_text_int_and_julian_day() {
        let pool = SqlitePool::connect("sqlite::memory:").await.unwrap();

        // SQLite CURRENT_TIMESTAMP / naive DATETIME string
        let ts: Timestamp = sqlx::query_scalar("SELECT '2001-01-01 16:00:00'")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(ts, Timestamp::parse("2001-01-01T16:00:00Z").unwrap());

        // Unix seconds as INTEGER
        let ts_int: Timestamp = sqlx::query_scalar("SELECT 978364800")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(ts_int, ts);

        // Julian day as REAL (julianday('2001-01-01 16:00:00'))
        let ts_real: Timestamp = sqlx::query_scalar("SELECT julianday('2001-01-01 16:00:00')")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(ts_real.unix_seconds(), ts.unix_seconds());
    }

    #[tokio::test]
    async fn sqlite_timestamp_ordering_and_range_queries() {
        let pool = SqlitePool::connect("sqlite::memory:").await.unwrap();
        sqlx::query(
            r#"
            CREATE TABLE events (
                id INTEGER PRIMARY KEY,
                at DATETIME NOT NULL
            )
            "#,
        )
        .execute(&pool)
        .await
        .unwrap();

        // Mix non-UTC offsets and varying fractional-second precisions out of chronological order
        let samples = [
            (1i64, "2001-01-01T08:00:00-08:00"),   // 16:00:00.000000000Z
            (2, "2001-01-01T10:00:00Z"),           // 10:00:00.000000000Z
            (3, "2001-01-01T16:00:00.000001Z"),    // 16:00:00.000001000Z
            (4, "2001-01-01T16:00:00.001Z"),       // 16:00:00.001000000Z
            (5, "2001-01-01T16:00:00.000000001Z"), // 16:00:00.000000001Z
            (6, "2001-01-01T21:30:00+05:30"),      // 16:00:00.000000000Z (same instant as id=1)
        ];

        for (id, raw) in samples {
            let ts = Timestamp::parse(raw).unwrap();
            sqlx::query("INSERT INTO events (id, at) VALUES (?, ?)")
                .bind(id)
                .bind(ts)
                .execute(&pool)
                .await
                .unwrap();
        }

        // ORDER BY must match chronological order (with id tie-breaker for equal instants)
        let ordered_ids: Vec<i64> =
            sqlx::query_scalar("SELECT id FROM events ORDER BY at ASC, id ASC")
                .fetch_all(&pool)
                .await
                .unwrap();
        assert_eq!(ordered_ids, vec![2, 1, 6, 5, 3, 4]);

        // Range query using non-UTC bound must match UTC-normalized rows
        let lower = Timestamp::parse("2001-01-01T08:00:00-08:00").unwrap();
        let upper = Timestamp::parse("2001-01-01T16:00:00.001Z").unwrap();
        let in_range: Vec<i64> = sqlx::query_scalar(
            "SELECT id FROM events WHERE at >= ? AND at < ? ORDER BY at ASC, id ASC",
        )
        .bind(lower)
        .bind(upper)
        .fetch_all(&pool)
        .await
        .unwrap();
        assert_eq!(in_range, vec![1, 6, 5, 3]);

        // Stored format is accepted by SQLite's built-in datetime/unixepoch functions
        let epoch: i64 = sqlx::query_scalar("SELECT unixepoch(at) FROM events WHERE id = 1")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(epoch, 978_364_800);
    }

    #[tokio::test]
    async fn sqlite_json_column_with_numeric_affinity() {
        let pool = SqlitePool::connect("sqlite::memory:").await.unwrap();
        // `JSON` isn't a SQLite type, so this column gets NUMERIC affinity and stores bare JSON
        // numbers as INTEGER / REAL instead of TEXT.
        sqlx::query("CREATE TABLE docs (id INTEGER PRIMARY KEY, data JSON NOT NULL)")
            .execute(&pool)
            .await
            .unwrap();

        let insert = |id: i64| sqlx::query("INSERT INTO docs (id, data) VALUES (?, ?)").bind(id);
        insert(1).bind(Json(1.5f64)).execute(&pool).await.unwrap();
        insert(2).bind(Json(42i32)).execute(&pool).await.unwrap();
        insert(3)
            .bind(Json(0.1f64 + 0.2f64))
            .execute(&pool)
            .await
            .unwrap();
        insert(4)
            .bind(Value::Number(arri::Number::Float(-2.5e-8)))
            .execute(&pool)
            .await
            .unwrap();
        insert(5)
            .bind(Value::Number(arri::Number::Int(-7)))
            .execute(&pool)
            .await
            .unwrap();
        insert(6)
            .bind(Json(String::from("12")))
            .execute(&pool)
            .await
            .unwrap();

        let storage: Vec<String> = sqlx::query_scalar("SELECT typeof(data) FROM docs ORDER BY id")
            .fetch_all(&pool)
            .await
            .unwrap();
        assert_eq!(
            storage,
            ["real", "integer", "real", "real", "integer", "text"]
        );

        async fn get<T: arri::Decode + Send + Unpin>(pool: &SqlitePool, id: i64) -> T {
            sqlx::query_scalar::<_, Json<T>>("SELECT data FROM docs WHERE id = ?")
                .bind(id)
                .fetch_one(pool)
                .await
                .unwrap()
                .into_inner()
        }
        assert_eq!(get::<f64>(&pool, 1).await, 1.5);
        assert_eq!(get::<i32>(&pool, 2).await, 42);
        assert_eq!(get::<f64>(&pool, 3).await, 0.1 + 0.2);
        assert_eq!(get::<f64>(&pool, 4).await, -2.5e-8);
        assert_eq!(get::<String>(&pool, 6).await, "12");

        let value: Value = sqlx::query_scalar("SELECT data FROM docs WHERE id = 4")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(value.as_number().map(|n| n.as_f64()), Some(-2.5e-8));
        let value: Nullable<Value> = sqlx::query_scalar("SELECT data FROM docs WHERE id = 5")
            .fetch_one(&pool)
            .await
            .unwrap();
        assert_eq!(value, Present(Value::Number(arri::Number::Int(-7))));
    }

    #[tokio::test]
    async fn sqlite_decode_errors_propagate_arri_errors() {
        let pool = SqlitePool::connect("sqlite::memory:").await.unwrap();
        let err = sqlx::query_scalar::<_, Json<UserSettings>>("SELECT '{\"theme\":123}'")
            .fetch_one(&pool)
            .await
            .unwrap_err();
        let msg = err.to_string();
        assert!(msg.contains("expected string"), "unexpected error: {msg}");
    }
}
