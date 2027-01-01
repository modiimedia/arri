//! Output, input and bidirectional streams

use std::sync::{
    atomic::{AtomicUsize, Ordering},
    Arc, Mutex,
};

use arri_client::{
    futures::{future::join_all, StreamExt},
    serde_json::json,
    ArriClientConfig, CallOptions, DuplexStreamOptions, ErrorCode, Headers, OutStreamOptions,
};

use crate::common::*;
use crate::test_client::{
    AutoReconnectParams, ChatMessage, ChatMessageParams, FailingStreamItem, ObjectWithEveryType,
    StreamResumableParams, StreamThenFailParams, StreamWithPauseParams, TestClient,
    UploadChatMessagesResult, UploadThenFailResponse, UsersWatchUserInput,
};

crate::over_each_transport!(
    output_streams_end_when_the_server_ends_them,
    on_open_fires_before_the_first_item,
    dropping_an_endless_stream_cancels_it,
    cancel_ends_an_output_stream_quietly,
    large_messages,
    output_stream_errors_end_the_stream,
    anonymous_input_and_output_types,
    output_streams_fail_partway_through,
    output_streams_reconnect_when_the_server_cannot_continue,
    output_streams_reconnect_with_new_credentials,
    reusing_expired_credentials_fails_the_reconnect,
    output_streams_resume_after_the_last_item_received,
    output_streams_can_resume_from_a_known_id,
    auto_reconnect_false_surfaces_the_error,
    heartbeats_keep_an_idle_stream_open,
    input_streams_send_items_then_end,
    empty_input_streams,
    cancelling_an_input_stream_fails_its_result,
    input_streams_fail_while_the_client_is_still_sending,
    sending_after_end_fails_with_stream_closed,
    duplex_streams_echo_every_item_in_order,
    duplex_streams_can_send_from_another_task,
    dropping_a_duplex_stream_ends_it,
    duplex_streams_fail_while_the_client_is_still_sending,
);

fn counter() -> (Arc<AtomicUsize>, impl Fn() + Send + Sync + 'static) {
    let count = Arc::new(AtomicUsize::new(0));
    let counted = count.clone();
    (count, move || {
        counted.fetch_add(1, Ordering::SeqCst);
    })
}

// ---------------------------------------------------------------------------------------------
// output streams
// ---------------------------------------------------------------------------------------------

async fn output_streams_end_when_the_server_ends_them(transport: &str) {
    let client = client(transport);
    let mut stream = client
        .tests
        .stream_ten_events_then_end(OutStreamOptions::new());
    let mut count = 0;
    while let Some(msg) = stream.next().await {
        match msg.unwrap() {
            ChatMessage::Text { channel_id, .. }
            | ChatMessage::Image { channel_id, .. }
            | ChatMessage::Url { channel_id, .. } => assert!(!channel_id.is_empty()),
        }
        count += 1;
    }
    assert_eq!(count, 10);
}

async fn on_open_fires_before_the_first_item(transport: &str) {
    let client = client(transport);
    let events: Arc<Mutex<Vec<&'static str>>> = Default::default();
    let recorded = events.clone();
    let mut stream = client.tests.stream_ten_events_then_end(
        OutStreamOptions::new().on_open(move || recorded.lock().unwrap().push("open")),
    );
    while let Some(msg) = stream.next().await {
        msg.unwrap();
        events.lock().unwrap().push("message");
    }
    events.lock().unwrap().push("close");
    let mut expected = vec!["open"];
    expected.extend(std::iter::repeat("message").take(10));
    expected.push("close");
    assert_eq!(*events.lock().unwrap(), expected);
}

async fn dropping_an_endless_stream_cancels_it(transport: &str) {
    let client = client(transport);
    let stream = client.tests.stream_messages(
        ChatMessageParams {
            channel_id: "1".to_string(),
        },
        OutStreamOptions::new(),
    );
    let messages: Vec<_> = stream.take(12).collect().await;
    assert_eq!(messages.len(), 12);
    for msg in messages {
        match msg.unwrap() {
            ChatMessage::Text { channel_id, .. }
            | ChatMessage::Image { channel_id, .. }
            | ChatMessage::Url { channel_id, .. } => assert_eq!(channel_id, "1"),
        }
    }
}

async fn cancel_ends_an_output_stream_quietly(transport: &str) {
    let client = client(transport);
    let mut stream = client.tests.stream_messages(
        ChatMessageParams {
            channel_id: "1".to_string(),
        },
        OutStreamOptions::new(),
    );
    for _ in 0..5 {
        stream.next().await.unwrap().unwrap();
    }
    stream.cancel();
    assert!(stream.next().await.is_none());
}

async fn large_messages(transport: &str) {
    let client = client(transport);
    let stream = client.tests.stream_large_objects(OutStreamOptions::new());
    let messages: Vec<_> = stream.take(3).collect().await;
    assert_eq!(messages.len(), 3);
    for msg in messages {
        assert_eq!(msg.unwrap().objects.len(), 10000);
    }
}

async fn output_stream_errors_end_the_stream(transport: &str) {
    let client = TestClient::new(
        ArriClientConfig::new()
            .base_url(base_url())
            .transport(transport),
    );
    let mut stream = client
        .tests
        .stream_ten_events_then_end(OutStreamOptions::new());
    let err = stream.next().await.unwrap().unwrap_err();
    assert_eq!(err.code, ErrorCode::Unauthenticated);
    assert!(stream.next().await.is_none());
    client.close().await;
}

async fn anonymous_input_and_output_types(transport: &str) {
    let client = client(transport);
    let stream = client.users.watch_user(
        UsersWatchUserInput {
            user_id: "12345".to_string(),
        },
        OutStreamOptions::new(),
    );
    let users: Vec<_> = stream.collect().await;
    assert_eq!(users.len(), 10);
    for user in users {
        assert_eq!(user.unwrap().id, "12345");
    }
}

async fn output_streams_fail_partway_through(transport: &str) {
    let client = client(transport);
    let mut stream = client.tests.stream_then_fail(
        StreamThenFailParams { item_count: 3 },
        OutStreamOptions::new(),
    );
    let mut indexes = Vec::new();
    let err = loop {
        match stream.next().await.expect("the stream fails") {
            Ok(item) => indexes.push(item.index),
            Err(err) => break err,
        }
    };
    // not a reconnectable error, so the items arrive once
    assert_eq!(indexes, vec![0, 1, 2]);
    assert_eq!(err.code, ErrorCode::FailedPrecondition);
    assert_eq!(err.message, "failed partway through the stream");
    assert_eq!(err.data, Some(json!({ "sent": 3 })));
}

// ---------------------------------------------------------------------------------------------
// output stream resilience
// ---------------------------------------------------------------------------------------------

async fn output_streams_reconnect_when_the_server_cannot_continue(transport: &str) {
    let client = client(transport);
    let (opens, on_open) = counter();
    let mut stream = client.tests.stream_auto_reconnect(
        AutoReconnectParams { message_count: 10 },
        OutStreamOptions::new().on_open(on_open),
    );
    let mut counts = Vec::new();
    while counts.len() < 30 {
        counts.push(stream.next().await.unwrap().unwrap().count);
    }
    stream.cancel();
    assert_eq!(opens.load(Ordering::SeqCst), 3);
    // each connection starts the count over
    assert_eq!(counts[..11], [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 1]);
}

async fn output_streams_reconnect_with_new_credentials(transport: &str) {
    let client = TestClient::new(
        ArriClientConfig::new()
            .base_url(base_url())
            .transport(transport)
            .headers_fn(|| async {
                Ok(Headers::from_pairs([("x-test-header", random_id())])?)
            }),
    );
    let (opens, on_open) = counter();
    let stream = client
        .tests
        .stream_retry_with_new_credentials(OutStreamOptions::new().on_open(on_open));
    let messages: Vec<_> = stream.take(40).collect().await;
    client.close().await;
    assert_eq!(messages.len(), 40);
    assert!(messages.iter().all(|msg| msg.is_ok()));
    assert_eq!(opens.load(Ordering::SeqCst), 4);
}

async fn reusing_expired_credentials_fails_the_reconnect(transport: &str) {
    let client = TestClient::new(
        ArriClientConfig::new()
            .base_url(base_url())
            .transport(transport)
            .headers(Headers::from_pairs([("x-test-header", random_id())]).unwrap()),
    );
    let mut stream = client
        .tests
        .stream_retry_with_new_credentials(OutStreamOptions::new());
    let mut count = 0;
    let err = loop {
        match stream.next().await.expect("the stream fails") {
            Ok(_) => count += 1,
            Err(err) => break err,
        }
    };
    client.close().await;
    assert_eq!(err.code, ErrorCode::PermissionDenied);
    assert_eq!(count, 10);
}

async fn output_streams_resume_after_the_last_item_received(transport: &str) {
    let client = client(transport);
    let (opens, on_open) = counter();
    let mut stream = client.tests.stream_resumable(
        StreamResumableParams {
            total: 20,
            per_connection: 5,
        },
        OutStreamOptions::new().on_open(on_open),
    );
    let mut indexes = Vec::new();
    while let Some(item) = stream.next().await {
        indexes.push(item.unwrap().index);
    }
    assert_eq!(indexes, (0..20).collect::<Vec<u16>>());
    assert_eq!(opens.load(Ordering::SeqCst), 4);
    assert_eq!(stream.last_msg_id(), Some("19"));
}

async fn output_streams_can_resume_from_a_known_id(transport: &str) {
    let client = client(transport);
    let stream = client.tests.stream_resumable(
        StreamResumableParams {
            total: 5,
            per_connection: 5,
        },
        OutStreamOptions::new().last_msg_id("2"),
    );
    let indexes: Vec<u16> = stream.map(|item| item.unwrap().index).collect().await;
    assert_eq!(indexes, vec![3, 4]);
}

async fn auto_reconnect_false_surfaces_the_error(transport: &str) {
    let client = client(transport);
    let mut stream = client.tests.stream_auto_reconnect(
        AutoReconnectParams { message_count: 5 },
        OutStreamOptions::new().auto_reconnect(false),
    );
    let mut counts = Vec::new();
    let err = loop {
        match stream.next().await.expect("the stream fails") {
            Ok(msg) => counts.push(msg.count),
            Err(err) => break err,
        }
    };
    assert_eq!(err.code, ErrorCode::Unavailable);
    assert_eq!(counts, vec![1, 2, 3, 4, 5]);
}

async fn heartbeats_keep_an_idle_stream_open(transport: &str) {
    // the server sends heartbeats every 500ms, and clients give up after 1000ms of silence
    let client = client(transport);
    let (opens, on_open) = counter();
    let stream = client.tests.stream_with_pause(
        StreamWithPauseParams { pause_ms: 1600 },
        OutStreamOptions::new().on_open(on_open),
    );
    let indexes: Vec<u8> = stream.map(|item| item.unwrap().index).collect().await;
    assert_eq!(indexes, vec![0, 1]);
    assert_eq!(opens.load(Ordering::SeqCst), 1);
}

// ---------------------------------------------------------------------------------------------
// input streams
// ---------------------------------------------------------------------------------------------

async fn input_streams_send_items_then_end(transport: &str) {
    let client = client(transport);
    let call = client.tests.upload_chat_messages(CallOptions::new());
    let sent = vec![chat_message("a"), chat_message("b"), chat_message("c")];
    for msg in &sent {
        call.send(msg.clone()).await.unwrap();
    }
    let result = call.end().await.unwrap();
    assert_eq!(result.count, 3);
    assert_eq!(result.messages, sent);
}

async fn empty_input_streams(transport: &str) {
    let client = client(transport);
    let result = client
        .tests
        .upload_chat_messages(CallOptions::new())
        .end()
        .await
        .unwrap();
    assert_eq!(
        result,
        UploadChatMessagesResult {
            count: 0,
            messages: vec![]
        }
    );
}

async fn cancelling_an_input_stream_fails_its_result(transport: &str) {
    let client = client(transport);
    let call = client.tests.upload_chat_messages(CallOptions::new());
    call.send(chat_message("a")).await.unwrap();
    call.cancel();
    expect_code(call.result().await, ErrorCode::Cancelled);
}

async fn input_streams_fail_while_the_client_is_still_sending(transport: &str) {
    let client = client(transport);
    let call = client.tests.upload_then_fail(CallOptions::new());
    let sends: Vec<_> = [false, true, false, false]
        .into_iter()
        .enumerate()
        .map(|(index, fail)| {
            call.send(FailingStreamItem {
                index: index as u32,
                fail,
            })
        })
        .collect();
    let err = expect_code(call.result().await, ErrorCode::FailedPrecondition);
    assert_eq!(err.data, Some(json!({ "index": 1 })));
    // sends after the failure may succeed or fail, but must finish
    join_all(sends).await;
    // once the call has failed, sending gets the same error
    assert_eq!(
        call.send(FailingStreamItem {
            index: 4,
            fail: false
        })
        .await,
        Err(err)
    );
}

async fn sending_after_end_fails_with_stream_closed(transport: &str) {
    let client = client(transport);
    let call = client.tests.upload_then_fail(CallOptions::new());
    call.send(FailingStreamItem {
        index: 0,
        fail: false,
    })
    .await
    .unwrap();
    assert_eq!(call.end().await.unwrap(), UploadThenFailResponse { count: 1 });
    let err = expect_code(
        call.send(FailingStreamItem {
            index: 1,
            fail: false,
        })
        .await,
        ErrorCode::StreamClosed,
    );
    assert_eq!(err.message, "send() was called after end()");
}

// ---------------------------------------------------------------------------------------------
// duplex streams
// ---------------------------------------------------------------------------------------------

async fn duplex_streams_echo_every_item_in_order(transport: &str) {
    let client = client(transport);
    let call = client
        .tests
        .echo_object_stream(DuplexStreamOptions::new());
    let sent: Vec<ObjectWithEveryType> = (0..5)
        .map(|i| ObjectWithEveryType {
            string: format!("item {i}"),
            int64: i,
            ..every_type_input()
        })
        .collect();
    for item in &sent {
        call.send(item.clone()).await.unwrap();
    }
    call.end().await.unwrap();
    let received: Vec<_> = call.map(|item| item.unwrap()).collect().await;
    assert_eq!(received, sent);
}

async fn duplex_streams_can_send_from_another_task(transport: &str) {
    let client = client(transport);
    let call = client
        .tests
        .echo_object_stream(DuplexStreamOptions::new());
    let sender = call.sender();
    let sending = tokio::spawn(async move {
        for string in ["a", "b"] {
            sender
                .send(ObjectWithEveryType {
                    string: string.to_string(),
                    ..every_type_input()
                })
                .await
                .unwrap();
        }
        sender.end().await.unwrap();
    });
    let received: Vec<String> = call.map(|item| item.unwrap().string).collect().await;
    sending.await.unwrap();
    assert_eq!(received, vec!["a", "b"]);
}

async fn dropping_a_duplex_stream_ends_it(transport: &str) {
    let client = client(transport);
    let mut call = client
        .tests
        .echo_object_stream(DuplexStreamOptions::new());
    let input = every_type_input();
    call.send(input.clone()).await.unwrap();
    assert_eq!(call.next().await.unwrap().unwrap().string, input.string);
    drop(call);
    // the client keeps working
    let result = client
        .tests
        .nested
        .empty_params_request(CallOptions::new())
        .await
        .unwrap();
    assert_eq!(result.message, "ok");
}

async fn duplex_streams_fail_while_the_client_is_still_sending(transport: &str) {
    let client = client(transport);
    let mut call = client.tests.echo_then_fail(DuplexStreamOptions::new());
    let sends: Vec<_> = [false, false, true, false]
        .into_iter()
        .enumerate()
        .map(|(index, fail)| {
            call.send(FailingStreamItem {
                index: index as u32,
                fail,
            })
        })
        .collect();
    let mut echoed = Vec::new();
    let err = loop {
        match call.next().await.expect("the stream fails") {
            Ok(item) => echoed.push(item.index),
            Err(err) => break err,
        }
    };
    assert_eq!(echoed, vec![0, 1]);
    assert_eq!(err.code, ErrorCode::FailedPrecondition);
    assert_eq!(err.data, Some(json!({ "index": 2 })));
    join_all(sends).await;
}
