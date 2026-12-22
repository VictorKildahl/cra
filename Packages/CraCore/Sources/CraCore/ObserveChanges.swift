import Dispatch
import Observation
import os

/// Calls `apply` with what `read` returns now, then again whenever that value changes, for as
/// long as the app runs. Observation reports a change on every write to a stored property, and
/// SidebarStore.settings is one struct: an observer of `settings.httpsOnly` fires on any settings
/// write. Unchanged values stop here, so a side effect (a Chromium preference) runs only for a
/// real change, not on every write during onboarding or at quit (#36).
@MainActor
public func observeChanges<Value: Equatable>(of read: @escaping @MainActor () -> Value,
                                             apply: @escaping @MainActor (Value) -> Void) {
    var last: Value?
    func track() {
        let value = withObservationTracking(read) {
            Task { @MainActor in track() }
        }
        if value != last {
            last = value
            apply(value)
        }
    }
    track()
}

/// `observeChanges` for what a view or window follows: it ends with `owner`. The plain one goes on for as long as `read`
/// reads something observable, so a closed window's went on forever, holding what `read` captured.
@MainActor
public func observeChanges<Owner: AnyObject, Value: Equatable>(for owner: Owner, of read: @escaping @MainActor (Owner) -> Value,
                                                              apply: @escaping @MainActor (Owner, Value) -> Void) {
    var last: Value?
    func track(_ owner: Owner) {
        let value = withObservationTracking { read(owner) } onChange: { [weak owner] in
            Task { @MainActor in if let owner { track(owner) } }
        }
        if value != last {
            last = value
            apply(owner, value)
        }
    }
    track(owner)
}

/// Keeps at most one `withObservationTracking` registration armed per view and coalesces
/// invalidations onto the next main-queue turn. External redraws (timers, hover, scroll) run
/// `read` without stacking a duplicate observer while one is already armed; pass `rearm: true`
/// when an external property changes which `@Observable` objects `read` accesses, so stale
/// callbacks from the replaced registration are dropped via `generation`.
@MainActor
public final class ObservationGate {
    private struct State: Sendable {
        var observing = false
        var generation: UInt64 = 0
        var queued = false
        var dispatchToken: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    @discardableResult
    public func track<T>(_ read: () -> T,
                         rearm: Bool = false,
                         onChange: @escaping @MainActor () -> Void) -> T {
        let generation: UInt64? = state.withLock { s in
            s.queued = false
            if s.observing && !rearm { return nil }
            s.observing = true
            s.generation &+= 1
            return s.generation
        }
        guard let generation else { return read() }
        return withObservationTracking(read) { [weak self] in
            guard let self else { return }
            let token: UInt64? = self.state.withLock { s in
                guard s.generation == generation else { return nil }
                s.observing = false
                guard !s.queued else { return nil }
                s.queued = true
                s.dispatchToken &+= 1
                return s.dispatchToken
            }
            guard let token else { return }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let run = self.state.withLock { s -> Bool in
                        guard s.queued, s.dispatchToken == token else { return false }
                        s.queued = false
                        return true
                    }
                    if run { onChange() }
                }
            }
        }
    }

    public func schedule(_ run: @escaping @MainActor () -> Void) {
        let token: UInt64? = state.withLock { s in
            guard !s.queued else { return nil }
            s.queued = true
            s.dispatchToken &+= 1
            return s.dispatchToken
        }
        guard let token else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let shouldRun = self.state.withLock { s -> Bool in
                    guard s.queued, s.dispatchToken == token else { return false }
                    s.queued = false
                    return true
                }
                if shouldRun { run() }
            }
        }
    }
}
