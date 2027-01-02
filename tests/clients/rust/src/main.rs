#[path = "test_client.g.rs"]
mod test_client;
#[path = "test_client_prefixed.g.rs"]
mod test_client_prefixed;

// The integration tests. They need the test server running (see ../../servers).
#[cfg(test)]
mod calls;
#[cfg(test)]
mod common;
#[cfg(test)]
mod models;
#[cfg(test)]
mod standalone;
#[cfg(test)]
mod streams;

fn main() {}
