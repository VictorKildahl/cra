import AppKit

/// A decorative background. The host control owns input, accessibility and its content layers.
@MainActor
final class SidebarControlGlass {
    static var isSupported: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return true }
        #endif
        return false
    }

    static func opacity(in settings: AppSettings) -> CGFloat? {
        guard isSupported, settings.liquidGlassSidebarControls, !ReduceTransparency.shared.isOn else { return nil }
        let percent = AppSettings.clampedSidebarGlassOpacity(settings.sidebarGlassOpacity)
        return percent > 0 ? CGFloat(percent / 100) : nil
    }

    private(set) var background: NSView?

    func show(in host: NSView, opacity: CGFloat, dark: Bool, tint: NSColor? = nil) {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass: GlassBackground
            if let existing = background as? GlassBackground {
                glass = existing
            } else {
                glass = GlassBackground(frame: host.bounds)
                glass.style = .clear
                glass.cornerRadius = host.layer?.cornerRadius ?? 0
                glass.autoresizingMask = [.width, .height]
                glass.setAccessibilityElement(false)
                glass.wantsLayer = true
                // Below the host's badge, hover and magnifier layers as well as its subviews.
                glass.layer?.zPosition = -0.5
                background = glass
            }
            if glass.superview !== host {
                host.addSubview(glass, positioned: .below, relativeTo: nil)
            }
            if glass.alphaValue != opacity { glass.alphaValue = opacity }
            let appearance: NSAppearance.Name = dark ? .darkAqua : .aqua
            if glass.appearance?.name != appearance { glass.appearance = NSAppearance(named: appearance) }
            if glass.tintColor != tint { glass.tintColor = tint }
        }
        #endif
    }

    func fit(to frame: CGRect) {
        if background?.frame != frame { background?.frame = frame }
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
