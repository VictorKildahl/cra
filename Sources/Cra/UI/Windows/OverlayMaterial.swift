import AppKit

extension OverlayGround {
    var blending: NSVisualEffectView.BlendingMode { self == .withinWindow ? .withinWindow : .behindWindow }
}

extension NSVisualEffectView {
    /// An overlay's material (CraCore OverlayGround, #2286): drawn in the browser window, it blurs the page under it; in a
    /// window of its own, the browser window behind that. Behind-window in the browser window blurred the desktop.
    func groundForOverlay(_ overlay: NSView) {
        let mode = OverlayGround.material(drawnInWindow: overlay.inWindowPanel != nil).blending
        if blendingMode != mode { blendingMode = mode }
    }

    /// "within" or "behind": what the material blurs, for readouts.
    var groundReadout: String { (blendingMode == .withinWindow ? OverlayGround.withinWindow : .behindWindow).rawValue }
}
