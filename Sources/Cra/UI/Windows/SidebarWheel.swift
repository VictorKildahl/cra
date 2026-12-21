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

/// With the floating sidebar drawn in CraWindow, its divider and the page share a window.
@MainActor
struct FloatingDividerScroll {
    private weak var list: NSScrollView?

    mutating func begin(at point: NSPoint, in source: NSWindow?, sidebar: NSView, floating: Bool,
                        isDivider: (NSView) -> Bool) {
        list = nil
        guard floating, let source, sidebar.window === source,
              let frame = source.contentView?.superview,
              var hit = frame.hitTest(frame.convert(point, from: nil)), hit.isDescendant(of: sidebar) else { return }
        while hit !== sidebar {
            if isDivider(hit) {
                list = hit.enclosingScrollView
                return
            }
            guard let parent = hit.superview else { return }
            hit = parent
        }
    }

    /// Keep the native tab list's scrolling, including momentum, without redispatching through the window.
    func deliver(_ event: NSEvent, in source: NSWindow?) -> NSEvent? {
        guard let list, list.window === source, event.hasPreciseScrollingDeltas,
              !event.phase.isEmpty || !event.momentumPhase.isEmpty else { return event }
        list.scrollWheel(with: event)
        return nil
    }
}
