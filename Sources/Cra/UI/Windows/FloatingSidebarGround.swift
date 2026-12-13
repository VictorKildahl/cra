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
    private let capture: CALayer? = {
        let c = ShellView.makeBehindWindowCapture()
        c?.setValue(false, forKey: "allowsSubstituteColor")
        return c
    }()
    private let dim = CALayer()
    private let lift = CALayer()
    /// Whether its capture draws AppKit's flat substitute colour while the window server resolves it (#1461); nil without one.
    var substitutesWhileResolving: Bool? {
        capture.map { ($0.value(forKey: "allowsSubstituteColor") as? Bool) ?? false }
    }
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
            // A reused panel can reach the screen before its behind-window capture
            // produces a frame. Keep an opaque, dark base underneath that capture,
            // not a cover above it: a live capture still draws unchanged. This
            // calibrated ground is not used by the Translucent sidebar.
            layer?.backgroundColor = live ? NSColor(white: 0.05, alpha: 1).cgColor : nil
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
        CATransaction.commit()
    }
}
