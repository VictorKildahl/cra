import Foundation

/// Differences of clock reads for the performance recorder's own costs.
public enum PerfClock {
    /// The time from `start` to `end`, or 0 when the clock read lower the second time. A thread's CPU clock did, by up
    /// to 2 µs, and the wrapped difference (nearly 2^64) overflowed the next addition: the watchdog thread trapped
    /// after weeks of running (0.1.59).
    public static func elapsed(from start: UInt64, to end: UInt64) -> UInt64 {
        end >= start ? end - start : 0
    }
}
