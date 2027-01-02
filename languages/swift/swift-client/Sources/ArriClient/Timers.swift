import Foundation

/// A connection that has been silent this many heartbeat intervals is treated as dead
public let arriMissedHeartbeatsBeforeDead: UInt64 = 2

/// How long a connection with no calls in progress stays open unless told otherwise
public let arriDefaultIdleTimeoutMs = 60_000

private func now() -> UInt64 {
    return DispatchTime.now().uptimeNanoseconds
}

/// Notices a connection that has gone silent. Start it with the heartbeat interval the server
/// announced, and touch it whenever anything arrives from the server.
final class HeartbeatWatchdog: @unchecked Sendable {
    private struct State {
        var lastTouched: UInt64 = 0
        var timeoutNs: UInt64 = 0
        var task: Task<Void, Never>?
    }

    private let state = Locked(State())
    private let onSilent: @Sendable (_ silentForMs: UInt64) -> Void

    init(onSilent: @escaping @Sendable (_ silentForMs: UInt64) -> Void) {
        self.onSilent = onSilent
    }

    /// Does nothing if `intervalMs` isn't above zero
    func start(intervalMs: UInt64?) {
        guard let intervalMs = intervalMs, intervalMs > 0 else { return }
        let timeoutNs = intervalMs * arriMissedHeartbeatsBeforeDead * 1_000_000
        let task = Task { [weak self] in
            var sleepNs = timeoutNs
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: sleepNs)
                guard let self = self, !Task.isCancelled else { return }
                let elapsed = now() &- self.state.withLock { $0.lastTouched }
                if elapsed >= timeoutNs {
                    self.state.withLock { $0.task = nil; $0.timeoutNs = 0 }
                    self.onSilent(timeoutNs / 1_000_000)
                    return
                }
                sleepNs = timeoutNs - elapsed
            }
        }
        let previous = state.withLock { s -> Task<Void, Never>? in
            let previous = s.task
            s.lastTouched = now()
            s.timeoutNs = timeoutNs
            s.task = task
            return previous
        }
        previous?.cancel()
    }

    func touch() {
        state.withLock { s in
            if s.timeoutNs > 0 { s.lastTouched = now() }
        }
    }

    func stop() {
        let task = state.withLock { s -> Task<Void, Never>? in
            let task = s.task
            s.task = nil
            s.timeoutNs = 0
            return task
        }
        task?.cancel()
    }
}

/// Closes a connection once it has had no calls in progress for its timeout. Start it when the last
/// call ends, and stop it when a call starts.
final class IdleTimer: @unchecked Sendable {
    private let timeoutMs: Int?
    private let onIdle: @Sendable (_ idleForMs: Int) -> Void
    private let task = Locked<Task<Void, Never>?>(nil)

    /// `timeoutMs` is `nil` to never close idle connections
    init(timeoutMs: Int?, onIdle: @escaping @Sendable (_ idleForMs: Int) -> Void) {
        self.timeoutMs = timeoutMs
        self.onIdle = onIdle
    }

    /// Reads an idle timeout option: `nil` means the default, `.disabled` keeps idle connections open
    static func timeoutMs(_ option: ArriTimeout?) -> Int? {
        switch option {
        case .none: return arriDefaultIdleTimeoutMs
        case .disabled: return nil
        case .milliseconds(let ms): return max(ms, 0)
        }
    }

    func start() {
        guard let timeoutMs = timeoutMs else { return }
        let onIdle = self.onIdle
        let newTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeoutMs) * 1_000_000)
            if Task.isCancelled { return }
            onIdle(timeoutMs)
        }
        let previous = task.withLock { t -> Task<Void, Never>? in
            let previous = t
            t = newTask
            return previous
        }
        previous?.cancel()
    }

    func stop() {
        let previous = task.withLock { t -> Task<Void, Never>? in
            let previous = t
            t = nil
            return previous
        }
        previous?.cancel()
    }
}
