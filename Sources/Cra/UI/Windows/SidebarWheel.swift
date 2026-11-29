import AppKit

extension NSEvent {
    /// Horizontal wheel movement in the line units used by WheelSpaceSwitch.
    var sidebarWheelLines: CGFloat? {
        guard phase.isEmpty, momentumPhase.isEmpty, abs(scrollingDeltaX) > abs(scrollingDeltaY) else { return nil }
        // Smoothers send pixel deltas without gesture phases. AppKit's deltaX gives their
        // line equivalent, so small frames add up to the same flick as a regular wheel.
        return hasPreciseScrollingDeltas ? deltaX : scrollingDeltaX
    }
}
