use std::fmt;

/// The kind of a procedure. See "Overview" in the Arri RPC spec.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum RpcKind {
    /// One input, one output
    Unary,
    /// One input, a stream of outputs
    OutStream,
    /// A stream of inputs, one output
    InStream,
    /// A stream of inputs and a stream of outputs
    DuplexStream,
}

impl RpcKind {
    /// Every kind, in the order the spec lists them
    pub const ALL: [RpcKind; 4] = [
        RpcKind::Unary,
        RpcKind::OutStream,
        RpcKind::InStream,
        RpcKind::DuplexStream,
    ];

    /// The kind's name in the app definition (e.g. `out_stream`)
    pub const fn as_str(self) -> &'static str {
        match self {
            RpcKind::Unary => "unary",
            RpcKind::OutStream => "out_stream",
            RpcKind::InStream => "in_stream",
            RpcKind::DuplexStream => "duplex_stream",
        }
    }

    pub fn parse(input: &str) -> Option<RpcKind> {
        RpcKind::ALL.into_iter().find(|kind| kind.as_str() == input)
    }

    /// Whether the procedure's input is a stream
    #[inline]
    pub const fn has_input_stream(self) -> bool {
        matches!(self, RpcKind::InStream | RpcKind::DuplexStream)
    }

    /// Whether the procedure's output is a stream
    #[inline]
    pub const fn has_output_stream(self) -> bool {
        matches!(self, RpcKind::OutStream | RpcKind::DuplexStream)
    }

    const fn describe(self) -> &'static str {
        match self {
            RpcKind::Unary => "a unary procedure",
            RpcKind::OutStream => "an output stream",
            RpcKind::InStream => "an input stream",
            RpcKind::DuplexStream => "a bidirectional stream",
        }
    }
}

impl fmt::Display for RpcKind {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// The data of the `UNIMPLEMENTED` error for a call on a transport that doesn't carry its kind. See
/// "Choosing a Transport" in the Arri RPC spec.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnsupportedKindData {
    /// The transport the call was made on
    pub transport: String,
    pub kind: RpcKind,
    /// The server's transports that do carry this kind, in its order of preference
    pub available_transports: Vec<String>,
}

/// The message of the `UNIMPLEMENTED` error for a call on a transport that doesn't carry its kind.
/// Servers and clients in every language use the same wording.
pub fn unsupported_kind_message(rpc_name: &str, data: &UnsupportedKindData) -> String {
    let quoted: Vec<String> = data
        .available_transports
        .iter()
        .map(|t| format!("{t:?}"))
        .collect();
    let alternatives = if quoted.is_empty() {
        "None of the server's transports carry it.".to_string()
    } else {
        format!("It's available over {}.", join_with_and(&quoted))
    };
    format!(
        "{rpc_name:?} is {}, which the server doesn't serve over {:?}. {alternatives}",
        data.kind.describe(),
        data.transport
    )
}

fn join_with_and(items: &[String]) -> String {
    match items {
        [] => String::new(),
        [only] => only.clone(),
        [init @ .., last] => format!("{} and {last}", init.join(", ")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unsupported_kind_wording() {
        let data = UnsupportedKindData {
            transport: "http".to_string(),
            kind: RpcKind::InStream,
            available_transports: vec!["ws".to_string()],
        };
        assert_eq!(
            unsupported_kind_message("chat.send", &data),
            r#""chat.send" is an input stream, which the server doesn't serve over "http". It's available over "ws"."#
        );
        let data = UnsupportedKindData {
            available_transports: vec!["a".into(), "b".into(), "c".into()],
            ..data
        };
        assert!(unsupported_kind_message("x", &data).ends_with(r#"over "a", "b" and "c"."#));
    }
}
