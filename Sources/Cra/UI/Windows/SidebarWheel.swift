import AppKit

extension NSEvent {
    /// The lines this scroll event pages by over the sidebar (`WheelSpaceSwitch.sidebarLines`), nil for one that
    /// scrolls the list or belongs to a swipe.
    var sidebarWheelLines: CGFloat? {
        WheelSpaceSwitch.sidebarLines(precise: hasPreciseScrollingDeltas, phased: !phase.isEmpty || !momentumPhase.isEmpty,
                                      scrollingDX: scrollingDeltaX, scrollingDY: scrollingDeltaY, lineDX: deltaX,
                                      shift: modifierFlags.contains(.shift))
    }
}
