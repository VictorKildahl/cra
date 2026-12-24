import AppKit

/// The divider between two panes (Arc: SplitViewDraggerHandleView). Sits in the
/// gap, shows a pill that brightens while hovered or dragged, resizes with a pan and evens
/// the two panes beside it on a double-click.
final class SplitDraggerHandleView: NSView {
    var orientation: SplitOrientation = .horizontal { didSet { needsLayout = true; window?.invalidateCursorRects(for: self) } }
    /// Mouse moved by `delta` points along the main axis since the drag started.
    var onDrag: ((CGFloat) -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var hitOutset: CGFloat = SplitPaneLayout.Constants.handleHitOutset
    private var hitBounds: NSRect { bounds.insetBy(dx: -hitOutset, dy: -hitOutset) }

    private let pill = NSView()
    private var tracking: NSTrackingArea?
    private var dragStart: NSPoint?
    private var dragging = false
    private(set) var hovered = false

    /// The space is dark: Arc's pill is a little stronger there (SplitPaneLook.pillWhite).
    var darkSpace = false { didSet { if darkSpace != oldValue { refreshPill() } } }

    enum Style {
        static let pillThickness = CGFloat(SplitPaneLook.pillThickness)
        static let pillLength = CGFloat(SplitPaneLook.pillLength)
        static let fade: TimeInterval = 0.12
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pill.wantsLayer = true
        pill.layer?.backgroundColor = NSColor.white.cgColor
        pill.layer?.cornerRadius = Style.pillThickness / 2
        pill.alphaValue = CGFloat(SplitPaneLook.pillWhite(darkSpace: darkSpace, hovered: false))
        addSubview(pill)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let b = bounds
        if orientation == .horizontal {
            pill.frame = NSRect(x: (b.width - Style.pillThickness) / 2, y: (b.height - Style.pillLength) / 2, width: Style.pillThickness, height: Style.pillLength)
        } else {
            pill.frame = NSRect(x: (b.width - Style.pillLength) / 2, y: (b.height - Style.pillThickness) / 2, width: Style.pillLength, height: Style.pillThickness)
        }
    }

    /// The gap is narrow; accept hits a little outside it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return hitBounds.contains(p) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// The window is movable by its background; the handle must own its drags.
    override var mouseDownCanMoveWindow: Bool { false }

    private var resizeCursor: NSCursor { orientation == .horizontal ? .resizeLeftRight : .resizeUpDown }

    override func resetCursorRects() {
        addCursorRect(hitBounds, cursor: resizeCursor)
    }

    /// The page window next to us is usually the key window, so track always
    /// and set the cursor ourselves.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: hitBounds, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func cursorUpdate(with event: NSEvent) { resizeCursor.set() }
    override func mouseMoved(with event: NSEvent) { resizeCursor.set() }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        refreshPill()
        resizeCursor.set()
        // Chromium can restore the page cursor after AppKit delivers the crossing.
        // Reassert once after the next display frame, even if the pointer has stopped.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in
            guard let self, hovered, let window, window.isVisible, !isHiddenOrHasHiddenAncestor,
                  hitBounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return }
            resizeCursor.set()
        }
    }
    override func mouseExited(with event: NSEvent) { hovered = false; refreshPill(); if !dragging { NSCursor.arrow.set() } }

    /// While dragging, the cursor stays the resize cursor wherever the pointer is: the snap and the panes' minimum
    /// leave the divider behind the pointer, and the window's cursor rects would show the arrow there (#1417).
    private func holdCursor(_ on: Bool) {
        if on {
            window?.disableCursorRects()
            resizeCursor.set()
        } else {
            window?.enableCursorRects()
            window?.invalidateCursorRects(for: self)
            let p = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            (hitBounds.contains(p) ? resizeCursor : NSCursor.arrow).set()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        // A divider taken away mid-drag must not leave its window's cursor rects off.
        if dragging, newWindow !== window { window?.enableCursorRects(); dragging = false; dragStart = nil }
        super.viewWillMove(toWindow: newWindow)
    }

    /// Arc 1.177 (#1521): the pill shows all the time, faint, and brightens while the pointer is on the gap
    /// or drags it. (Arc 1.170 was noted showing it only while dragging.)
    private func refreshPill() {
        let alpha = CGFloat(SplitPaneLook.pillWhite(darkSpace: darkSpace, hovered: hovered || dragging))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Style.fade
            pill.animator().alphaValue = alpha
        }
    }

    /// `cra://debug?splitLook&pillHover=1`: the pill as the pointer on the gap shows it, without a pointer.
    func showHover(_ on: Bool) {
        hovered = on
        refreshPill()
    }

    /// What the pill shows: its size and white, for `cra://debug?splitLook`.
    var pillReadout: String {
        String(format: "pill=%.0fx%.0f white=%.2f", pill.frame.width, pill.frame.height, pill.alphaValue)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        // Window coordinates: the handle itself moves with the divider while it is dragged,
        // and in its own coordinates half the pointer's travel cancelled out.
        dragStart = event.locationInWindow
        dragging = true
        holdCursor(true)
        refreshPill()
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let p = event.locationInWindow
        // Vertical layouts stack downwards; AppKit's y grows upwards.
        let delta = orientation == .horizontal ? p.x - start.x : start.y - p.y
        onDrag?(delta)
        resizeCursor.set()
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        dragStart = nil
        holdCursor(false)
        refreshPill()
        onDragEnded?()
    }
}
