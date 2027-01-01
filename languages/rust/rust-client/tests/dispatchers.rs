//! Dispatcher behavior that needs a misbehaving server, which the shared test server isn't.
//! Each test runs its own tiny server on a free port.

use std::{
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
    time::Duration,
};

use arri_client::{
    futures::{SinkExt, StreamExt},
    rpc::{
        parse_client_message, ClientMessage, ConnectionStartMessage, GoAwayMessage, OkMessage,
        ServerMessage,
    },
    ArriClientConfig, ArriClientContext, ArriClientContextOptions, CallOptions, ErrorCode,
    OutStreamOptions, Procedure, TransportDefinitions,
};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
};
use tokio_tungstenite::tungstenite::{
    handshake::server::{Request, Response},
    Message,
};

const PROCEDURE: Procedure = Procedure {
    rpc_name: "test",
    http_path: Some("/test"),
};

fn context(transport: &str, port: u16) -> ArriClientContext {
    ArriClientContext::new(
        ArriClientConfig::new()
            .base_url(format!("http://127.0.0.1:{port}"))
            .transport(transport)
            .auto_reconnect(false),
        ArriClientContextOptions {
            client_version: None,
            transports: TransportDefinitions::from_json(
                r#"{"http":{"supportedKinds":["unary","out_stream"]},"ws":{"path":"/ws","supportedKinds":["unary","out_stream"]}}"#,
            )
            .unwrap(),
        },
    )
    .unwrap()
}

async fn read_http_request(socket: &mut TcpStream) {
    let mut request = Vec::new();
    let mut buf = [0u8; 1024];
    while !request.windows(4).any(|w| w == b"\r\n\r\n") {
        let n = socket.read(&mut buf).await.unwrap();
        if n == 0 {
            return;
        }
        request.extend_from_slice(&buf[..n]);
    }
}

#[tokio::test]
async fn http_output_streams_fail_after_two_silent_heartbeat_intervals() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        read_http_request(&mut socket).await;
        socket
            .write_all(
                b"HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\nheartbeat-interval: 50\r\n\r\nevent: message\ndata: \n\n",
            )
            .await
            .unwrap();
        // then nothing, with the connection left open
        tokio::time::sleep(Duration::from_secs(10)).await;
        drop(socket);
    });
    let ctx = context("http", port);
    let mut stream = ctx.out_stream::<(), ()>(PROCEDURE, (), OutStreamOptions::new());
    assert!(stream.next().await.unwrap().is_ok());
    let err = tokio::time::timeout(Duration::from_secs(2), stream.next())
        .await
        .expect("the stream gives up")
        .unwrap()
        .unwrap_err();
    assert_eq!(err.code, ErrorCode::ConnectionError);
    assert!(err.message.contains("heartbeat"), "{}", err.message);
}

type WsServerStream = tokio_tungstenite::WebSocketStream<TcpStream>;

async fn accept_ws(listener: &TcpListener) -> WsServerStream {
    let (socket, _) = listener.accept().await.unwrap();
    tokio_tungstenite::accept_hdr_async(socket, |_: &Request, mut response: Response| {
        response
            .headers_mut()
            .insert("sec-websocket-protocol", "arrirpc.0".parse().unwrap());
        Ok(response)
    })
    .await
    .unwrap()
}

async fn send(ws: &mut WsServerStream, msg: ServerMessage) {
    ws.send(Message::Binary(msg.encode().unwrap().into()))
        .await
        .unwrap();
}

async fn next_client_message(ws: &mut WsServerStream) -> Option<ClientMessage> {
    loop {
        match ws.next().await? {
            Ok(Message::Binary(data)) => return Some(parse_client_message(&data).unwrap()),
            Ok(Message::Close(_)) | Err(_) => return None,
            Ok(_) => continue,
        }
    }
}

fn ok(req_id: &str) -> ServerMessage {
    ServerMessage::Ok(OkMessage {
        req_id: req_id.to_string(),
        ..Default::default()
    })
}

#[tokio::test]
async fn ws_calls_fail_after_two_silent_heartbeat_intervals() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        let mut ws = accept_ws(&listener).await;
        send(
            &mut ws,
            ServerMessage::ConnectionStart(ConnectionStartMessage {
                heartbeat_interval_ms: Some(50),
            }),
        )
        .await;
        // reads the invocation, then says nothing
        while next_client_message(&mut ws).await.is_some() {}
    });
    let ctx = context("ws", port);
    let err = tokio::time::timeout(
        Duration::from_secs(2),
        ctx.unary::<(), ()>(PROCEDURE, (), CallOptions::new()),
    )
    .await
    .expect("the call gives up")
    .unwrap_err();
    assert_eq!(err.code, ErrorCode::ConnectionError);
    assert!(err.message.contains("heartbeat"), "{}", err.message);
}

#[tokio::test]
async fn ws_calls_after_goaway_open_a_new_socket_while_old_calls_finish() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let sockets = Arc::new(AtomicUsize::new(0));
    let old_socket_closed = Arc::new(AtomicUsize::new(0));
    let (counted, closed) = (sockets.clone(), old_socket_closed.clone());
    tokio::spawn(async move {
        // the first socket: GOAWAY, then finish the call in progress
        let mut first = accept_ws(&listener).await;
        counted.fetch_add(1, Ordering::SeqCst);
        let Some(ClientMessage::Invocation(call)) = next_client_message(&mut first).await else {
            panic!("expected an invocation");
        };
        send(&mut first, ServerMessage::GoAway(GoAwayMessage { reason: None })).await;
        let finishing = tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(200)).await;
            send(&mut first, ok(&call.req_id)).await;
            // the client closes the socket once its last call is done
            while next_client_message(&mut first).await.is_some() {}
            closed.fetch_add(1, Ordering::SeqCst);
        });
        // the second socket answers right away
        let mut second = accept_ws(&listener).await;
        counted.fetch_add(1, Ordering::SeqCst);
        while let Some(msg) = next_client_message(&mut second).await {
            if let ClientMessage::Invocation(call) = msg {
                send(&mut second, ok(&call.req_id)).await;
            }
        }
        finishing.await.unwrap();
    });
    let ctx = context("ws", port);
    let old_call = tokio::spawn({
        let ctx = ctx.clone();
        async move { ctx.unary::<(), ()>(PROCEDURE, (), CallOptions::new()).await }
    });
    tokio::time::sleep(Duration::from_millis(50)).await;
    ctx.unary::<(), ()>(PROCEDURE, (), CallOptions::new())
        .await
        .unwrap();
    assert_eq!(sockets.load(Ordering::SeqCst), 2);
    old_call.await.unwrap().unwrap();
    tokio::time::timeout(Duration::from_secs(2), async {
        while old_socket_closed.load(Ordering::SeqCst) == 0 {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    })
    .await
    .expect("the client closes the drained socket");
    ctx.close().await;
}

#[tokio::test]
async fn ws_sockets_close_after_the_idle_timeout() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let closed = Arc::new(AtomicUsize::new(0));
    let recorded = closed.clone();
    tokio::spawn(async move {
        let mut ws = accept_ws(&listener).await;
        while let Some(msg) = next_client_message(&mut ws).await {
            if let ClientMessage::Invocation(call) = msg {
                send(&mut ws, ok(&call.req_id)).await;
            }
        }
        recorded.fetch_add(1, Ordering::SeqCst);
    });
    let ctx = ArriClientContext::new(
        ArriClientConfig::new()
            .base_url(format!("http://127.0.0.1:{port}"))
            .transport("ws")
            .idle_timeout(Duration::from_millis(100)),
        ArriClientContextOptions {
            client_version: None,
            transports: TransportDefinitions::from_json(
                r#"{"ws":{"path":"/ws","supportedKinds":["unary"]}}"#,
            )
            .unwrap(),
        },
    )
    .unwrap();
    ctx.unary::<(), ()>(PROCEDURE, (), CallOptions::new())
        .await
        .unwrap();
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert_eq!(closed.load(Ordering::SeqCst), 1);
}
