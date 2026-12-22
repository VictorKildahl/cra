import AppKit

/// The docked sidebar's ground, drawn in the floating sidebar's panel under the space's colour where the docked sidebar
/// lays it on Arc's macOS Dark grey (SidebarBackdrop.floatingGround, #1304): the same behind-window capture with its
/// filters, the black dim and the white lift as ShellView's, or only the dim and the lift for the flat inactive look.
/// The panel's own material showed through instead, kept active, and came out about 10 levels lighter than Arc's.
final class FloatingSidebarGround: NSView {
    /// No substitute colour (#1461): this capture shares the window's backdrop group, and when the window's blur changed
    /// shape as a swipe settled (strips around a page card to one), the window server re-resolved the group and the ground
    /// drew AppKit's flat grey meanwhile, for seconds on a busy Mac (3E3B3A to 636261). Without it the ground keeps its blur.
    /// The window's own capture keeps the substitute colour, which it needs while it isn't live (#83).
    ///
    /// Drawn in the browser window (#1927), what is behind the window is the desktop, and the sidebar took the wallpaper's
    /// colour, not the page's (#2276): there it captures what the window draws under the sidebar, as the command bar's
    /// material does (OverlayGround, #2286). In a panel of its own the browser window is behind it, page and all.
    private let capture: CALayer? = {
        let c = ShellView.makeBehindWindowCapture()
        c?.setValue(false, forKey: "allowsSubstituteColor")
        if OverlayGround.material(drawnInWindow: FloatingSidebarController.inWindow) == .withinWindow {
            c?.setValue(false, forKey: "windowServerAware")
            c?.setValue(nil, forKey: "groupName")
        }
        return c
    }()
    private let dim = CALayer()
    private let lift = CALayer()
    /// Whether its capture draws AppKit's flat substitute colour while the window server resolves it (#1461); nil without one.
    var substitutesWhileResolving: Bool? {
        capture.map { ($0.value(forKey: "allowsSubstituteColor") as? Bool) ?? false }
    }
    /// What its capture blurs, for the readout (#2276): "behind" its window, "within" it, or "none" without a capture.
    var captureReadout: String {
        capture.map { ($0.value(forKey: "windowServerAware") as? Bool) == true ? OverlayGround.behindWindow.rawValue : OverlayGround.withinWindow.rawValue } ?? "none"
    }
    /// cra://debug?floatingSidebarCapture: what its capture blurs and whether it is drawn now.
    var captureLine: String { "capture=\(captureReadout) drawn=\(drawn == nil ? 0 : 1)" }
    /// What it draws now, for cra.log and the readout.
    private(set) var drawn: SidebarBackdrop?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        dim.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(dim)
        layer?.addSublayer(lift)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Whether it can draw `backdrop` by itself: a capture needs CABackdropLayer and CAFilter.
    func canDraw(_ backdrop: SidebarBackdrop) -> Bool { backdrop.source == .none || capture != nil }

    func draw(_ backdrop: SidebarBackdrop?) {
        guard drawn != backdrop else { return }
        drawn = backdrop
        isHidden = backdrop == nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let backdrop {
            let live = backdrop.source == .blur
            layer?.removeAnimation(forKey: Self.baseKey)
            layer?.backgroundColor = SidebarBackdrop.floatingGroundBase(live: live, settled: baseSettled) > 0 ? Self.base : nil
            if let capture, live != (capture.superlayer != nil) {
                if live { layer?.insertSublayer(capture, at: 0) } else { capture.removeFromSuperlayer() }
            }
            dim.opacity = Float(backdrop.dim)
            lift.backgroundColor = NSColor(white: 1, alpha: backdrop.liftTop).cgColor
        } else {
            layer?.backgroundColor = nil
            capture?.removeFromSuperlayer()
        }
        CATransaction.commit()
    }

    /// PR #1608: a panel coming out can reach the screen before its behind-window capture has drawn, and the page's
    /// text showed through it sharp. An opaque dark base under the capture (not a cover over it) hides that while the
    /// panel comes out. Once it is out the base goes (#1689): left on, it hid the capture's blurred page, and the panel
    /// was flat grey where Arc's is tinted by the page behind it. This calibrated ground isn't the Translucent sidebar's.
    private static let base = NSColor(white: 0.05, alpha: 1).cgColor
    private static let baseKey = "resolvingBase"
    /// Whether the panel is out and the base has gone (SidebarBackdrop.floatingGroundBase).
    private(set) var baseSettled = false
    private var baseGeneration = 0

    /// For cra.log and the readout: 1 while the base is under the capture.
    var baseReadout: Int { layer?.backgroundColor == nil ? 0 : 1 }
    /// When the last reveal put the base back, and how long into that reveal it was gone, fade included (#1689).
    private var baseHeldAt: CFTimeInterval?
    private(set) var baseGoneAfter: Double?

    /// The panel is coming out: the base goes back under a live capture, which may not have drawn yet.
    func holdBase() {
        baseGeneration &+= 1
        baseSettled = false
        baseHeldAt = CACurrentMediaTime()
        baseGoneAfter = nil
        guard let drawn else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.removeAnimation(forKey: Self.baseKey)
        layer?.backgroundColor = SidebarBackdrop.floatingGroundBase(live: drawn.source == .blur, settled: false) > 0 ? Self.base : nil
        CATransaction.commit()
    }

    /// The panel is coming out: the base fades once its capture has had `SidebarBackdrop.floatingGroundBaseHold` to draw.
    func releaseBase() {
        let generation = baseGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + SidebarBackdrop.floatingGroundBaseHold) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.baseGeneration == generation else { return }
                self.settleBase(fade: SidebarBackdrop.floatingGroundBaseFade)
            }
        }
    }

    /// Takes the base away, over `fade` seconds (0: at once).
    func settleBase(fade: Double) {
        baseSettled = true
        if let held = baseHeldAt { baseGoneAfter = CACurrentMediaTime() - held + max(0, fade) }
        guard let layer, let from = layer.backgroundColor else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.backgroundColor = nil
        if fade > 0 {
            let animation = CABasicAnimation(keyPath: "backgroundColor")
            animation.fromValue = from
            animation.toValue = from.copy(alpha: 0)
            animation.duration = fade
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: Self.baseKey)
        }
        CATransaction.commit()
    }

    private static let shadeKey = "spaceShade"

    func cancelShadeAnimation() {
        for layer in [dim, lift] { layer.removeAnimation(forKey: Self.shadeKey) }
    }

    /// The material is already the destination in the layer model. Settle only
    /// the black and white shades, without swapping the live blur source.
    func settleShade(from: SidebarBackdrop, velocity: Double) {
        cancelShadeAnimation()
        guard let to = drawn, from.source == to.source, from != to else { return }
        func add(_ layer: CALayer, key: String, from: Any, to: Any) {
            let spring = CASpringAnimation(perceptualDuration: LibrarySwipe.response, bounce: 0)
            spring.initialVelocity = velocity
            spring.duration = spring.settlingDuration
            spring.keyPath = key
            spring.fromValue = from
            spring.toValue = to
            layer.add(spring, forKey: Self.shadeKey)
        }
        if from.dim != to.dim { add(dim, key: "opacity", from: from.dim, to: to.dim) }
        if from.liftTop != to.liftTop {
            add(lift, key: "backgroundColor", from: NSColor(white: 1, alpha: from.liftTop).cgColor,
                to: NSColor(white: 1, alpha: to.liftTop).cgColor)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [capture, dim, lift].compactMap({ $0 }) { l.frame = bounds }
        if let capture { roundCapture(capture) }
        CATransaction.commit()
    }

    /// The floating sidebar's corners one by one (#2275), nil for one radius. The capture is a backdrop, which an
    /// ancestor's mask (the sidebar's per-corner one) doesn't clip, only an ancestor's corner radius and its own mask:
    /// without its own it showed the sidebar's least corner past a rounder one.
    var cornerRadii: WindowCorners? {
        didSet { if cornerRadii != oldValue { needsLayout = true } }
    }

    private func roundCapture(_ c: CALayer) {
        if let r = cornerRadii {
            c.cornerCurve = .continuous
            LayerCorners.apply(c, radii: r, flipped: isFlipped)
        } else if LayerCorners.hasMask(c) || c.cornerRadius != 0 {
            c.mask = nil
            c.cornerRadius = 0
        }
    }
    /// For the readout: whether the capture is clipped to `cornerRadii` (or there is none to clip).
    var captureRounded: Bool {
        guard let capture, let r = cornerRadii, Set([r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]).count > 1 else { return true }
        return LayerCorners.hasMask(capture) && capture.mask?.frame == capture.bounds
    }
}
