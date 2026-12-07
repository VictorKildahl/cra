import Foundation

// Process is macOS only: CraCore builds for the iPhone too (scripts/test-cracore-ios.sh).
#if os(macOS)
/// Waits for a child process to end. Process.waitUntilExit() runs the run loop and looks again on a timer: it returned
/// about 70 ms after the child had ended, every call (macOS 27, measured 7 Dec 2026), which a live folder's plugin paid
/// on each refresh. The process's termination handler is called as soon as Foundation reaps the child.
public final class ProcessExit: @unchecked Sendable {
    private let ended = DispatchSemaphore(value: 0)

    /// Made before `process.run()`: it takes the process's termination handler.
    public init(_ process: Process) {
        process.terminationHandler = { [ended] _ in ended.signal() }
    }

    /// Returns once the process has ended (at once if it already has), as often as it's asked. Only after the process ran.
    public func wait() {
        ended.wait()
        ended.signal()
    }
}
#endif
