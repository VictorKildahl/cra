import AppKit

/// Arc's feedback at the sidebar's right edge for a swipe past the last space (NewSpaceSwipe,
/// Arc's `EdgeFeedbackView`): a strip that clips a "+" disc coming in from past the edge and a soft
/// bulge of the sidebar's ink behind it. The ring tracks the list. On an uncommitted lift,
/// the disc and bulge spring back to the edge.
@MainActor
final class NewSpacePlusView: NSView {
    private let bulge = CAGradientLayer()
    private let disc = CALayer()
    private let fill = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let plus = CAShapeLayer()
    private var spring = NewSpaceSwipe.Spring()
    private var lastStep: CFTimeInterval = 0
    private var releaseOffset: (() -> CGFloat)?
    private var link: CADisplayLink?
    private var activated = false
    private static let creationExit = "creationExit"
    var isDark = true { didSet { if isDark != oldValue { applyLook(animated: false) } } }
    /// The sidebar's text colour, which the bulge is a wash of.
    var ink: NSColor = .white { didSet { applyInk() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        // Arc's layer: radial, from its centre to its rim, the rim clear.
        bulge.type = .radial
        bulge.startPoint = CGPoint(x: 0.5, y: 0.5)
        bulge.endPoint = CGPoint(x: 0, y: 1)
        bulge.opacity = 0
        let side = NewSpaceSwipe.disc
        let box = CGRect(x: 0, y: 0, width: side, height: side)
        disc.bounds = box
        // 3 pt of shade under the disc.
        disc.shadowColor = NSColor.black.cgColor
        disc.shadowOpacity = 0.2
        disc.shadowRadius = 3
        disc.shadowOffset = CGSize(width: 0, height: 1.5)
        disc.opacity = 0
        fill.path = CGPath(ellipseIn: box, transform: nil)
        // The ring starts at the top and runs counter-clockwise, its line inside the disc's edge.
        let circle = CGMutablePath()
        circle.addArc(center: CGPoint(x: side / 2, y: side / 2), radius: side / 2 - NewSpaceSwipe.ring / 2,
                      startAngle: -.pi / 2, endAngle: -.pi / 2 - 2 * .pi, clockwise: true)
        ring.path = circle
        ring.fillColor = nil
        ring.cornerRadius = side / 2
        ring.masksToBounds = true
        ring.lineCap = .round
        ring.strokeEnd = 0
        let arm = NewSpaceSwipe.glyph / 2, mid = side / 2
        let cross = CGMutablePath()
        cross.move(to: CGPoint(x: mid - arm, y: mid)); cross.addLine(to: CGPoint(x: mid + arm, y: mid))
        cross.move(to: CGPoint(x: mid, y: mid - arm)); cross.addLine(to: CGPoint(x: mid, y: mid + arm))
        plus.path = cross
        plus.fillColor = nil
        plus.lineWidth = NewSpaceSwipe.glyphStroke
        plus.lineCap = .round
        for l in [fill, ring, plus] { l.frame = box; disc.addSublayer(l) }
        layer?.addSublayer(bulge)
        layer?.addSublayer(disc)
        isHidden = true
        applyLook(animated: false)
        applyInk()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        place()
    }

    func show(overscroll: CGFloat) {
        stopFollowing()
        layer?.removeAnimation(forKey: Self.creationExit)
        spring = NewSpaceSwipe.Spring(value: Double(NewSpaceSwipe.shown(overscroll: overscroll)))
        isHidden = overscroll == 0
        update(overscroll: overscroll)
    }

    private func stopFollowing() {
        link?.invalidate()
        link = nil
        releaseOffset = nil
    }

    /// Once the fingers lift, read the displacement of the list's existing settle spring.
    func settle(following offset: @escaping () -> CGFloat) {
        guard window != nil, !isHidden else { return show(overscroll: 0) }
        releaseOffset = offset
        guard link == nil else { return }
        lastStep = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Once the ring has committed, the new page can hold the main thread while it is built.
    /// Send the disc's exit to Core Animation so it can leave as the new page arrives.
    func finishForCreation() {
        guard !isHidden, let layer else { return }
        stopFollowing()
        let slide = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
        slide.fromValue = 0
        slide.toValue = bounds.width
        slide.duration = 0.1
        slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
        slide.fillMode = .forwards
        slide.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.layer?.animation(forKey: Self.creationExit) != nil else { return }
                self.show(overscroll: 0)
            }
        }
        layer.add(slide, forKey: Self.creationExit)
        CATransaction.commit()
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        spring.advance(toward: 0, by: now - lastStep)
        lastStep = now
        let offset = releaseOffset?() ?? 0
        if offset == 0, spring.isSettled(on: 0) { show(overscroll: 0) } else { update(overscroll: offset) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, link != nil { show(overscroll: 0) }
    }

    private func update(overscroll: CGFloat) {
        place()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.strokeEnd = NewSpaceSwipe.progress(overscroll: overscroll)
        CATransaction.commit()
        let on = NewSpaceSwipe.isActivated(overscroll: overscroll)
        if on != activated {
            activated = on
            applyLook(animated: true)
            if on { pop() }
        }
    }

    private func place() {
        let v = CGFloat(spring.value)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let f = NewSpaceSwipe.discFrame(shown: v, strip: bounds.size)
        disc.position = CGPoint(x: f.midX, y: f.midY)
        disc.opacity = Float(NewSpaceSwipe.discAlpha(shown: v))
        bulge.frame = NewSpaceSwipe.bulgeFrame(shown: v, strip: bounds.size)
        bulge.opacity = Float(NewSpaceSwipe.bulgeOpacity(shown: v))
        CATransaction.commit()
    }

    private func applyInk() {
        let c = ink.withAlphaComponent(NewSpaceSwipe.bulgeAlpha)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bulge.colors = [c.cgColor, c.withAlphaComponent(0).cgColor]
        CATransaction.commit()
    }

    private func applyLook(animated: Bool) {
        let look = NewSpaceSwipe.look(activated: activated, dark: isDark)
        CATransaction.begin()
        if animated { CATransaction.setAnimationDuration(NewSpaceSwipe.popDuration) } else { CATransaction.setDisableActions(true) }
        fill.fillColor = Self.color(NewSpaceSwipe.look(activated: false, dark: isDark).fill)
        // The circle stays the same size while its stroke grows inward to meet at the centre.
        ring.lineWidth = activated ? NewSpaceSwipe.disc - NewSpaceSwipe.ring : NewSpaceSwipe.ring
        ring.strokeColor = Self.color(look.ring)
        plus.strokeColor = Self.color(look.plus)
        if !activated { plus.removeAnimation(forKey: "reveal") }
        CATransaction.commit()
    }

    /// The disc grows a little and comes back as it turns over.
    private func pop() {
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = [1, NewSpaceSwipe.pop, 1]
        a.keyTimes = [0, 0.5, 1]
        a.duration = NewSpaceSwipe.popDuration
        a.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        disc.add(a, forKey: "pop")
        // The progress plus disappears as the ring closes. Its contrasting glyph emerges in the fill.
        let reveal = CABasicAnimation(keyPath: "opacity")
        reveal.fromValue = 0
        reveal.toValue = 1
        reveal.duration = a.duration
        reveal.timingFunction = CAMediaTimingFunction(name: .easeIn)
        plus.add(reveal, forKey: "reveal")
    }

    private static func color(_ c: NewSpaceSwipe.Color) -> CGColor {
        // Arc's colours on a light sidebar are Display P3.
        NSColor(displayP3Red: c.red, green: c.green, blue: c.blue, alpha: c.alpha).cgColor
    }

    /// What it shows now, for the scenarios.
    var debugLine: String {
        func n(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }
        let shown = spring.value
        return "shown=\(String(format: "%.2f", Double(shown))) disc=\(n(disc.position.x - NewSpaceSwipe.disc / 2))"
            + " ring=\(String(format: "%.2f", Double(ring.strokeEnd))) activated=\(activated ? 1 : 0)"
            + " bulge=\(n(bulge.frame.minX)),\(n(bulge.frame.width)) hidden=\(isHidden ? 1 : 0)"
            + " ringWidth=\(n(ring.lineWidth)) ringOpacity=\(n(CGFloat(ring.opacity)))"
    }
}
