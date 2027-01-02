//! A Server-Sent Events parser that follows the WHATWG parsing rules: `\n`, `\r\n`, and `\r` all end
//! a line, lines starting with `:` are comments, and an event is only dispatched if it has a `data`
//! line.

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SseEvent {
    pub event: Option<String>,
    pub id: Option<String>,
    /// The `data` lines joined with `\n`
    pub data: Vec<u8>,
}

/// Parses an event stream incrementally. Feed it chunks as they arrive.
#[derive(Debug, Default)]
pub struct SseParser {
    buffer: Vec<u8>,
    /// Where to continue looking for a line end, so long lines aren't scanned over and over
    scanned: usize,
    event: Option<String>,
    id: Option<String>,
    data: Vec<u8>,
    has_data: bool,
}

impl SseParser {
    pub fn new() -> Self {
        Self::default()
    }

    /// Adds a chunk and returns the events it completes
    pub fn push(&mut self, chunk: &[u8], events: &mut Vec<SseEvent>) {
        self.buffer.extend_from_slice(chunk);
        let mut line_start = 0;
        let mut i = self.scanned;
        while i < self.buffer.len() {
            match self.buffer[i] {
                b'\n' => {
                    self.line(line_start, i, events);
                    i += 1;
                    line_start = i;
                }
                b'\r' => {
                    // a trailing \r may be the first half of \r\n. Wait for more input
                    if i + 1 == self.buffer.len() {
                        break;
                    }
                    self.line(line_start, i, events);
                    i += if self.buffer[i + 1] == b'\n' { 2 } else { 1 };
                    line_start = i;
                }
                _ => i += 1,
            }
        }
        self.buffer.drain(..line_start);
        self.scanned = i - line_start;
    }

    fn line(&mut self, start: usize, end: usize, events: &mut Vec<SseEvent>) {
        let line = &self.buffer[start..end];
        if line.is_empty() {
            if self.has_data {
                events.push(SseEvent {
                    event: self.event.take(),
                    id: self.id.clone(),
                    data: std::mem::take(&mut self.data),
                });
            }
            self.event = None;
            self.data.clear();
            self.has_data = false;
            return;
        }
        if line[0] == b':' {
            return;
        }
        let (field, mut value) = match line.iter().position(|&b| b == b':') {
            Some(colon) => (&line[..colon], &line[colon + 1..]),
            None => (line, &line[line.len()..]),
        };
        if value.first() == Some(&b' ') {
            value = &value[1..];
        }
        match field {
            b"event" => self.event = Some(String::from_utf8_lossy(value).into_owned()),
            b"data" => {
                if self.has_data {
                    self.data.push(b'\n');
                }
                self.data.extend_from_slice(value);
                self.has_data = true;
            }
            // ids with NUL are ignored, as the SSE spec says
            b"id" if !value.contains(&0) => {
                self.id = Some(String::from_utf8_lossy(value).into_owned());
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse_all(input: &str, chunk_size: usize) -> Vec<SseEvent> {
        let mut parser = SseParser::new();
        let mut events = Vec::new();
        for chunk in input.as_bytes().chunks(chunk_size) {
            parser.push(chunk, &mut events);
        }
        events
    }

    fn event(event: Option<&str>, id: Option<&str>, data: &str) -> SseEvent {
        SseEvent {
            event: event.map(str::to_string),
            id: id.map(str::to_string),
            data: data.as_bytes().to_vec(),
        }
    }

    #[test]
    fn parses_every_line_ending_in_any_chunking() {
        for delimiter in ["\n", "\r\n", "\r"] {
            let input = [
                "id: 1",
                "data: hello world",
                "",
                "data: hello",
                "data: world",
                "event: STREAM_END",
                "",
                ": comment",
                "event: ignored",
                "",
                "id: 4",
                "",
            ]
            .join(delimiter);
            for chunk_size in [1, 2, 3, 7, 1000] {
                assert_eq!(
                    parse_all(&input, chunk_size),
                    vec![
                        event(None, Some("1"), "hello world"),
                        event(Some("STREAM_END"), Some("1"), "hello\nworld"),
                    ],
                    "delimiter {delimiter:?}, chunk size {chunk_size}"
                );
            }
        }
    }

    #[test]
    fn empty_data_lines_dispatch_events() {
        assert_eq!(
            parse_all("event: HEARTBEAT\ndata:\n\n", 4),
            vec![event(Some("HEARTBEAT"), None, "")]
        );
    }
}
