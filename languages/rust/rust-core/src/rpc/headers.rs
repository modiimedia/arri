use std::fmt;

/// The headers that map to fields of specific message types, in canonical order. They cannot be used
/// as custom headers.
pub const RESERVED_HEADERS: [&str; 8] = [
    "req-id",
    "content-type",
    "accept",
    "client-version",
    "msg-id",
    "last-msg-id",
    "heartbeat-interval",
    "reason",
];

/// Header keys starting with this prefix are reserved for transport bindings (e.g. the HTTP
/// binding's `arri-connection-id`). They cannot be used as custom headers.
pub const BINDING_HEADER_PREFIX: &str = "arri-";

/// Whether a lowercase header key is one of [`RESERVED_HEADERS`]
#[inline]
pub fn is_reserved_header(lowercase_key: &str) -> bool {
    matches!(
        lowercase_key,
        "req-id"
            | "content-type"
            | "accept"
            | "client-version"
            | "msg-id"
            | "last-msg-id"
            | "heartbeat-interval"
            | "reason"
    )
}

/// Whether a lowercase header key starts with [`BINDING_HEADER_PREFIX`]
#[inline]
pub fn is_binding_header(lowercase_key: &str) -> bool {
    lowercase_key.starts_with(BINDING_HEADER_PREFIX)
}

/// Whether `key` is one or more HTTP token characters. Header keys are case-insensitive and are
/// encoded lowercase.
#[inline]
pub fn is_valid_header_key(key: &str) -> bool {
    !key.is_empty() && key.bytes().all(is_token_byte)
}

#[inline]
fn is_token_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric()
        || matches!(
            b,
            b'!' | b'#'
                | b'$'
                | b'%'
                | b'&'
                | b'\''
                | b'*'
                | b'+'
                | b'.'
                | b'^'
                | b'_'
                | b'`'
                | b'|'
                | b'~'
                | b'-'
        )
}

/// Whether `value` only contains printable ASCII characters (0x20-0x7E) and tabs
#[inline]
pub fn is_valid_header_value(value: &str) -> bool {
    value.bytes().all(is_valid_head_byte)
}

#[inline]
pub(crate) fn is_valid_head_byte(b: u8) -> bool {
    b == b'\t' || (0x20..=0x7e).contains(&b)
}

/// Removes leading and trailing spaces and tabs
#[inline]
pub fn trim_header_value(value: &str) -> &str {
    value.trim_matches(|c| c == ' ' || c == '\t')
}

/// A header key or value that breaks Arri's header rules
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvalidHeaderError {
    pub key: String,
    pub message: String,
}

impl fmt::Display for InvalidHeaderError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl std::error::Error for InvalidHeaderError {}

/// The custom headers of a message.
///
/// Enforces Arri's header rules:
///
/// - keys are case-insensitive and are stored lowercase
/// - keys must be HTTP token characters
/// - reserved keys ([`RESERVED_HEADERS`]) and binding keys (`arri-*`) can't be used
/// - values have leading and trailing spaces and tabs removed
/// - values may only contain printable ASCII characters and tabs
///
/// Headers keep the order they were added in, which is the order they're encoded in.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Headers {
    entries: Vec<(String, String)>,
}

impl Headers {
    #[inline]
    pub fn new() -> Self {
        Self::default()
    }

    /// Creates headers from key/value pairs, in order. Fails on the first invalid pair. A key that
    /// appears more than once has its values joined with `", "`.
    pub fn from_pairs<K: AsRef<str>, V: AsRef<str>>(
        pairs: impl IntoIterator<Item = (K, V)>,
    ) -> Result<Self, InvalidHeaderError> {
        let mut headers = Self::new();
        for (key, value) in pairs {
            headers.append(key.as_ref(), value.as_ref())?;
        }
        Ok(headers)
    }

    #[inline]
    fn index_of(&self, lowercase_key: &str) -> Option<usize> {
        self.entries.iter().position(|(key, _)| key == lowercase_key)
    }

    /// The value of a header, if present
    pub fn get(&self, key: &str) -> Option<&str> {
        self.index_of(&key.to_ascii_lowercase())
            .map(|i| self.entries[i].1.as_str())
    }

    pub fn contains(&self, key: &str) -> bool {
        self.index_of(&key.to_ascii_lowercase()).is_some()
    }

    /// Sets a header, replacing any existing value
    pub fn set(&mut self, key: &str, value: &str) -> Result<(), InvalidHeaderError> {
        let (key, value) = validate_header(key, value)?;
        match self.index_of(&key) {
            Some(i) => self.entries[i].1 = value.to_string(),
            None => self.entries.push((key, value.to_string())),
        }
        Ok(())
    }

    /// Adds a value to a header. If the header already exists the values are joined with `", "`.
    pub fn append(&mut self, key: &str, value: &str) -> Result<(), InvalidHeaderError> {
        let (key, value) = validate_header(key, value)?;
        match self.index_of(&key) {
            Some(i) => {
                let existing = &mut self.entries[i].1;
                existing.push_str(", ");
                existing.push_str(value);
            }
            None => self.entries.push((key, value.to_string())),
        }
        Ok(())
    }

    /// Sets every header of `other`, replacing existing values
    pub fn merge(&mut self, other: &Headers) {
        for (key, value) in &other.entries {
            match self.index_of(key) {
                Some(i) => self.entries[i].1.clone_from(value),
                None => self.entries.push((key.clone(), value.clone())),
            }
        }
    }

    pub fn remove(&mut self, key: &str) -> Option<String> {
        let i = self.index_of(&key.to_ascii_lowercase())?;
        Some(self.entries.remove(i).1)
    }

    #[inline]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    #[inline]
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Every header as a lowercase key and its value, in order
    pub fn iter(&self) -> impl Iterator<Item = (&str, &str)> {
        self.entries.iter().map(|(k, v)| (k.as_str(), v.as_str()))
    }

    /// Adds a header that was already validated and normalized, and isn't present yet
    #[inline]
    pub(crate) fn push_validated(&mut self, lowercase_key: String, value: String) {
        self.entries.push((lowercase_key, value));
    }
}

impl<'a> IntoIterator for &'a Headers {
    type Item = (&'a str, &'a str);
    type IntoIter = std::iter::Map<
        std::slice::Iter<'a, (String, String)>,
        fn(&'a (String, String)) -> (&'a str, &'a str),
    >;
    fn into_iter(self) -> Self::IntoIter {
        self.entries.iter().map(|(k, v)| (k.as_str(), v.as_str()))
    }
}

fn validate_header<'v>(key: &str, value: &'v str) -> Result<(String, &'v str), InvalidHeaderError> {
    if !is_valid_header_key(key) {
        return Err(InvalidHeaderError {
            key: key.to_string(),
            message: format!(
                "Invalid header key {key:?}. Header keys may only contain valid HTTP token characters."
            ),
        });
    }
    let key = key.to_ascii_lowercase();
    if is_reserved_header(&key) {
        return Err(InvalidHeaderError {
            message: format!("{key:?} is a reserved header and cannot be used as a custom header."),
            key,
        });
    }
    if is_binding_header(&key) {
        return Err(InvalidHeaderError {
            message: format!(
                "{key:?} cannot be used as a custom header. Header keys starting with {BINDING_HEADER_PREFIX:?} are reserved for transport bindings."
            ),
            key,
        });
    }
    let value = trim_header_value(value);
    if !is_valid_header_value(value) {
        return Err(InvalidHeaderError {
            message: format!(
                "Invalid value for header {key:?}. Header values may only contain printable ASCII characters and tabs."
            ),
            key,
        });
    }
    Ok((key, value))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_lowercased_and_values_trimmed() {
        let mut headers = Headers::new();
        headers.set("X-Foo", "  bar\t").unwrap();
        assert_eq!(headers.get("x-foo"), Some("bar"));
        assert_eq!(headers.get("X-FOO"), Some("bar"));
        assert_eq!(headers.iter().collect::<Vec<_>>(), vec![("x-foo", "bar")]);
    }

    #[test]
    fn append_joins_values() {
        let mut headers = Headers::from_pairs([("a", "1"), ("A", "2")]).unwrap();
        assert_eq!(headers.get("a"), Some("1, 2"));
        headers.set("a", "3").unwrap();
        assert_eq!(headers.get("a"), Some("3"));
    }

    #[test]
    fn rejects_reserved_binding_and_invalid_headers() {
        let mut headers = Headers::new();
        assert!(headers.set("req-id", "1").is_err());
        assert!(headers.set("Content-Type", "x").is_err());
        assert!(headers.set("arri-connection-id", "1").is_err());
        assert!(headers.set("bad key", "1").is_err());
        assert!(headers.set("", "1").is_err());
        assert!(headers.set("x-ok", "caf\u{e9}").is_err());
        assert!(headers.set("x-ok", "a\nb").is_err());
        assert!(headers.is_empty());
    }

    #[test]
    fn merge_overrides() {
        let mut a = Headers::from_pairs([("x-a", "1"), ("x-b", "2")]).unwrap();
        let b = Headers::from_pairs([("x-b", "3"), ("x-c", "4")]).unwrap();
        a.merge(&b);
        assert_eq!(
            a.iter().collect::<Vec<_>>(),
            vec![("x-a", "1"), ("x-b", "3"), ("x-c", "4")]
        );
    }
}
