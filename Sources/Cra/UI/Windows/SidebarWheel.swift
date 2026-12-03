import AppKit

extension NSEvent {
    /// The lines this scroll event pages by over the sidebar (`WheelSpaceSwitch.sidebarLines`), nil for one that
    /// scrolls the list or belongs to a swipe.
    var sidebarWheelLines: CGFloat? { sidebarPagingLines(swipeOff: false) }

    /// `sidebarWheelLines` with Settings' Swipe between spaces read: off, no wheel pages (#1003).
    func sidebarPagingLines(swipeOff: Bool) -> CGFloat? {
        WheelSpaceSwitch.sidebarLines(precise: hasPreciseScrollingDeltas, phased: !phase.isEmpty || !momentumPhase.isEmpty,
                                      scrollingDX: scrollingDeltaX, scrollingDY: scrollingDeltaY, lineDX: deltaX,
                                      shift: modifierFlags.contains(.shift), swipeOff: swipeOff)
    }
}
