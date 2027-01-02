//! Helpers shared by the integration tests. They run against the test server on
//! `127.0.0.1:2020`, or the port in `ARRI_TEST_PORT`.

use std::time::{Duration, Instant};

use arri_client::{
    chrono::{DateTime, FixedOffset, Utc},
    ArriClientConfig, ArriClientError, CallOptions, ErrorCode, Headers,
};
use rand::Rng;

use crate::test_client::{
    self, ChatMessage, GetCallStatusParams, GetCallStatusResponseStatus, ObjectWithEveryType,
    ObjectWithEveryTypeNestedArrayElementElement, ObjectWithEveryTypeNestedObject,
    ObjectWithEveryTypeNestedObjectData, ObjectWithEveryTypeNestedObjectDataData,
    ObjectWithEveryTypeObject, TestClient,
};
use crate::test_client_prefixed::TestClientPrefixed;

pub const TARGET_MS: i64 = 978328800000;
pub const TEST_HEADER: &str = "test";

pub fn port() -> u16 {
    std::env::var("ARRI_TEST_PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(2020)
}

pub fn base_url() -> String {
    format!("http://127.0.0.1:{}", port())
}

pub fn headers() -> Headers {
    Headers::from_pairs([("x-test-header", TEST_HEADER)]).unwrap()
}

pub fn config(transport: &str) -> ArriClientConfig {
    ArriClientConfig::new()
        .base_url(base_url())
        .headers(headers())
        .transport(transport)
}

pub fn client(transport: &str) -> TestClient {
    TestClient::new(config(transport))
}

pub fn prefixed_client(transport: &str) -> TestClientPrefixed {
    TestClientPrefixed::new(config(transport))
}

pub fn target_date() -> DateTime<FixedOffset> {
    DateTime::<Utc>::from_timestamp_millis(TARGET_MS)
        .unwrap()
        .fixed_offset()
}

pub fn random_id() -> String {
    let mut rng = rand::thread_rng();
    format!("{:016x}{:016x}", rng.gen::<u64>(), rng.gen::<u64>())
}

pub fn chat_message(text: &str) -> ChatMessage {
    ChatMessage::Text {
        id: random_id(),
        channel_id: "1".to_string(),
        user_id: random_id(),
        date: target_date(),
        text: text.to_string(),
    }
}

pub fn every_type_input() -> ObjectWithEveryType {
    let mut record = std::collections::BTreeMap::<String, u64>::new();
    record.insert("A".to_string(), 1);
    record.insert("B".to_string(), 0);
    record.insert("\"C\"\t".to_string(), 4);
    ObjectWithEveryType {
        any: arri_client::serde_json::json!({ "blah": "blah", "blah2": "blah2", "blah3": true }),
        boolean: true,
        string: "hello world".to_string(),
        timestamp: target_date(),
        float32: 0.0,
        float64: 0.0,
        int8: 0,
        uint8: 0,
        int16: 0,
        uint16: 0,
        int32: 0,
        uint32: 0,
        int64: 0,
        uint64: 0,
        enumerator: test_client::ObjectWithEveryTypeEnumerator::B,
        array: vec![true, false, false],
        object: ObjectWithEveryTypeObject {
            string: "".to_string(),
            boolean: false,
            timestamp: target_date(),
        },
        record,
        union_external: test_client::ObjectWithEveryTypeUnionExternal::Array(vec![
            "foo".to_string(),
            "bar".to_string(),
            "baz".to_string(),
        ]),
        union_internal: test_client::ObjectWithEveryTypeUnionInternal::Circle { radius: 15.5 },
        union_adjacent: test_client::ObjectWithEveryTypeUnionAdjacent::Boolean(true),
        nested_object: ObjectWithEveryTypeNestedObject {
            id: "".to_string(),
            timestamp: target_date(),
            data: ObjectWithEveryTypeNestedObjectData {
                id: "".to_string(),
                timestamp: target_date(),
                data: ObjectWithEveryTypeNestedObjectDataData {
                    id: "".to_string(),
                    timestamp: target_date(),
                },
            },
        },
        nested_array: vec![vec![
            ObjectWithEveryTypeNestedArrayElementElement {
                id: "".to_string(),
                timestamp: target_date(),
            },
            ObjectWithEveryTypeNestedArrayElementElement {
                id: "".to_string(),
                timestamp: target_date(),
            },
        ]],
    }
}

/// Fails the test unless `result` is an error with `code`
#[track_caller]
pub fn expect_code<T: std::fmt::Debug>(
    result: Result<T, ArriClientError>,
    code: ErrorCode,
) -> ArriClientError {
    match result {
        Ok(value) => panic!("expected a {code} error, got Ok({value:?})"),
        Err(err) => {
            assert_eq!(err.code, code, "unexpected error: {err:?}");
            err
        }
    }
}

/// Headers that let the server track a call's handler (see `tests.getCallStatus`)
pub fn tracked() -> (String, Headers) {
    let tracking_id = random_id();
    let mut headers = Headers::new();
    headers.set("x-tracking-id", &tracking_id).unwrap();
    (tracking_id, headers)
}

/// Polls the server until a tracked call's handler reaches `expected`
pub async fn wait_for_call_status(
    client: &TestClient,
    tracking_id: &str,
    expected: GetCallStatusResponseStatus,
) {
    let deadline = Instant::now() + Duration::from_secs(2);
    let mut status = GetCallStatusResponseStatus::Unknown;
    while Instant::now() < deadline {
        status = client
            .tests
            .get_call_status(
                GetCallStatusParams {
                    tracking_id: tracking_id.to_string(),
                },
                CallOptions::new(),
            )
            .await
            .unwrap()
            .status;
        if status == expected {
            return;
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(status, expected, "call {tracking_id}");
}

pub async fn sleep_ms(ms: u64) {
    tokio::time::sleep(Duration::from_millis(ms)).await;
}

/// Runs each `async fn name(transport: &str)` as two tests, `name::http` and `name::ws`
#[macro_export]
macro_rules! over_each_transport {
    ($($name:ident),* $(,)?) => {
        $(
            mod $name {
                #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
                async fn http() {
                    super::$name("http").await
                }
                #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
                async fn ws() {
                    super::$name("ws").await
                }
            }
        )*
    };
}
