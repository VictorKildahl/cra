import AppKit

/// The space header's chevron (#944): drawn in a layer of its own that turns about its centre, as Arc's does. Turned
/// through the view's frameCenterRotation, AppKit moved the view's frame through the turn, and the chevron swung
/// about another point on its way (giladgd's recording); a layer set on the view itself is reset by AppKit's layout.
final class ChevronTurnView: NSView {
    var image: NSImage? { didSet { render() } }
    var contentTintColor: NSColor = .secondaryLabelColor { didSet { if contentTintColor != oldValue { render() } } }
    private let turn = CALayer()
    /// The resting angle: 0 points down, a quarter turn anticlockwise (the layer's y runs up) points right.
    private(set) var angle: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        turn.contentsGravity = .center
        turn.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "transform": NSNull()]
        layer?.addSublayer(turn)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        turn.bounds = bounds
        turn.position = CGPoint(x: bounds.midX, y: bounds.midY)
        turn.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        render()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        render()
    }

    /// Turns to `to` radians about the chevron's centre, over `duration` seconds when animated.
    func turn(to: CGFloat, duration: TimeInterval?) {
        let from = (turn.presentation()?.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? angle
        angle = to
        turn.setAffineTransform(CGAffineTransform(rotationAngle: to))
        guard let duration, from != to else { turn.removeAnimation(forKey: "turn"); return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        turn.add(a, forKey: "turn")
    }

    private func render() {
        guard let image else { turn.contents = nil; return }
        let scale = window?.backingScaleFactor ?? 2
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            self.effectiveAppearance.performAsCurrentDrawingAppearance { self.contentTintColor.set() }
            rect.fill(using: .sourceAtop)
            return true
        }
        var r = NSRect(origin: .zero, size: image.size)
        turn.contents = tinted.cgImage(forProposedRect: &r, context: nil, hints: [.ctm: AffineTransform(scale: scale)])
        turn.contentsScale = scale
    }
}
