import AppKit

/// The docked sidebar's ground, drawn in the floating sidebar's panel under the space's colour where the docked sidebar
/// lays it on Arc's macOS Dark grey (SidebarBackdrop.floatingGround, #1304): the same behind-window capture with its
/// filters, the black dim and the white lift as ShellView's, or only the dim and the lift for the flat inactive look.
/// The panel's own material showed through instead, kept active, and came out about 10 levels lighter than Arc's.
final class FloatingSidebarGround: NSView {
    private let capture = ShellView.makeBehindWindowCapture()
    private let dim = CALayer()
    private let lift = CALayer()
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
        drawn = backdrop
        isHidden = backdrop == nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let backdrop {
            let live = backdrop.source == .blur
            if let capture, live != (capture.superlayer != nil) {
                if live { layer?.insertSublayer(capture, at: 0) } else { capture.removeFromSuperlayer() }
            }
            dim.opacity = Float(backdrop.dim)
            lift.backgroundColor = NSColor(white: 1, alpha: backdrop.liftTop).cgColor
        } else {
            capture?.removeFromSuperlayer()
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [capture, dim, lift].compactMap({ $0 }) { l.frame = bounds }
        CATransaction.commit()
    }
}
