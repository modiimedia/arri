//! Tests of one transport, or of no client at all

use std::sync::{
    atomic::{AtomicUsize, Ordering},
    Arc,
};

use arri_client::{
    futures::StreamExt,
    reqwest,
    serde_json::{self, json},
    ArriClientConfig, ArriClientContext, ArriClientContextOptions, CallOptions, ErrorCode,
    OutStreamOptions, WsDispatcher,
};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

use crate::common::*;
use crate::test_client::{ChatMessageParams, TestClient};

const ALLOWED_ORIGIN: &str = "https://allowed.arri.test";
const OTHER_ORIGIN: &str = "https://other.arri.test";

#[tokio::test]
async fn http_expired_logical_connections_are_replaced() {
    let client = client("http");
    let upload = || async {
        let call = client.tests.upload_chat_messages(CallOptions::new());
        call.send(chat_message("a")).await.unwrap();
        call.end().await.unwrap().count
    };
    assert_eq!(upload().await, 1);
    // the test server closes idle logical connections after 1000ms
    sleep_ms(1500).await;
    assert_eq!(upload().await, 1);
    client.close().await;
}

#[tokio::test]
async fn http_logical_connections_cannot_be_used_by_someone_else() {
    let http = reqwest::Client::new();
    let connect = http
        .post(format!("{}/rpcs/arri/connect", base_url()))
        .header("x-test-header", TEST_HEADER)
        .send()
        .await
        .unwrap();
    assert_eq!(connect.status().as_u16(), 200);
    let body: serde_json::Value = serde_json::from_slice(&connect.bytes().await.unwrap()).unwrap();
    let connection_id = body["connectionId"].as_str().unwrap().to_string();
    let call = |test_header: &'static str| {
        http.post(format!("{}/rpcs/tests/send-object", base_url()))
            .header("x-test-header", test_header)
            .header("arri-connection-id", &connection_id)
            .header("req-id", random_id())
            .header("content-type", "application/json")
            .body("{}")
            .send()
    };
    // the test server identifies requesters by x-test-header
    let res = call("someone-else").await.unwrap();
    assert_eq!(res.status().as_u16(), 404);
    let body: serde_json::Value = serde_json::from_slice(&res.bytes().await.unwrap()).unwrap();
    assert_eq!(body["code"], "NOT_FOUND");
    assert_eq!(body["type"], "UNKNOWN_CONNECTION");
    // the opener can still use it. The body is invalid, so it fails after the identity check
    assert_eq!(call(TEST_HEADER).await.unwrap().status().as_u16(), 400);
}

#[tokio::test]
async fn transports_can_be_chosen_per_call() {
    let client = TestClient::new(ArriClientConfig::new().base_url(base_url()).headers(headers()));
    let input = every_type_input();
    let (over_default, over_ws) = tokio::join!(
        client.tests.send_object(input.clone(), CallOptions::new()),
        client
            .tests
            .send_object(input.clone(), CallOptions::new().transport("ws")),
    );
    assert_eq!(over_default.unwrap(), input);
    assert_eq!(over_ws.unwrap(), input);
    // the server lists http first
    let info = client.tests.call_info(CallOptions::new()).await.unwrap();
    assert_eq!(info.transport, "http");
    let info = client
        .tests
        .call_info(CallOptions::new().transport("ws"))
        .await
        .unwrap();
    assert_eq!(info.transport, "ws");
    client.close().await;
}

#[tokio::test]
async fn unknown_transports_fail_with_unimplemented() {
    let client = client("http");
    let err = expect_code(
        client
            .tests
            .nested
            .empty_params_request(CallOptions::new().transport("carrier-pigeon"))
            .await,
        ErrorCode::Unimplemented,
    );
    assert!(err.message.contains("carrier-pigeon"), "{}", err.message);
}

#[test]
fn clients_that_cannot_use_any_transport_fail_when_created() {
    let context = |config: ArriClientConfig| {
        ArriClientContext::new(
            config,
            ArriClientContextOptions {
                client_version: None,
                transports: TestClient::transports(),
            },
        )
    };
    // a client-wide transport nobody can dispatch
    let Err(err) = context(config("carrier-pigeon")) else {
        panic!("expected an error");
    };
    assert!(err.message.contains("carrier-pigeon"), "{}", err.message);
    // clients without a base url can't use the built-in transports
    let Err(err) = context(ArriClientConfig::new()) else {
        panic!("expected an error");
    };
    assert!(err.message.contains("Set a base url"), "{}", err.message);
}

#[tokio::test]
async fn http_invalid_bodies_are_rejected_as_invalid_input() {
    let res = reqwest::Client::new()
        .post(format!("{}/rpcs/tests/send-object", base_url()))
        .header("x-test-header", TEST_HEADER)
        .header("content-type", "application/json")
        .send()
        .await
        .unwrap();
    assert_eq!(res.status().as_u16(), 400);
    let body: serde_json::Value = serde_json::from_slice(&res.bytes().await.unwrap()).unwrap();
    assert_eq!(body["code"], "INVALID_INPUT");
    assert!(body["message"].is_string());
}

// ---------------------------------------------------------------------------------------------
// browser origins
// ---------------------------------------------------------------------------------------------

async fn preflight(origin: &str) -> reqwest::Response {
    reqwest::Client::new()
        .request(
            reqwest::Method::OPTIONS,
            format!("{}/rpcs/tests/send-object", base_url()),
        )
        .header("origin", origin)
        .header("access-control-request-method", "POST")
        .header("access-control-request-headers", "content-type, x-test-header")
        .send()
        .await
        .unwrap()
}

fn header<'a>(res: &'a reqwest::Response, name: &str) -> Option<&'a str> {
    res.headers().get(name).and_then(|v| v.to_str().ok())
}

#[tokio::test]
async fn http_preflight_requests_from_allowed_origins_are_answered() {
    let res = preflight(ALLOWED_ORIGIN).await;
    assert_eq!(res.status().as_u16(), 204);
    assert_eq!(header(&res, "access-control-allow-origin"), Some(ALLOWED_ORIGIN));
    assert_eq!(header(&res, "access-control-allow-methods"), Some("POST"));
    assert!(header(&res, "access-control-allow-headers")
        .unwrap()
        .contains("x-test-header"));
}

#[tokio::test]
async fn http_calls_from_other_origins_are_rejected() {
    let res = preflight(OTHER_ORIGIN).await;
    assert_eq!(header(&res, "access-control-allow-origin"), None);
    // text/plain, so a browser would send it without a preflight
    let call = reqwest::Client::new()
        .post(format!("{}/rpcs/tests/send-object", base_url()))
        .header("x-test-header", TEST_HEADER)
        .header("origin", OTHER_ORIGIN)
        .header("content-type", "text/plain")
        .body("{}")
        .send()
        .await
        .unwrap();
    assert_eq!(call.status().as_u16(), 403);
    assert_eq!(header(&call, "access-control-allow-origin"), None);
    let body: serde_json::Value = serde_json::from_slice(&call.bytes().await.unwrap()).unwrap();
    assert_eq!(body["code"], "PERMISSION_DENIED");
}

#[tokio::test]
async fn http_calls_from_the_servers_own_origin_are_accepted() {
    let res = reqwest::Client::new()
        .post(format!("{}/rpcs/tests/nested/empty-params-request", base_url()))
        .header("x-test-header", TEST_HEADER)
        .header("origin", base_url())
        .send()
        .await
        .unwrap();
    assert_eq!(res.status().as_u16(), 200);
}

#[tokio::test]
async fn http_responses_to_allowed_origins_carry_cors_headers_errors_included() {
    let res = reqwest::Client::new()
        .post(format!("{}/rpcs/tests/send-object", base_url()))
        .header("origin", ALLOWED_ORIGIN)
        .body("{}")
        .send()
        .await
        .unwrap();
    // no x-test-header, so the middleware rejects it
    assert_eq!(res.status().as_u16(), 401);
    assert_eq!(header(&res, "access-control-allow-origin"), Some(ALLOWED_ORIGIN));
    let exposed = header(&res, "access-control-expose-headers").unwrap();
    assert!(exposed.contains("heartbeat-interval"), "{exposed}");
    assert!(exposed.contains("x-request-id"), "{exposed}");
}

/// Sends a raw upgrade request and returns the status it was answered with (101 when accepted)
async fn upgrade_status(origin: Option<&str>) -> u16 {
    let mut socket = tokio::net::TcpStream::connect(("127.0.0.1", port()))
        .await
        .unwrap();
    let origin = origin
        .map(|o| format!("origin: {o}\r\n"))
        .unwrap_or_default();
    let request = format!(
        "GET /rpcs/arri/ws HTTP/1.1\r\nhost: 127.0.0.1:{}\r\nconnection: Upgrade\r\nupgrade: websocket\r\nsec-websocket-version: 13\r\nsec-websocket-key: dGhlIHNhbXBsZSBub25jZQ==\r\nx-test-header: {TEST_HEADER}\r\n{origin}\r\n",
        port()
    );
    socket.write_all(request.as_bytes()).await.unwrap();
    let mut response = Vec::new();
    let mut buf = [0u8; 1024];
    while !response.windows(2).any(|w| w == b"\r\n") {
        let n = socket.read(&mut buf).await.unwrap();
        assert!(n > 0, "the server closed the connection without answering");
        response.extend_from_slice(&buf[..n]);
    }
    let status_line = String::from_utf8_lossy(&response);
    status_line
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap()
}

#[tokio::test]
async fn ws_only_allowed_origins_can_open_a_socket() {
    assert_eq!(upgrade_status(Some(ALLOWED_ORIGIN)).await, 101);
    assert_eq!(upgrade_status(Some(OTHER_ORIGIN)).await, 403);
    // the server's own origin
    assert_eq!(upgrade_status(Some(&base_url())).await, 101);
    // requests without an Origin don't come from browsers
    assert_eq!(upgrade_status(None).await, 101);
}

// ---------------------------------------------------------------------------------------------
// rejected WebSocket connections
// ---------------------------------------------------------------------------------------------

fn rejected_client(code: &str) -> TestClient {
    TestClient::new(config("ws").dispatcher(WsDispatcher::new().url(format!(
        "ws://127.0.0.1:{}/rpcs/arri/ws?reject-connection={code}",
        port()
    ))))
}

#[tokio::test]
async fn ws_rejected_connections_fail_calls_with_the_servers_error() {
    for (name, code) in [
        ("UNAUTHENTICATED", ErrorCode::Unauthenticated),
        ("PERMISSION_DENIED", ErrorCode::PermissionDenied),
    ] {
        let client = rejected_client(name);
        let err = expect_code(
            client
                .tests
                .nested
                .empty_params_request(CallOptions::new())
                .await,
            code,
        );
        assert_eq!(err.message, format!("connection rejected with {name}"));
        client.close().await;
    }
}

#[tokio::test]
async fn ws_output_streams_do_not_reconnect_after_a_rejection() {
    let client = rejected_client("UNAUTHENTICATED");
    let opens = Arc::new(AtomicUsize::new(0));
    let counted = opens.clone();
    let mut stream = client.tests.stream_messages(
        ChatMessageParams {
            channel_id: "1".to_string(),
        },
        OutStreamOptions::new().on_open(move || {
            counted.fetch_add(1, Ordering::SeqCst);
        }),
    );
    let err = stream.next().await.unwrap().unwrap_err();
    assert_eq!(err.code, ErrorCode::Unauthenticated);
    assert!(stream.next().await.is_none());
    assert_eq!(opens.load(Ordering::SeqCst), 0);
    client.close().await;
}

// ---------------------------------------------------------------------------------------------
// the app definition
// ---------------------------------------------------------------------------------------------

#[tokio::test]
async fn arri_describe_returns_the_app_definition() {
    let res = reqwest::Client::new()
        .post(format!("{}/rpcs/arri/describe", base_url()))
        .header("x-test-header", TEST_HEADER)
        .send()
        .await
        .unwrap();
    assert_eq!(res.status().as_u16(), 200);
    let def: serde_json::Value = serde_json::from_slice(&res.bytes().await.unwrap()).unwrap();
    assert_eq!(def["schemaVersion"], "0.1.0");
    assert_eq!(def["info"]["version"], "10");
    let every_kind = json!(["unary", "out_stream", "in_stream", "duplex_stream"]);
    assert_eq!(
        def["transports"],
        json!({
            "http": { "prefix": "/rpcs", "supportedKinds": every_kind },
            "ws": { "path": "/rpcs/arri/ws", "supportedKinds": every_kind },
        })
    );
    assert_eq!(
        def["procedures"]["tests.sendObject"]["httpPath"],
        "/rpcs/tests/send-object"
    );
    // the generated client carries the same transports, in the same order
    let transports = TestClient::transports();
    assert_eq!(transports.names().collect::<Vec<_>>(), vec!["http", "ws"]);
    let generated: serde_json::Map<String, serde_json::Value> = transports
        .iter()
        .map(|(name, entry)| {
            (
                name.to_string(),
                serde_json::Value::Object(entry.settings.clone()),
            )
        })
        .collect();
    assert_eq!(def["transports"], serde_json::Value::Object(generated));
    assert!(def["definitions"]["ManuallyAddedModel"].is_object());
}
