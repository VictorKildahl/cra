import AppKit

/// Arc's handle between a page and its docked DevTools (DevToolsHandle, #1762): the strip and its dot, drawn in Arc's
/// greys for the window's appearance. Dragging it sets DevTools' size in the frontend, as dragging the frontend's own
/// divider does: the frontend keeps it within its limits, remembers it, and leaves the page its new room.
final class DevToolsHandleView: NSView {
    var split: DevToolsHandle.Split? { didSet { if split?.side != oldValue?.side { needsDisplay = true; window?.invalidateCursorRects(for: self) } } }
    private let fill = CAGradientLayer()
    private let dot = CALayer()
    /// The frontend view a drag goes to, and how far each point of it moves to reach the splitter.
    private var target: NSView?
    private var shift = CGVector.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(fill)
        layer?.addSublayer(dot)
        dot.cornerRadius = DevToolsHandle.dotDiameter / 2
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override var isFlipped: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        let dark = isDark
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let stops = DevToolsHandle.stops(dark: dark)
        // sRGB greys, as measured (the same bytes in Display P3).
        fill.colors = stops.map { CGColor(srgbRed: $0.white, green: $0.white, blue: $0.white, alpha: 1) }
        fill.locations = stops.map { NSNumber(value: $0.location) }
        // From the page's side to DevTools' (the layer's unit square has its origin at the bottom left).
        switch split?.side ?? .right {
        case .right: (fill.startPoint, fill.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
        case .left: (fill.startPoint, fill.endPoint) = (CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5))
        case .bottom: (fill.startPoint, fill.endPoint) = (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0))
        case .top: (fill.startPoint, fill.endPoint) = (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
        }
        let d = DevToolsHandle.dot(dark: dark)
        dot.backgroundColor = CGColor(srgbRed: d.white, green: d.white, blue: d.white, alpha: d.alpha)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.frame = bounds
        dot.frame = DevToolsHandle.dot(in: bounds)
        CATransaction.commit()
    }

    override func resetCursorRects() {
        guard !isHidden, let split else { return }
        addCursorRect(bounds, cursor: split.side == .right || split.side == .left ? .resizeLeftRight : .resizeUpDown)
    }

    // MARK: Dragging: DevTools' size, set in the frontend

    /// The frontend's place in the handle's superview, for DevTools' size when a drag starts.
    var frontend = CGRect.zero
    /// Sets DevTools' size (points) in the frontend, which keeps it within its limits and lays the page out again.
    var onResize: ((CGFloat) -> Void)?
    private var dragStart: (point: NSPoint, size: CGFloat)?

    override func mouseDown(with event: NSEvent) {
        guard let split else { return }
        dragStart = (event.locationInWindow, DevToolsHandle.devToolsSize(split, frontend: frontend))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let split, let start = dragStart else { return }
        let p = event.locationInWindow
        onResize?(DevToolsHandle.size(from: start.size, side: split.side, drag: CGVector(dx: p.x - start.point.x, dy: p.y - start.point.y)))
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        dragStart = nil
    }
}
