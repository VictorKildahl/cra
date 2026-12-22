import AppKit

/// A view with a hover shade it sets from mouseEntered and mouseExited, which also asks where the pointer is when
/// AppKit sends neither (#1546): a tracking area rebuilt with the pointer inside, the view moved under a resting
/// pointer by the sidebar's slide or a list's scroll. `PointerHover.sweep` re-checks every such view under a view.
@MainActor
protocol PointerHovering: NSView {
    /// Where the pointer hovers it, in its own coordinates: the part of its bounds that shows unless it says otherwise.
    var pointerHoverRect: NSRect { get }
    /// Whether its shade counts only while Cra is active (a tracking area with `.activeInActiveApp`).
    var pointerHoverNeedsActiveApp: Bool { get }
    /// Whether it shows its hover now, for scenarios (`cra://debug?hovered=`).
    var pointerHovered: Bool { get }
    /// The pointer is, or isn't, over it, as a check found without an event.
    func pointerHoverChecked(_ inside: Bool)
}

extension PointerHovering {
    /// Its bounds, clipped by what of it shows: some views here report a visible rect as big as the window.
    var pointerHoverRect: NSRect { PointerInside.hoverRect(bounds: bounds, visible: visibleRect) }
    var pointerHoverNeedsActiveApp: Bool { false }

    /// Its tracking area, rebuilt from scratch: `.assumeInside` when the pointer is in it already, so the mouseExited
    /// comes when it leaves, and the shade set from the pointer at once. `rect` .zero with `.inVisibleRect` follows
    /// the visible rect, as these views' areas did.
    func trackPointer(rect: NSRect = .zero, options extra: NSTrackingArea.Options = [.activeAlways, .inVisibleRect]) {
        for t in trackingAreas where t.owner === self { removeTrackingArea(t) }
        let inside = PointerHover.inside(self)
        var options: NSTrackingArea.Options = [.mouseEnteredAndExited]
        options.formUnion(extra)
        if inside { options.insert(.assumeInside) }
        addTrackingArea(NSTrackingArea(rect: rect, options: options, owner: self, userInfo: nil))
        pointerHoverChecked(inside)
    }

    /// Its shade from where the pointer is now.
    func recheckPointer() { pointerHoverChecked(PointerHover.inside(self)) }
}

@MainActor
enum PointerHover {
    /// Where the pointer is in a window's coordinates. Scenarios put it somewhere of their own
    /// (`cra://debug?hoverPointer=`), so a check runs without moving the real one. A test copy behind other apps
    /// (CRA_TEST_BACKGROUND) takes the real pointer only while it's the active app (screen scenarios): otherwise
    /// wherever the pointer rests on this Mac would hover whatever of the copy's window sits under it. A scenario that
    /// never moves the real pointer (CRA_TEST_IGNORE_POINTER) has none at all, active or not: a pointer resting over
    /// the toolbar hovered its buttons into the toolbar-split-pane snapshot (12 Dec 2026).
    static var pointer: (NSWindow) -> NSPoint = realPointer { didSet { scenarioPointer = true } }
    /// A scenario put the pointer somewhere of its own (`hoverPointer=`): it stands for someone using Cra, so views
    /// whose hover needs Cra active hover the test copy behind other apps too (#1765).
    private(set) static var scenarioPointer = false
    static func useRealPointer() { pointer = realPointer; scenarioPointer = false }
    static let realPointer: (NSWindow) -> NSPoint = { w in
        ignoresPointer || testBackground && !NSApp.isActive ? NSPoint(x: -100_000, y: -100_000) : w.mouseLocationOutsideOfEventStream
    }
    private static let testBackground = ProcessInfo.processInfo.environment["CRA_TEST_BACKGROUND"] == "1"
    static let ignoresPointer = ProcessInfo.processInfo.environment["CRA_TEST_IGNORE_POINTER"] == "1"

    /// A test copy with no pointer (CRA_TEST_IGNORE_POINTER) drops AppKit's own entered, exited and moved events too:
    /// a pane's toolbar laid out under the resting real pointer got its mouseEntered and showed its hover buttons in
    /// the toolbar-split-pane snapshot. Scenarios hover with cra://debug?hover= and hoverPointer=, which need neither.
    private static var ignoredPointerEvents: Any?
    static func ignoreRealPointerEventsInTests() {
        guard ignoresPointer, ignoredPointerEvents == nil else { return }
        ignoredPointerEvents = NSEvent.addLocalMonitorForEvents(matching: [.mouseEntered, .mouseExited, .mouseMoved]) { _ in nil }
        CraLog.note("hover: the real pointer is ignored (CRA_TEST_IGNORE_POINTER)")
    }

    static func inside(_ view: PointerHovering) -> Bool {
        guard let w = view.window else { return false }
        return PointerInside.hovered(pointer: view.convert(pointer(w), from: nil), rect: view.pointerHoverRect,
                                     shown: w.isVisible && !view.isHiddenOrHasHiddenAncestor,
                                     appActive: NSApp.isActive || scenarioPointer, needsActiveApp: view.pointerHoverNeedsActiveApp)
    }

    /// Every hover view under `root` re-checks the pointer: after the sidebar's slide, as a list scrolls.
    static func sweep(_ root: NSView) {
        if let v = root as? PointerHovering { v.recheckPointer() }
        for s in root.subviews { sweep(s) }
    }

    /// The window's views and its child windows' (the floating sidebar, the Library's panels).
    static func sweep(window: NSWindow?) {
        guard let window else { return }
        if let root = window.contentView?.superview ?? window.contentView { sweep(root) }
        for child in window.childWindows ?? [] { sweep(window: child) }
    }

    /// A scroll view's rows re-check the pointer as they scroll under it (Library ▸ Archive, Downloads, Media).
    static func followScrolling(_ scroll: NSScrollView) -> NSObjectProtocol {
        scroll.contentView.postsBoundsChangedNotifications = true
        return NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView,
                                                      queue: .main) { [weak scroll] _ in
            MainActor.assumeIsolated { if let doc = scroll?.documentView { sweep(doc) } }
        }
    }
}
