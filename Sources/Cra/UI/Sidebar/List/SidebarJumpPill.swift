import AppKit

/// Arc's button back to the open tab (CraCore's SidebarJumpButton, #1747): while the selected tab's row is scrolled
/// wholly past an edge of the list, a white disc with an arrow pointing at it stands centred 7 pt inside that edge. It
/// grows under the pointer and shrinks while pressed, its tip is the tab's title, and a click hides it and scrolls the
/// tab into view. Cra drew Dia's dark capsule with the tab's favicons here until #1747.
@MainActor
final class SidebarJumpPill: NSView {
    enum Edge { case top, bottom }

    static let inset = CGFloat(SidebarJumpButton.inset)
    static let side = CGFloat(SidebarJumpButton.diameter)
    private static func color(_ hex: UInt32) -> NSColor {
        let c = SidebarJumpButton.components(hex)
        return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
    }

    var onClick: () -> Void = {}
    private(set) var edge: Edge?
    /// The disc, a plain layer so it scales about its centre (the view's own layer stays put for AppKit).
    private let disc = CALayer()
    private let arrow = CALayer()
    private let tipAnchor = ArcTooltipAnchorView(frame: .zero)
    private var hovering = false { didSet { if hovering != oldValue { refreshScale() } } }
    private var pressing = false { didSet { if pressing != oldValue { refreshScale() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        disc.backgroundColor = Self.color(SidebarJumpButton.fill).cgColor
        disc.cornerRadius = Self.side / 2
        disc.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull()]
        arrow.contentsGravity = .center
        arrow.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        disc.addSublayer(arrow)
        layer?.addSublayer(disc)
        tipAnchor.autoresizingMask = [.width, .height]
        addSubview(tipAnchor)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.tr("Scroll to the open tab"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The button's size.
    static var size: NSSize { NSSize(width: side, height: side) }

    /// The tip the button shows: the open tab's title.
    var tip: String? { tipAnchor.text.isEmpty ? nil : tipAnchor.text }

    /// Shows the button at `edge` with the tab's title as its tip, or hides it (nil).
    func show(edge newEdge: Edge?, title: String?, animated: Bool) {
        tipAnchor.text = SidebarJumpButton.tip(tabTitle: title) ?? ""
        guard newEdge != edge else { return }
        if let newEdge { setArrow(newEdge) }
        let appearing = edge == nil
        edge = newEdge
        needsLayout = true
        if newEdge != nil {
            isHidden = false
            alphaValue = 1
            guard animated, appearing else { return }
            let layer = disc
            // In from the edge it points at, sprung: Arc's disc rises 4 pt as it scales up past its size and settles.
            layoutSubtreeIfNeeded()
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.12
            layer.add(fade, forKey: "fade")
            let grow = CASpringAnimation(perceptualDuration: 0.25, bounce: 0.3)
            grow.keyPath = "transform.scale"
            grow.fromValue = 0.75
            grow.toValue = 1
            grow.duration = grow.settlingDuration
            layer.add(grow, forKey: "grow")
            let move = CASpringAnimation(perceptualDuration: 0.25, bounce: 0.3)
            move.keyPath = "sublayerTransform"
            move.fromValue = CATransform3DMakeTranslation(0, newEdge == .top ? -4 : 4, 0)
            move.toValue = CATransform3DIdentity
            move.duration = move.settlingDuration
            self.layer?.add(move, forKey: "rise")
        } else if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.edge == nil else { return }
                    self.isHidden = true
                    self.hovering = false
                }
            }
        } else {
            isHidden = true
            hovering = false
        }
    }

    private func setArrow(_ edge: Edge) {
        let config = NSImage.SymbolConfiguration(pointSize: CGFloat(SidebarJumpButton.arrowSize), weight: .semibold)
            .applying(.init(paletteColors: [Self.color(SidebarJumpButton.arrow)]))
        guard let image = NSImage(systemSymbolName: edge == .top ? "arrow.up" : "arrow.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let scale = window?.backingScaleFactor ?? 2
        arrow.contentsScale = image.recommendedLayerContentsScale(scale)
        arrow.contents = image.layerContents(forContentsScale: arrow.contentsScale)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let edge { setArrow(edge) }
    }

    /// Hidden at once, as Arc's disc goes on the click that scrolls.
    private func hideNow() {
        edge = nil
        isHidden = true
        hovering = false
        pressing = false
    }

    private func refreshScale() {
        let layer = disc
        let s = SidebarJumpButton.scale(hovered: hovering, pressed: pressing)
        let from = (layer.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat) ?? CGFloat(s)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(s, forKeyPath: "transform.scale")
        CATransaction.commit()
        guard !ReduceMotion.isOn else { return }
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.fromValue = from
        a.toValue = s
        a.duration = pressing ? SidebarJumpButton.pressDuration : SidebarJumpButton.hoverDuration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(a, forKey: "scale")
    }

    override func layout() {
        super.layout()
        // A plain layer's anchor is its middle: it scales about its centre.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let s = Self.side
        disc.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        arrow.frame = disc.bounds
        CATransaction.commit()
        tipAnchor.frame = bounds
    }

    /// For `cra://debug?jumpButton=…` (#1747): the disc's size and scale for each pointer state, and its tip.
    func debugReadout(hover: Bool, press: Bool) -> String {
        hovering = hover
        pressing = press
        let scale = disc.value(forKeyPath: "transform.scale") as? CGFloat ?? 1
        return String(format: "edge=%@ disc %.0fpt scale %.3f fill #%06X tip=%@", edge.map { $0 == .top ? "top" : "bottom" } ?? "none",
                      Double(Self.side), Double(scale), SidebarJumpButton.fill, tip ?? "none")
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // From the pointer, also when it is already inside (#1546).
        trackPointer()
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard edge != nil, !isHidden, let superview else { return nil }
        // Only the disc, not the square around it.
        let p = convert(point, from: superview)
        return hypot(p.x - bounds.midX, p.y - bounds.midY) <= Self.side / 2 ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressing = true }
    override func mouseUp(with event: NSEvent) {
        pressing = false
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        click()
    }

    override func accessibilityPerformPress() -> Bool {
        click()
        return true
    }

    func click() {
        hideNow()
        onClick()
    }
}

extension SidebarJumpPill: PointerHovering {
    var pointerHovered: Bool { hovering }
    func pointerHoverChecked(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
    }
}
