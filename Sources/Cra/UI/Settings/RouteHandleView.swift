import SwiftUI

/// The handle a route in Air Traffic Control is dragged by (#258). AppKit, not a SwiftUI gesture: the hand has to stay
/// closed over the row's own field and popups, Escape has to put the row back instead of closing the sheet, and
/// SwiftUI's pointer styles need macOS 15.
final class RouteHandleView: NSView, PointerHovering {
    /// Picked up: how far below the handle's top it was pressed.
    var onLift: (CGFloat) -> Void = { _ in }
    /// How far below the press the pointer is now.
    var onMove: (CGFloat) -> Void = { _ in }
    /// Let go (true), or put back: Escape, or the row went away under the drag.
    var onEnd: (Bool) -> Void = { _ in }
    /// The pointer is over its row: the handle shows.
    var rowHovered = false { didSet { if rowHovered != oldValue { refresh() } } }

    private(set) var pointerHovered = false
    private(set) var isHeld = false
    private var press: NSPoint?
    private var escapeMonitor: Any?
    private let glyph = NSImageView()
    private let fill = Fill()

    private enum Metrics {
        /// How far the pointer moves before a press is a drag.
        static let slop: CGFloat = 2
        static let fill = NSSize(width: 22, height: 30)
    }

    /// A layer's colour, not an NSBox: a box that starts out see-through stayed undrawn when it faded in.
    private final class Fill: NSView {
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() {
            layer?.backgroundColor = SettingsPalette.selectedRow.cgColor
            layer?.cornerRadius = Design.Radius.glyphButton
            layer?.cornerCurve = .continuous
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        fill.wantsLayer = true
        fill.alphaValue = 0
        glyph.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        glyph.imageScaling = .scaleNone
        glyph.alphaValue = 0
        addSubview(fill)
        addSubview(glyph)
        _ = ArcTooltipAnchorView.attach(to: self, help: L10n.tr("Drag to change the order. The first route that matches is used."))
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// The picture and its fill are only drawn: the press and the pointer are the handle's.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func layout() {
        super.layout()
        glyph.frame = bounds
        fill.frame = NSRect(x: (bounds.width - Metrics.fill.width) / 2, y: (bounds.height - Metrics.fill.height) / 2,
                            width: Metrics.fill.width, height: Metrics.fill.height)
    }

    private func refresh() {
        let shown = rowHovered || pointerHovered || press != nil
        glyph.contentTintColor = pointerHovered || press != nil ? .labelColor : .secondaryLabelColor
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Design.Motion.hover
            glyph.animator().alphaValue = shown ? 1 : 0
            // The held row has a fill of its own.
            fill.animator().alphaValue = (pointerHovered || press != nil) && !isHeld ? 1 : 0
        }
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackPointer(options: [.activeInKeyWindow, .inVisibleRect, .cursorUpdate])
    }

    override func mouseEntered(with event: NSEvent) { pointerHoverChecked(true) }
    override func mouseExited(with event: NSEvent) { pointerHoverChecked(false) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func cursorUpdate(with event: NSEvent) { hand.set() }
    private var hand: NSCursor { press == nil ? .openHand : .closedHand }

    func pointerHoverChecked(_ inside: Bool) {
        guard inside != pointerHovered else { return }
        pointerHovered = inside
        refresh()
    }

    // MARK: The drag

    override func mouseDown(with event: NSEvent) {
        press = event.locationInWindow
        // Until the button is up, nothing the pointer passes gets to change the hand.
        window?.disableCursorRects()
        hand.set()
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press else { return }
        hand.set()
        let moved = press.y - event.locationInWindow.y
        if !isHeld {
            guard abs(moved) >= Metrics.slop else { return }
            isHeld = true
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53, let self, self.isHeld else { return event }
                self.end(dropped: false)
                return nil
            }
            // Only the height counts, and the row hasn't moved yet.
            onLift(convert(press, from: nil).y)
            refresh()
        }
        onMove(moved)
    }

    override func mouseUp(with event: NSEvent) {
        end(dropped: true)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { hand.set() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { end(dropped: false) }
        super.viewWillMove(toWindow: newWindow)
    }

    private func end(dropped: Bool) {
        guard press != nil else { return }
        press = nil
        escapeMonitor.map(NSEvent.removeMonitor)
        escapeMonitor = nil
        window?.enableCursorRects()
        NSCursor.arrow.set()
        window?.invalidateCursorRects(for: self)
        let held = isHeld
        isHeld = false
        refresh()
        if held { onEnd(dropped) }
    }

    /// For scenarios: "held, closed hand", "resting, open hand".
    var debugState: String {
        let current = NSCursor.current
        let hand = current == .closedHand ? "closed hand" : current == .openHand ? "open hand" : "no hand"
        return "\(isHeld ? "held" : "resting"), \(hand)"
    }
}

struct RouteHandle: NSViewRepresentable {
    let rowHovered: Bool
    let onLift: (CGFloat) -> Void
    let onMove: (CGFloat) -> Void
    let onEnd: (Bool) -> Void

    func makeNSView(context: Context) -> RouteHandleView { RouteHandleView() }

    func updateNSView(_ view: RouteHandleView, context: Context) {
        (view.onLift, view.onMove, view.onEnd) = (onLift, onMove, onEnd)
        view.rowHovered = rowHovered
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: RouteHandleView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// The sheet's own background, for something opaque over it: macOS tints a window with the wallpaper, a colour doesn't
/// get that and showed as a grey slab.
struct SheetBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .windowBackground
        // The sheet is a window of its own, not drawn in the browser window.
        view.blendingMode = OverlayGround.material(drawnInWindow: false).blending
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
