import Foundation

/// How evenly a ⌘S slide's frames came (logged as "sidebar slide timing" for the sidebar-slide scenarios): a frame
/// is late when it comes more than half an interval after the one before, so the display showed the last one twice.
public struct SlideFramePacing: Equatable, Sendable {
    public private(set) var frames = 0
    public private(set) var late = 0
    /// The longest gap between two frames, in seconds.
    public private(set) var worstGap: TimeInterval = 0
    /// The longest a frame's own work took (moving the sidebar, laying out the pages), in seconds.
    public private(set) var worstStep: TimeInterval = 0
    private var last: TimeInterval?

    public init() {}

    /// One display-link frame at `frame` (its timestamp) on a display refreshing every `interval`, whose work took `step`.
    public mutating func record(frame: TimeInterval, interval: TimeInterval, step: TimeInterval) {
        frames += 1
        worstStep = max(worstStep, step)
        if let last {
            let gap = frame - last
            worstGap = max(worstGap, gap)
            if interval > 0, gap > interval * 1.5 { late += 1 }
        }
        last = frame
    }
}
