import Foundation
import os

/// How long the main thread works between two points where what it did reaches the screen,
/// measured from the run loop itself. A pass starts when the loop wakes up and ends where Core
/// Animation commits: before the loop goes to sleep, or when the loop returns to AppKit (exit),
/// which then handles the event it returned for, so the next pass starts there. A slept-through
/// time is never a pass, and an event, its handler, layout and commit are one pass, not several.
/// Unlike HitchMonitor it sends the main thread nothing; the cost is a clock read and an
/// uncontended lock per callback.
///
/// A long pass is seen while it lasts by a watchdog thread (2 Hz), which reports it from its own
/// thread (the main thread is the one that's stuck): once at `slowMs`, again at `hangMs`.
final class MainLoopObserver: @unchecked Sendable {
    struct Drained {
        var passes: LogHistogram
        var callbacks: Int
        /// Estimated main-thread time spent in the callbacks, and the watchdog thread's CPU time.
        var observerNs: UInt64
        var watchdogNs: UInt64
    }

    private struct Shared {
        /// When the current pass started; 0 while the run loop sleeps or before it first runs.
        var passStart: UInt64 = 0
        var passes = LogHistogram()
        var callbacks = 0
        var sampledNs: UInt64 = 0
        var sampled = 0
        var stallReportNs: UInt64 = 0
        var reportedPass: UInt64 = 0
        var reportedSlow: UInt64 = 0
        /// Until the run loop first sleeps: AppKit finishes launching (Cra's bootstrap) inside
        /// -[NSApplication run] before the loop's first pass, where no observer sees it.
        var launching = true
        var watchdogNs: UInt64 = 0
        var watchdogParked = false
        var stopped = false
    }

    /// `state` is guarded by `lock`. Both are allocated, so the lock never moves, and the callback
    /// takes it directly: in a debug build a generic `withLock` returning a tuple costs more than
    /// the work under it.
    private let lock = os_unfair_lock_t.allocate(capacity: 1)
    private let state = UnsafeMutablePointer<Shared>.allocate(capacity: 1)
    private let wakeCondition = NSCondition()
    private var paused = false
    private var observers: [CFRunLoopObserver] = []
    /// Main thread only: callbacks until the next timed one.
    private var untilTimed = MainLoopObserver.timedEvery
    /// One callback in this many is timed, for the self-cost estimate. Odd: the loop alternates
    /// wake-ups and commits, and one in 256 only ever timed the same kind.
    static let timedEvery = 255
    private let stallMs: Double
    private let slowMs: Double
    private let hangMs: Double
    private let onStall: (_ ms: Double, _ endedAt: UInt64, _ mode: String) -> Void
    private let onSlow: (_ ms: Double, _ passStart: UInt64, _ mode: String) -> Void
    private let onHang: (_ ms: Double, _ passStart: UInt64, _ mode: String) -> Void
    private let onWatch: () -> Void
    private let keepWatching: () -> Bool
    /// The watchdog thread's CPU clock (threadCPU); a test steps it back.
    private let cpuClock: () -> UInt64

    /// `onStall` runs on the main thread when a pass of `stallMs` or more ends; `onSlow` and
    /// `onHang` on the watchdog thread, once per pass that reaches `slowMs` (below `hangMs`) and
    /// `hangMs` while it still lasts; `onWatch` there at every active look (twice a second).
    init(stallMs: Double, slowMs: Double, hangMs: Double, onStall: @escaping (Double, UInt64, String) -> Void,
         onSlow: @escaping (Double, UInt64, String) -> Void, onHang: @escaping (Double, UInt64, String) -> Void,
         onWatch: @escaping () -> Void, keepWatching: @escaping () -> Bool = { false },
         cpuClock: @escaping () -> UInt64 = MainLoopObserver.threadCPU) {
        self.cpuClock = cpuClock
        self.stallMs = stallMs
        self.slowMs = slowMs
        self.hangMs = hangMs
        self.onStall = onStall
        self.onSlow = onSlow
        self.onHang = onHang
        self.onWatch = onWatch
        self.keepWatching = keepWatching
        lock.initialize(to: os_unfair_lock())
        state.initialize(to: Shared())
    }

    deinit {
        state.deinitialize(count: 1)
        state.deallocate()
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    private func withLock<R>(_ body: (inout Shared) -> R) -> R {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return body(&state.pointee)
    }

    func start() {
        guard observers.isEmpty else { return }
        // A pass starts before anyone else's observer runs and ends after everyone's: Core
        // Animation commits (layout, drawing) in a before-waiting and exit observer, and that is
        // main-thread time too. Entry and before-timers are no boundary: a loop entered or turned
        // without sleeping or committing is still the same pass (GitHub #135).
        let first: CFRunLoopActivity = [.afterWaiting]
        let last: CFRunLoopActivity = [.beforeWaiting, .exit]
        for (activities, order) in [(first, Int.min), (last, Int.max)] {
            let o = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, order) { [weak self] _, activity in
                self?.callback(activity)
            }!
            observers.append(o)
            CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
        }
        // From here (main.swift, before the run loop starts) the main thread is busy launching.
        let now = Perf.now()
        withLock { $0.passStart = now }
        let thread = Thread { [weak self] in self?.watch() }
        thread.name = "PerfWatchdog"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// Parks the 2 Hz watchdog while Cra is hidden in the background so it causes zero wakeups.
    func setPaused(_ paused: Bool) {
        wakeCondition.lock()
        let changed = self.paused != paused
        self.paused = paused
        if !paused && changed {
            withLock { $0.watchdogParked = false }
            wakeCondition.broadcast()
        }
        wakeCondition.unlock()
    }

    /// The observer goes and the watchdog ends immediately.
    func stop() {
        for o in observers { CFRunLoopObserverInvalidate(o); CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes) }
        observers = []
        withLock { $0.stopped = true; $0.passStart = 0; $0.watchdogParked = false }
        wakeCondition.lock()
        paused = false
        wakeCondition.broadcast()
        wakeCondition.unlock()
    }

    /// What was measured since the last call.
    func drain() -> Drained {
        withLock { s in
            let estimate = s.sampled > 0 ? s.sampledNs / UInt64(s.sampled) * UInt64(s.callbacks) : 0
            let d = Drained(passes: s.passes, callbacks: s.callbacks, observerNs: estimate &+ s.stallReportNs, watchdogNs: s.watchdogNs)
            s.passes = LogHistogram()
            s.callbacks = 0
            s.sampledNs = 0
            s.sampled = 0
            s.stallReportNs = 0
            s.watchdogNs = 0
            return d
        }
    }

    private func callback(_ activity: CFRunLoopActivity) {
        untilTimed -= 1
        let timed = untilTimed == 0
        if timed { untilTimed = Self.timedEvery }
        let now = Perf.now()
        let raw = activity.rawValue
        var pass = 0.0, stalled = false, shouldWake = false
        os_unfair_lock_lock(lock)
        let s = state
        s.pointee.callbacks += 1
        let launch = s.pointee.launching
        if raw == CFRunLoopActivity.afterWaiting.rawValue {
            if s.pointee.passStart == 0 { s.pointee.passStart = now }
        } else {
            // Before waiting or exit: the pass ends. After an exit AppKit goes on to handle
            // the event the loop returned for, which is the next pass; asleep, nothing is.
            let start = s.pointee.passStart
            if start != 0 {
                pass = Double(now &- start) / 1e6
                s.pointee.passes.record(pass)
                stalled = pass >= stallMs
            }
            let asleep = raw == CFRunLoopActivity.beforeWaiting.rawValue
            s.pointee.passStart = asleep ? 0 : now
            if asleep { s.pointee.launching = false }
        }
        if s.pointee.passStart != 0 && s.pointee.watchdogParked {
            s.pointee.watchdogParked = false
            shouldWake = true
        }
        os_unfair_lock_unlock(lock)
        if shouldWake {
            wakeCondition.lock()
            wakeCondition.signal()
            wakeCondition.unlock()
        }
        // Timed and multiplied out: the bookkeeping every callback does, a clock read and a lock.
        if timed {
            let cost = Perf.now() &- now
            os_unfair_lock_lock(lock)
            s.pointee.sampledNs += cost
            s.pointee.sampled += 1
            os_unfair_lock_unlock(lock)
        }
        // A stall's report is rare and costs more, so it is counted in full, never multiplied
        // out, and by the thread's CPU clock: time spent waiting or preempted in it is no cost.
        if stalled {
            let cpu = cpuClock()
            onStall(pass, now, launch ? "launch" : Self.currentMode())
            let cost = PerfClock.elapsed(from: cpu, to: cpuClock())
            withLock { $0.stallReportNs += cost }
        }
    }

    private func watch() {
        while true {
            wakeCondition.lock()
            while !withLock({ $0.stopped }) {
                if paused {
                    wakeCondition.wait()
                    continue
                }
                // Park without a polling timeout while the main run loop is asleep and no sample is pending.
                let parked = !keepWatching() && withLock { s in
                    if s.passStart == 0 {
                        s.watchdogParked = true
                        return true
                    }
                    return false
                }
                if !parked { break }
                while !paused && !withLock({ $0.stopped || !$0.watchdogParked }) {
                    wakeCondition.wait()
                }
                if !paused { break }
            }
            if withLock({ $0.stopped }) {
                wakeCondition.unlock()
                return
            }
            _ = wakeCondition.wait(until: Date(timeIntervalSinceNow: 0.5))
            let skip = paused
            wakeCondition.unlock()
            if skip { continue }
            let start = cpuClock()
            let (passStart, stopped, reported, slow, launch) = withLock {
                ($0.passStart, $0.stopped, $0.reportedPass, $0.reportedSlow, $0.launching)
            }
            if stopped { return }
            if passStart != 0, passStart != reported {
                let ms = Double(Perf.now() &- passStart) / 1e6
                let mode = { launch ? "launch" : Self.currentMode() }
                if ms >= hangMs {
                    withLock { $0.reportedPass = passStart; $0.reportedSlow = passStart }
                    onHang(ms, passStart, mode())
                } else if ms >= slowMs, passStart != slow {
                    withLock { $0.reportedSlow = passStart }
                    onSlow(ms, passStart, mode())
                }
            }
            onWatch()
            let cost = PerfClock.elapsed(from: start, to: cpuClock())
            withLock { $0.watchdogNs += cost + 2_000 }   // + the wakeup itself, about 2 µs
        }
    }

    /// The main run loop's mode right now ("none" between runs).
    static func currentMode() -> String {
        guard let mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain()) else { return "none" }
        return mode.rawValue as String
    }

    /// CPU time the calling thread has used, in nanoseconds.
    static func threadCPU() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }
}
