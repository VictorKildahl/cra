import AppKit

/// Sidebar hover curves fitted to Arc 1.177 at 120 Hz (see arc-reverse-engineering.md).
@MainActor
enum SidebarHoverFade {
    case field, button, tabRowButton, space

    static let key = "sidebarHover"

    func animation(_ path: String, from: Any, to: Any) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: path)
        fade.fromValue = from
        fade.toValue = to
        fade.duration = SidebarHoverTiming.control
        switch self {
        case .field:
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        case .button:
            fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.62, 0, 0.82, 1)
        case .tabRowButton:
            fade.duration = SidebarHoverTiming.tabRowButton
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        case .space:
            // Arc's dock fades slower than its other hovers (PR #1694).
            fade.duration = SidebarHoverTiming.spaceDock
            let c = SidebarHoverTiming.spaceDockCurve
            fade.timingFunction = CAMediaTimingFunction(controlPoints: Float(c.x1), Float(c.y1), Float(c.x2), Float(c.y2))
        }
        return fade
    }

    static func fill(_ color: CGColor, on layer: CALayer?, fade: SidebarHoverFade? = nil) {
        guard let layer, layer.backgroundColor != color else { return }
        let animate = fade != nil && !ReduceMotion.isOn
        let shown = animate ? layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? NSColor.clear.cgColor : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: key)
        layer.backgroundColor = color
        if let fade, let shown, shown != color {
            // Transparent endpoints keep the same hue as the visible fill.
            let start = shown.alpha == 0 ? color.copy(alpha: 0) ?? shown : shown
            let end = color.alpha == 0 ? shown.copy(alpha: 0) ?? color : color
            layer.add(fade.animation("backgroundColor", from: start, to: end), forKey: key)
        }
        CATransaction.commit()
    }
}
