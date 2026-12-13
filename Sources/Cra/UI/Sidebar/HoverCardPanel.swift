import AppKit

/// Nonactivating panel for a tab card or a favorite preview. Track only the card,
/// leaving room around it for the shadow to scale with it.
class HoverCardPanel: NSPanel {
    private static let margin: CGFloat = 24
    let card = NSView()
    private let tracking: CardTrackingView
    private let anchor: CGPoint
    private let opening: (scale: CGFloat, duration: TimeInterval)
    private let closing: (scale: CGFloat, duration: TimeInterval)

    init(anchor: CGPoint, opening: (scale: CGFloat, duration: TimeInterval), closing: (scale: CGFloat, duration: TimeInterval),
         onEnter: @escaping () -> Void, onExit: @escaping () -> Void) {
        self.anchor = anchor
        self.opening = opening
        self.closing = closing
        tracking = CardTrackingView(onEnter: onEnter, onExit: onExit)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        level = .floating
        acceptsMouseMovedEvents = true
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        tracking.wantsLayer = true
        contentView = tracking
        card.wantsLayer = true
        tracking.addSubview(card)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var cardFrame: NSRect { frame.insetBy(dx: Self.margin, dy: Self.margin) }

    /// A preview can replace its contents while open. Keep the tracking area on the resized card.
    func setCardSize(_ size: NSSize) {
        let inset = Self.margin
        setContentSize(NSSize(width: size.width + 2 * inset, height: size.height + 2 * inset))
        card.frame = NSRect(origin: NSPoint(x: inset, y: inset), size: size)
        tracking.cardRect = card.frame
    }

    func place(cardTopLeft point: NSPoint) {
        setFrameTopLeftPoint(NSPoint(x: point.x - Self.margin, y: point.y + Self.margin))
    }

    /// Keep the card just above its parent. Ordering it to the front also raised the browser
    /// over the app in use when a meeting reminder appeared (#758).
    func open() {
        if let parent { order(.above, relativeTo: parent.windowNumber) } else { orderFront(nil) }
        guard let layer = card.layer else { return }
        setAnchor(layer)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        var animations: [CAAnimation] = [fade]
        if !ReduceMotion.isOn {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = opening.scale
            grow.toValue = 1
            animations.append(grow)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = opening.duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "open")
    }

    func close(animated: Bool) {
        parent?.removeChildWindow(self)
        guard animated, let layer = card.layer else { orderOut(nil); return }
        setAnchor(layer)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.orderOut(nil) }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = ReduceMotion.isOn ? 1 : closing.scale
        let group = CAAnimationGroup()
        group.animations = [fade, shrink]
        group.duration = closing.duration
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        layer.add(group, forKey: "close")
        CATransaction.commit()
    }

    private func setAnchor(_ layer: CALayer) {
        let rect = card.frame
        layer.anchorPoint = anchor
        layer.position = CGPoint(x: rect.minX + anchor.x * rect.width, y: rect.minY + anchor.y * rect.height)
    }
}

private final class CardTrackingView: NSView {
    private let onEnter: () -> Void
    private let onExit: () -> Void

    init(onEnter: @escaping () -> Void, onExit: @escaping () -> Void) {
        self.onEnter = onEnter
        self.onExit = onExit
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    var cardRect: NSRect = .zero { didSet { updateTrackingAreas() } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: cardRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onEnter() }
    override func mouseExited(with event: NSEvent) { onExit() }
}
