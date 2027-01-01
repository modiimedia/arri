//! Unary calls: errors, cancellation, timeouts, headers and concurrency

use std::{
    collections::HashSet,
    sync::{Arc, Mutex},
    time::Duration,
};

use arri_client::{
    futures::{future::join_all, StreamExt},
    serde_json::json,
    ArriClientConfig, ArriClientError, CallOptions, DuplexStreamOptions, ErrorCode, Headers,
    OutStreamOptions,
};

use crate::common::*;
use crate::test_client::{
    DefaultPayload, EchoUntilCancelledItem, GetCallStatusResponseStatus as Status,
    ObjectWithEveryType, SendErrorParams, TestClient, UploadUntilCancelledItem,
    UploadUntilCancelledResponse,
};

crate::over_each_transport!(
    rpcs_with_no_input,
    rpcs_with_no_output,
    deprecated_rpcs,
    server_errors_keep_their_code_message_and_data,
    invalid_error_codes_are_rejected_as_invalid_input,
    missing_auth_header_fails_in_middleware_and_fires_on_error,
    dropping_a_unary_call_cancels_it,
    finished_handlers_are_reported_as_completed,
    dropping_an_output_stream_stops_its_handler,
    cancel_stops_an_input_stream_handler,
    cancel_stops_a_duplex_stream_handler,
    closing_the_client_stops_every_handler,
    unary_timeouts_fail_with_timeout_and_stop_on_the_server,
    call_timeouts_override_the_clients,
    input_streams_time_out_if_their_result_has_not_arrived,
    many_calls_of_every_kind_at_once,
    calls_share_the_connection_the_transport_defines,
    custom_headers_client_version_and_transport_reach_the_server,
    call_headers_override_client_headers,
    headers_can_come_from_an_async_function,
    call_headers_are_merged_over_client_headers,
);

async fn rpcs_with_no_input(transport: &str) {
    let client = client(transport);
    let result = client
        .tests
        .nested
        .empty_params_request(CallOptions::new())
        .await
        .unwrap();
    assert_eq!(result.message, "ok");
}

async fn rpcs_with_no_output(transport: &str) {
    let client = client(transport);
    let result: () = client
        .tests
        .nested
        .empty_response_request(
            DefaultPayload {
                message: "ok".to_string(),
            },
            CallOptions::new(),
        )
        .await
        .unwrap();
    assert_eq!(result, ());
}

async fn deprecated_rpcs(transport: &str) {
    let client = client(transport);
    #[allow(deprecated)]
    client
        .tests
        .deprecated_rpc(
            crate::test_client::DeprecatedRpcParams {
                deprecated_field: "hello world".to_string(),
            },
            CallOptions::new(),
        )
        .await
        .unwrap();
}

// ---------------------------------------------------------------------------------------------
// errors
// ---------------------------------------------------------------------------------------------

async fn server_errors_keep_their_code_message_and_data(transport: &str) {
    let client = client(transport);
    let err = expect_code(
        client
            .tests
            .send_error(
                SendErrorParams {
                    code: "NOT_FOUND".to_string(),
                    message: "Book not found".to_string(),
                    data: Some(json!({ "bookId": "1" })),
                },
                CallOptions::new(),
            )
            .await,
        ErrorCode::NotFound,
    );
    assert_eq!(err.message, "Book not found");
    assert_eq!(err.data, Some(json!({ "bookId": "1" })));
    if transport == "http" {
        assert_eq!(err.http_status, Some(404));
    }
}

async fn invalid_error_codes_are_rejected_as_invalid_input(transport: &str) {
    let client = client(transport);
    let err = expect_code(
        client
            .tests
            .send_error(
                SendErrorParams {
                    code: "MY_CUSTOM_ERROR".to_string(),
                    message: "custom".to_string(),
                    data: None,
                },
                CallOptions::new(),
            )
            .await,
        ErrorCode::InvalidInput,
    );
    assert_eq!(err.message, "MY_CUSTOM_ERROR is not a valid error code");
}

async fn missing_auth_header_fails_in_middleware_and_fires_on_error(transport: &str) {
    let errors: Arc<Mutex<Vec<ArriClientError>>> = Default::default();
    let recorded = errors.clone();
    let client = TestClient::new(
        ArriClientConfig::new()
            .base_url(base_url())
            .transport(transport)
            .on_error(move |err| recorded.lock().unwrap().push(err.clone())),
    );
    expect_code(
        client
            .tests
            .send_object(every_type_input(), CallOptions::new())
            .await,
        ErrorCode::Unauthenticated,
    );
    client.close().await;
    let errors = errors.lock().unwrap();
    assert_eq!(errors.len(), 1);
    assert_eq!(errors[0].code, ErrorCode::Unauthenticated);
}

// ---------------------------------------------------------------------------------------------
// cancellation reaches the server
// ---------------------------------------------------------------------------------------------

async fn dropping_a_unary_call_cancels_it(transport: &str) {
    let client = client(transport);
    let (tracking_id, headers) = tracked();
    let call = client
        .tests
        .wait_until_cancelled(CallOptions::new().headers(headers));
    // the call is dropped once the timer wins
    let result = tokio::time::timeout(Duration::from_millis(300), call).await;
    assert!(result.is_err());
    wait_for_call_status(&client, &tracking_id, Status::Aborted).await;
}

async fn finished_handlers_are_reported_as_completed(transport: &str) {
    let client = client(transport);
    let (tracking_id, headers) = tracked();
    let call = client
        .tests
        .upload_until_cancelled(CallOptions::new().headers(headers));
    call.send(UploadUntilCancelledItem { index: 0 }).await.unwrap();
    call.send(UploadUntilCancelledItem { index: 1 }).await.unwrap();
    assert_eq!(
        call.end().await.unwrap(),
        UploadUntilCancelledResponse { count: 2 }
    );
    wait_for_call_status(&client, &tracking_id, Status::Completed).await;
}

async fn dropping_an_output_stream_stops_its_handler(transport: &str) {
    let client = client(transport);
    let (tracking_id, headers) = tracked();
    let mut stream = client
        .tests
        .stream_until_cancelled(OutStreamOptions::new().headers(headers));
    for _ in 0..3 {
        stream.next().await.unwrap().unwrap();
    }
    drop(stream);
    wait_for_call_status(&client, &tracking_id, Status::Aborted).await;
}

async fn cancel_stops_an_input_stream_handler(transport: &str) {
    let client = client(transport);
    let (tracking_id, headers) = tracked();
    let call = client
        .tests
        .upload_until_cancelled(CallOptions::new().headers(headers));
    call.send(UploadUntilCancelledItem { index: 0 }).await.unwrap();
    wait_for_call_status(&client, &tracking_id, Status::Running).await;
    call.cancel();
    expect_code(call.result().await, ErrorCode::Cancelled);
    wait_for_call_status(&client, &tracking_id, Status::Aborted).await;
}

async fn cancel_stops_a_duplex_stream_handler(transport: &str) {
    let client = client(transport);
    let (tracking_id, headers) = tracked();
    let mut call = client
        .tests
        .echo_until_cancelled(DuplexStreamOptions::new().headers(headers));
    call.send(EchoUntilCancelledItem { index: 7 }).await.unwrap();
    assert_eq!(
        call.next().await.unwrap().unwrap(),
        EchoUntilCancelledItem { index: 7 }
    );
    call.cancel();
    // cancelling ends the stream quietly
    assert!(call.next().await.is_none());
    wait_for_call_status(&client, &tracking_id, Status::Aborted).await;
}

async fn closing_the_client_stops_every_handler(transport: &str) {
    let client = client(transport);
    let closing_client = crate::common::client(transport);
    let (out_id, out_headers) = tracked();
    let (in_id, in_headers) = tracked();
    let (duplex_id, duplex_headers) = tracked();
    let mut stream = closing_client
        .tests
        .stream_until_cancelled(OutStreamOptions::new().headers(out_headers));
    let reading = tokio::spawn(async move { while let Some(Ok(_)) = stream.next().await {} });
    let upload = closing_client
        .tests
        .upload_until_cancelled(CallOptions::new().headers(in_headers));
    upload.send(UploadUntilCancelledItem { index: 0 }).await.unwrap();
    let echo = closing_client
        .tests
        .echo_until_cancelled(DuplexStreamOptions::new().headers(duplex_headers));
    echo.send(EchoUntilCancelledItem { index: 0 }).await.unwrap();
    for id in [&out_id, &in_id, &duplex_id] {
        wait_for_call_status(&client, id, Status::Running).await;
    }
    closing_client.close().await;
    reading.await.unwrap();
    expect_code(upload.result().await, ErrorCode::Cancelled);
    for id in [&out_id, &in_id, &duplex_id] {
        wait_for_call_status(&client, id, Status::Aborted).await;
    }
    drop(echo);
}

// ---------------------------------------------------------------------------------------------
// timeouts
// ---------------------------------------------------------------------------------------------

async fn unary_timeouts_fail_with_timeout_and_stop_on_the_server(transport: &str) {
    let client = client(transport);
    let (tracking_id, headers) = tracked();
    expect_code(
        client
            .tests
            .wait_until_cancelled(
                CallOptions::new()
                    .headers(headers)
                    .timeout(Duration::from_millis(100)),
            )
            .await,
        ErrorCode::Timeout,
    );
    wait_for_call_status(&client, &tracking_id, Status::Aborted).await;
}

async fn call_timeouts_override_the_clients(transport: &str) {
    let client = client(transport);
    let timed_client = Arc::new(TestClient::new(
        config(transport).timeout(Duration::from_millis(100)),
    ));
    expect_code(
        timed_client
            .tests
            .wait_until_cancelled(CallOptions::new().headers(tracked().1))
            .await,
        ErrorCode::Timeout,
    );
    // calls that finish in time are unaffected
    let result = timed_client
        .tests
        .nested
        .empty_params_request(CallOptions::new())
        .await
        .unwrap();
    assert_eq!(result.message, "ok");
    // None turns the client's timeout off for one call
    let (tracking_id, headers) = tracked();
    let untimed_client = timed_client.clone();
    let untimed = tokio::spawn(async move {
        untimed_client
            .tests
            .wait_until_cancelled(CallOptions::new().headers(headers).timeout(None))
            .await
    });
    sleep_ms(250).await;
    wait_for_call_status(&client, &tracking_id, Status::Running).await;
    untimed.abort();
    wait_for_call_status(&client, &tracking_id, Status::Aborted).await;
    timed_client.close().await;
}

async fn input_streams_time_out_if_their_result_has_not_arrived(transport: &str) {
    let client = client(transport);
    let (tracking_id, headers) = tracked();
    let call = client.tests.upload_until_cancelled(
        CallOptions::new()
            .headers(headers)
            .timeout(Duration::from_millis(200)),
    );
    call.send(UploadUntilCancelledItem { index: 0 }).await.unwrap();
    // never ended
    expect_code(call.result().await, ErrorCode::Timeout);
    wait_for_call_status(&client, &tracking_id, Status::Aborted).await;
    // sending after the timeout fails with it
    expect_code(
        call.send(UploadUntilCancelledItem { index: 1 }).await,
        ErrorCode::Timeout,
    );
}

// ---------------------------------------------------------------------------------------------
// concurrency
// ---------------------------------------------------------------------------------------------

async fn many_calls_of_every_kind_at_once(transport: &str) {
    let client = client(transport);
    let client = &client;
    let unary = (0..20).map(|i| async move {
        let input = ObjectWithEveryType {
            string: format!("call {i}"),
            ..every_type_input()
        };
        let result = client
            .tests
            .send_object(input, CallOptions::new())
            .await
            .unwrap();
        assert_eq!(result.string, format!("call {i}"));
    });
    let out_streams = (0..5).map(|_| async move {
        let stream = client
            .tests
            .stream_ten_events_then_end(OutStreamOptions::new());
        let items: Vec<_> = stream.collect().await;
        assert_eq!(items.len(), 10);
        assert!(items.iter().all(|item| item.is_ok()));
    });
    let in_streams = (0..5u32).map(|i| async move {
        let call = client.tests.upload_chat_messages(CallOptions::new());
        for j in 0..=i {
            call.send(chat_message(&format!("{i}-{j}"))).await.unwrap();
        }
        assert_eq!(call.end().await.unwrap().count, i + 1);
    });
    let duplex_streams = (0..5).map(|i| async move {
        let call = client
            .tests
            .echo_object_stream(DuplexStreamOptions::new());
        let sender = call.sender();
        let sent: Vec<String> = (0..3).map(|j| format!("{i}-{j}")).collect();
        let reading = call.map(|item| item.unwrap().string).collect::<Vec<_>>();
        let sending = async {
            for string in &sent {
                sender
                    .send(ObjectWithEveryType {
                        string: string.clone(),
                        ..every_type_input()
                    })
                    .await
                    .unwrap();
            }
            sender.end().await.unwrap();
        };
        let (received, _) = arri_client::futures::join!(reading, sending);
        assert_eq!(received, sent);
    });
    arri_client::futures::join!(
        join_all(unary),
        join_all(out_streams),
        join_all(in_streams),
        join_all(duplex_streams),
    );
}

async fn calls_share_the_connection_the_transport_defines(transport: &str) {
    let client = client(transport);
    let infos = join_all((0..3).map(|_| client.tests.call_info(CallOptions::new()))).await;
    let connection_ids: HashSet<String> = infos
        .into_iter()
        .map(|info| info.unwrap().connection_id)
        .collect();
    // every call on a WebSocket shares it, and each plain HTTP call is its own connection
    assert_eq!(
        connection_ids.len(),
        if transport == "ws" { 1 } else { 3 }
    );
}

// ---------------------------------------------------------------------------------------------
// headers
// ---------------------------------------------------------------------------------------------

async fn custom_headers_client_version_and_transport_reach_the_server(transport: &str) {
    let client = client(transport);
    let info = client
        .tests
        .call_info(
            CallOptions::new().headers(
                Headers::from_pairs([("x-custom-header", "hello"), ("X-Mixed-Case", "World")])
                    .unwrap(),
            ),
        )
        .await
        .unwrap();
    assert_eq!(info.transport, transport);
    assert_eq!(info.client_version.as_deref(), Some("10"));
    assert_eq!(info.headers.get("x-test-header").unwrap(), TEST_HEADER);
    assert_eq!(info.headers.get("x-custom-header").unwrap(), "hello");
    // header names are case-insensitive and arrive lowercased
    assert_eq!(info.headers.get("x-mixed-case").unwrap(), "World");
}

async fn call_headers_override_client_headers(transport: &str) {
    let client = client(transport);
    let info = client
        .tests
        .call_info(
            CallOptions::new()
                .headers(Headers::from_pairs([("x-test-header", "override")]).unwrap()),
        )
        .await
        .unwrap();
    assert_eq!(info.headers.get("x-test-header").unwrap(), "override");
}

async fn headers_can_come_from_an_async_function(transport: &str) {
    let client = TestClient::new(
        ArriClientConfig::new()
            .base_url(base_url())
            .transport(transport)
            .headers_fn(|| async {
                sleep_ms(50).await;
                Ok(headers())
            }),
    );
    let result = client
        .tests
        .nested
        .empty_params_request(CallOptions::new())
        .await
        .unwrap();
    client.close().await;
    assert_eq!(result.message, "ok");
}

async fn call_headers_are_merged_over_client_headers(transport: &str) {
    let client = TestClient::new(
        ArriClientConfig::new()
            .base_url(base_url())
            .transport(transport),
    );
    let result = client
        .tests
        .nested
        .empty_params_request(CallOptions::new().headers(headers()))
        .await
        .unwrap();
    client.close().await;
    assert_eq!(result.message, "ok");
}
