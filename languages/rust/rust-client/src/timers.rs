use std::{
    sync::Mutex,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use futures::future::{AbortHandle, Abortable};
use futures_timer::Delay;

use crate::dispatcher::spawn;

/// A connection that has been silent this many heartbeat intervals is treated as dead
pub const MISSED_HEARTBEATS_BEFORE_DEAD: u32 = 2;

/// How long a connection with no calls in progress stays open unless told otherwise
pub const DEFAULT_IDLE_TIMEOUT: Duration = Duration::from_secs(60);

/// Runs a callback once a connection has had no calls in progress for its timeout. Start it when
/// the last call ends, and stop it when a call starts.
pub(crate) struct IdleTimer {
    timeout: Option<Duration>,
    running: Mutex<Option<AbortHandle>>,
}

impl IdleTimer {
    pub fn new(timeout: Option<Duration>) -> Self {
        Self {
            timeout,
            running: Mutex::new(None),
        }
    }

    /// Does nothing if the timeout is `None`
    pub fn start(&self, on_idle: impl FnOnce(Duration) + Send + 'static) {
        self.stop();
        let Some(timeout) = self.timeout else { return };
        let (handle, registration) = AbortHandle::new_pair();
        *self.running.lock().unwrap_or_else(|e| e.into_inner()) = Some(handle);
        spawn(async move {
            let _ = Abortable::new(Delay::new(timeout), registration).await.map(|_| on_idle(timeout));
        });
    }

    pub fn stop(&self) {
        if let Some(handle) = self.running.lock().unwrap_or_else(|e| e.into_inner()).take() {
            handle.abort();
        }
    }
}

impl Drop for IdleTimer {
    fn drop(&mut self) {
        self.stop();
    }
}

/// How long to wait before reconnect attempt `attempt` (1 for the first). Doubles each time up to
/// 5 seconds, with jitter so clients that lost the same server don't all come back at once.
pub(crate) fn reconnect_delay(attempt: u32) -> Duration {
    const INITIAL_MS: u64 = 100;
    const MAX_MS: u64 = 5_000;
    let delay = INITIAL_MS
        .saturating_mul(1u64 << attempt.saturating_sub(1).min(16))
        .min(MAX_MS);
    Duration::from_millis(delay / 2 + (random_fraction() * (delay / 2) as f64) as u64)
}

/// A number in [0, 1). Only used for jitter, so it doesn't need to be good.
fn random_fraction() -> f64 {
    use std::sync::atomic::{AtomicU64, Ordering};
    static STATE: AtomicU64 = AtomicU64::new(0);
    let mut x = STATE.load(Ordering::Relaxed);
    if x == 0 {
        x = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos() as u64)
            .unwrap_or(0x9E37_79B9_7F4A_7C15)
            | 1;
    }
    // xorshift64
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    STATE.store(x, Ordering::Relaxed);
    (x >> 11) as f64 / (1u64 << 53) as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reconnect_delays_grow_and_stay_capped() {
        for _ in 0..100 {
            let first = reconnect_delay(1);
            assert!(first >= Duration::from_millis(50) && first <= Duration::from_millis(100));
            let late = reconnect_delay(30);
            assert!(late >= Duration::from_millis(2500) && late <= Duration::from_millis(5000));
        }
    }
}
