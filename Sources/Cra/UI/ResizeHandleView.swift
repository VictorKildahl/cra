import AppKit

/// Thin vertical strip between sidebar and content that drags the width.
final class ResizeHandleView: NSView {
    var onDrag: ((CGFloat) -> Void)?
    /// A press on the strip; `onResize` then gets the whole drag.
    var onBegin: (() -> Void)?
    /// Points from where the press began (+ wider) and the pointer's speed in points a second;
    /// called instead of `onDrag` when set (the sidebar, #287: Arc keeps the edge under the
    /// pointer, snaps at slow speeds and hides the sidebar when dragged far enough).
    var onResize: ((_ translation: CGFloat, _ speed: CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    /// A double click on the strip (the sidebar's: Arc's default width, #819). Its press starts no drag.
    var onDoubleClick: (() -> Void)?
    /// The sidebar's side: on the right a drag toward the window's left makes it wider (#464).
    var side: SidebarSide = .left
    private var lastX: CGFloat = 0
    private var startX: CGFloat = 0
    private var lastTime: TimeInterval = 0
    private var speed: CGFloat = 0
    /// A press on the strip is in progress. The shell keeps the strip in place meanwhile, even
    /// when the drag hides the sidebar: a hidden view gets no more of the drag (#287).
    private(set) var dragging = false
    private var tracking: NSTrackingArea?

    /// The window is movable by its background; this strip must own its drags.
    override var mouseDownCanMoveWindow: Bool { false }
    /// The strip's top reaches the hidden title bar's band, where AppKit (macOS 27) zooms the window for a double click on
    /// a plain view: the double click is the strip's, Arc's default width (#819), not a zoom as well (#1671).
    @objc(_opaqueRectForWindowMoveWhenInTitlebar)
    func titlebarDragExclusion() -> NSRect { bounds }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    /// A page window or the floating sidebar's panel is usually not key, so track
    /// always and set the cursor ourselves.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
    override func mouseExited(with event: NSEvent) { if !dragging { NSCursor.arrow.set() } }

    /// The pointer's x as a left-hand sidebar's drag sees it: + is wider. On the screen, not in the window: the floating
    /// sidebar's panel moves its left edge with every step of a right-hand drag, and the pointer's x in it moved with it,
    /// so the edge followed at about half the pointer's pace and jittered (#1631, nematatu).
    private func x(_ event: NSEvent) -> CGFloat {
        let onScreen = event.cgEvent?.location.x ?? window?.convertPoint(toScreen: event.locationInWindow).x ?? event.locationInWindow.x
        return side.place(dx: onScreen)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleClick {
            onDoubleClick()
            return
        }
        lastX = x(event)
        startX = lastX
        lastTime = event.timestamp
        speed = 0
        dragging = true
        onBegin?()
    }
    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let x = x(event)
        let dt = event.timestamp - lastTime
        // Smoothed like a pan recognizer's velocity, so one quick event doesn't read as a fling.
        if dt > 0 { speed = speed * 0.5 + (x - lastX) / CGFloat(dt) * 0.5 }
        if let onResize { onResize(x - startX, speed) } else { onDrag?(x - lastX) }
        lastX = x
        lastTime = event.timestamp
        NSCursor.resizeLeftRight.set()
    }
    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        onEnd?()
        superview?.needsLayout = true
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { NSCursor.arrow.set() }
    }
}
