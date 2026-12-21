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

/// A page child can receive the wheel stream while the floating sidebar visually covers it.
@MainActor
enum SidebarSwipeOrigin: Equatable {
    case sidebar, coveredPage, elsewhere

    static func at(_ point: NSPoint, in source: NSWindow, sidebar: NSView, owner: NSWindow?,
                   visible: Bool, pageWindow: Bool) -> Self {
        guard visible, let sidebarWindow = sidebar.window else { return .elsewhere }
        if source === sidebarWindow {
            return sidebar.bounds.contains(sidebar.convert(point, from: nil)) ? .sidebar : .elsewhere
        }
        guard pageWindow, let owner, source.parent === owner else { return .elsewhere }
        let sidebarPoint = sidebarWindow.convertPoint(fromScreen: source.convertPoint(toScreen: point))
        return sidebar.bounds.contains(sidebar.convert(sidebarPoint, from: nil)) ? .coveredPage : .elsewhere
    }
}
