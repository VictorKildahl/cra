import AppKit

/// A decorative background. The host control owns input, accessibility and its content layers.
@MainActor
final class SidebarControlGlass {
    // Outline between the selection fill (-1) and glass (-0.5), with a lighter copy above the bezel.
    static let outlineZ: CGFloat = -0.75
    static let outlineAccent: Float = 0.52

    static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    static func opacity(in settings: AppSettings) -> CGFloat? {
        let opacity = settings.effectiveSidebarGlassOpacity(supported: isSupported, reduceTransparency: ReduceTransparency.shared.isOn)
        return opacity.map { CGFloat($0) }
    }

    /// Glass style ▸ Clear (ClearGlass) is on and drawable.
    static func isClear(in settings: AppSettings) -> Bool {
        settings.clearGlass(supported: isSupported, reduceTransparency: ReduceTransparency.shared.isOn)
    }

    /// The open tab row's glass: none under Clear glass, where the rows stay rows (Selected tab glow lights them).
    static func rowOpacity(in settings: AppSettings) -> CGFloat? {
        isClear(in: settings) ? nil : opacity(in: settings)
    }

    private(set) var background: NSView?

    /// `regular`: macOS' blurred glass for behind text (the command bar, #2433), instead of the controls' clear one.
    func show(in host: NSView, opacity: CGFloat, dark: Bool, tint: NSColor? = nil, cornerRadius: CGFloat? = nil, regular: Bool = false) {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass: GlassBackground
            if let existing = background as? GlassBackground {
                glass = existing
            } else {
                glass = GlassBackground(frame: host.bounds)
                glass.autoresizingMask = [.width, .height]
                glass.setAccessibilityElement(false)
                glass.wantsLayer = true
                // Below the host's badge, hover and magnifier layers as well as its subviews.
                glass.layer?.zPosition = -0.5
                background = glass
            }
            if glass.superview !== host {
                host.addSubview(glass, positioned: .below, relativeTo: nil)
                // A glass kept from another host, or from before this one was resized, comes back at its old size.
                glass.frame = host.bounds
            }
            let style: NSGlassEffectView.Style = regular ? .regular : .clear
            if glass.style != style { glass.style = style }
            let radius = cornerRadius ?? host.layer?.cornerRadius ?? 0
            if glass.cornerRadius != radius { glass.cornerRadius = radius }
            if glass.alphaValue != opacity { glass.alphaValue = opacity }
            let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
            if glass.appearance?.name != appearance { glass.appearance = NSAppearance(named: appearance) }
            if glass.tintColor != tint { glass.tintColor = tint }
        }
        #endif
    }

    /// "clear" or "regular" as drawn, "none" without glass (cra://debug?commandBarGlass).
    var styleReadout: String {
        #if compiler(>=6.2)
        if #available(macOS 26, *), let glass = background as? GlassBackground { return glass.style == .regular ? "regular" : "clear" }
        #endif
        return "none"
    }

    func fit(to frame: CGRect) {
        guard let background, background.frame != frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        background.frame = frame
        CATransaction.commit()
    }

    func remove() {
        background?.removeFromSuperview()
        background = nil
    }
}

#if compiler(>=6.2)
@available(macOS 26, *)
private final class GlassBackground: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif
