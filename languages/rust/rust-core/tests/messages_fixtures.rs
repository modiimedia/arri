//! Runs every message fixture in `tests/test-files/Messages.json` against the message format in
//! `arri::rpc`, like every other implementation does.
#![deny(warnings)]

use std::path::PathBuf;

use arri::rpc::{
    CancelMessage, ConnectionStartMessage, ErrorMessage, GoAwayMessage, Headers, HeartbeatMessage,
    InvocationMessage, Message, MessageType, OkMessage, StreamDataMessage, StreamEndMessage,
    StreamStartMessage, parse_client_message, parse_message, parse_server_message,
};
use serde_json::Value;

fn test_files_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../tests/test-files")
}

fn manifest() -> Value {
    let raw = std::fs::read_to_string(test_files_dir().join("Messages.json")).unwrap();
    serde_json::from_str(&raw).unwrap()
}

fn read_fixture(file: &str) -> Vec<u8> {
    std::fs::read(test_files_dir().join(file)).unwrap()
}

fn decode_base64(input: &str) -> Vec<u8> {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut output = Vec::new();
    let mut buffer = 0u32;
    let mut bits = 0;
    for byte in input.bytes().filter(|&b| b != b'=') {
        let value = ALPHABET.iter().position(|&c| c == byte).unwrap() as u32;
        buffer = (buffer << 6) | value;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            output.push((buffer >> bits) as u8);
            buffer &= (1 << bits) - 1;
        }
    }
    output
}

/// Builds the message a fixture's manifest entry describes
fn message_from_manifest(input: &Value) -> Message {
    let str = |key: &str| input.get(key).and_then(Value::as_str).map(str::to_string);
    let required = |key: &str| str(key).unwrap_or_default();
    let mut headers = Headers::new();
    for pair in input
        .get("headers")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
    {
        headers
            .append(pair[0].as_str().unwrap(), pair[1].as_str().unwrap())
            .unwrap();
    }
    let mut body = str("body").filter(|b| !b.is_empty()).map(String::into_bytes);
    if let Some(encoded) = str("bodyBase64") {
        body = Some(decode_base64(&encoded));
    }
    let heartbeat_interval_ms = input.get("heartbeatInterval").and_then(Value::as_u64);
    let msg_type = MessageType::parse(&required("type")).unwrap();
    match msg_type {
        MessageType::Invocation => Message::Invocation(InvocationMessage {
            rpc_name: required("rpcName"),
            req_id: required("reqId"),
            content_type: str("contentType"),
            accept: str("accept"),
            client_version: str("clientVersion"),
            last_msg_id: str("lastMsgId"),
            headers,
            body,
        }),
        MessageType::Ok => Message::Ok(OkMessage {
            req_id: required("reqId"),
            content_type: str("contentType"),
            headers,
            body,
        }),
        MessageType::Error => Message::Error(ErrorMessage {
            req_id: str("reqId"),
            content_type: str("contentType"),
            headers,
            body,
        }),
        MessageType::StreamStart => Message::StreamStart(StreamStartMessage {
            req_id: required("reqId"),
            content_type: str("contentType"),
            headers,
        }),
        MessageType::StreamData => Message::StreamData(StreamDataMessage {
            req_id: required("reqId"),
            msg_id: str("msgId"),
            body,
        }),
        MessageType::StreamEnd => Message::StreamEnd(StreamEndMessage {
            req_id: required("reqId"),
            reason: str("reason"),
        }),
        MessageType::Cancel => Message::Cancel(CancelMessage {
            req_id: required("reqId"),
            reason: str("reason"),
        }),
        MessageType::ConnectionStart => Message::ConnectionStart(ConnectionStartMessage {
            heartbeat_interval_ms,
        }),
        MessageType::Heartbeat => Message::Heartbeat(HeartbeatMessage {
            heartbeat_interval_ms,
        }),
        MessageType::GoAway => Message::GoAway(GoAwayMessage {
            reason: str("reason"),
        }),
    }
}

#[test]
fn manifest_lists_every_fixture_once() {
    let manifest = manifest();
    let mut listed: Vec<String> = ["valid", "invalid"]
        .iter()
        .flat_map(|group| manifest[group].as_array().unwrap())
        .map(|fixture| fixture["file"].as_str().unwrap().to_string())
        .collect();
    let mut on_disk: Vec<String> = std::fs::read_dir(test_files_dir().join("messages"))
        .unwrap()
        .map(|entry| entry.unwrap().file_name().into_string().unwrap())
        .filter(|name| name.ends_with(".arrimsg"))
        .map(|name| format!("messages/{name}"))
        .collect();
    listed.sort();
    on_disk.sort();
    assert_eq!(listed, on_disk);
}

#[test]
fn every_message_type_has_a_canonical_fixture() {
    let manifest = manifest();
    for msg_type in MessageType::ALL {
        let covered = manifest["valid"].as_array().unwrap().iter().any(|fixture| {
            fixture["canonical"] == Value::Bool(true)
                && fixture["message"]["type"] == msg_type.as_str()
        });
        assert!(covered, "no canonical fixture for {msg_type}");
    }
}

#[test]
fn valid_fixtures() {
    let manifest = manifest();
    for fixture in manifest["valid"].as_array().unwrap() {
        let name = fixture["name"].as_str().unwrap();
        let input = read_fixture(fixture["file"].as_str().unwrap());
        let expected = message_from_manifest(&fixture["message"]);
        let expected_req_id = fixture["message"]["reqId"].as_str().map(str::to_string);

        let parsed = parse_message(&input)
            .unwrap_or_else(|err| panic!("{name}: failed to parse: {err}"));
        assert_eq!(parsed, expected, "{name}: parsed message differs");

        if fixture["canonical"] == Value::Bool(true) {
            let encoded = expected.encode().unwrap();
            assert_eq!(
                String::from_utf8_lossy(&encoded),
                String::from_utf8_lossy(&input),
                "{name}: encoding differs from the fixture"
            );
            assert_eq!(encoded, input, "{name}: encoding differs from the fixture");
        } else {
            let canonical = parsed.encode().unwrap();
            assert_ne!(
                canonical, input,
                "{name}: expected a non-canonical fixture to re-encode differently"
            );
            let reparsed = parse_message(&canonical).unwrap();
            assert_eq!(reparsed, expected, "{name}: re-parsed message differs");
            assert_eq!(
                reparsed.encode().unwrap(),
                canonical,
                "{name}: canonical encoding is not stable"
            );
        }

        let is_client = expected.message_type().is_client_type();
        match parse_client_message(&input) {
            Ok(_) => assert!(is_client, "{name}: parse_client_message accepted it"),
            Err(err) => {
                assert!(!is_client, "{name}: parse_client_message rejected it");
                assert_eq!(err.req_id, expected_req_id, "{name}: client req-id");
            }
        }
        let is_server = expected.message_type().is_server_type();
        match parse_server_message(&input) {
            Ok(_) => assert!(is_server, "{name}: parse_server_message accepted it"),
            Err(err) => {
                assert!(!is_server, "{name}: parse_server_message rejected it");
                assert_eq!(err.req_id, expected_req_id, "{name}: server req-id");
            }
        }

        let head_end = input.windows(2).position(|w| w == b"\n\n").unwrap();
        assert!(head_end > 0, "{name}: fixture has no head");
        for i in 0..=head_end + 1 {
            assert!(
                parse_message(&input[..i]).is_err(),
                "{name}: parsed when truncated to {i} bytes"
            );
        }
    }
}

#[test]
fn invalid_fixtures() {
    let manifest = manifest();
    for fixture in manifest["invalid"].as_array().unwrap() {
        let name = fixture["name"].as_str().unwrap();
        let input = read_fixture(fixture["file"].as_str().unwrap());
        let expected_req_id = fixture["reqId"].as_str().map(str::to_string);
        let results = [
            ("parse_message", parse_message(&input).err()),
            ("parse_client_message", parse_client_message(&input).err()),
            ("parse_server_message", parse_server_message(&input).err()),
        ];
        for (parser, err) in results {
            let err = err.unwrap_or_else(|| panic!("{name}: {parser} accepted an invalid message"));
            assert!(!err.message.is_empty(), "{name}: {parser} empty message");
            assert_eq!(err.req_id, expected_req_id, "{name}: {parser} req-id");
        }
    }
}
