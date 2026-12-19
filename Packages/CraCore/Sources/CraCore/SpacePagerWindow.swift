import CoreGraphics

/// Pure index math for lazy space column mounting and visibility in SpacePagerView.
public enum SpacePagerWindow {
    /// Indices of columns to materialize: focused space and immediate neighbors, plus every page
    /// between `origin` and `index` during a swipe or jump, with a minimum window of three spaces.
    public static func materializedRange(count: Int, index: Int, origin: CGFloat) -> ClosedRange<Int> {
        guard count > 0 else { return 0...0 }
        let clampedIndex = min(count - 1, max(0, index))
        let lo = max(0, min(min(clampedIndex - 1, Int(floor(origin))), count - 3))
        let hi = min(count - 1, max(max(clampedIndex + 1, Int(ceil(origin))), 2))
        return lo...max(lo, hi)
    }

    /// Indices whose glass controls should stay prepared during rest, swipe, or settle.
    public static func glassPages(index: Int, origin: CGFloat) -> ClosedRange<Int> {
        min(index - 1, Int(floor(origin)))...max(index + 1, Int(ceil(origin)))
    }

    /// Indices whose lists must stay synced and laid out now. Immediate neighbors stay synced at
    /// rest so the first swipe frame does no catch-up or layout; spaces beyond them stay lazy
    /// until a swipe or jump brings them into range, when every crossed column is included.
    public static func visiblePages(count: Int, index: Int, origin: CGFloat, moving: Bool) -> ClosedRange<Int> {
        guard count > 0 else { return 0...0 }
        let clampedIndex = min(count - 1, max(0, index))
        let lo = moving ? min(clampedIndex - 1, Int(floor(origin))) : clampedIndex - 1
        let hi = moving ? max(clampedIndex + 1, Int(ceil(origin))) : clampedIndex + 1
        let clampedLo = max(0, lo)
        let clampedHi = min(count - 1, hi)
        return clampedLo...max(clampedLo, clampedHi)
    }

    /// Valid page indices crossed when moving from `fromPage` to `toIndex`.
    public static func crossedRange(count: Int, fromPage: CGFloat, toIndex: Int) -> ClosedRange<Int>? {
        guard count > 0 else { return nil }
        let lo = max(0, min(toIndex, Int(floor(fromPage))))
        let hi = min(count - 1, max(toIndex, Int(ceil(fromPage))))
        guard lo <= hi else { return nil }
        return lo...hi
    }
}
