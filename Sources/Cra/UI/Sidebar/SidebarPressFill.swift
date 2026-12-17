import AppKit

/// The hover fill of a sidebar button, on a layer of its own under the glyph, so a press can shrink it about its middle as
/// Arc's does (#1750, CraCore SidebarButtonPress). The view's own layer kept the fill before, where a scale would have
/// taken the glyph along and turned about the view's corner.
@MainActor
final class SidebarPressFill {
    let layer = CALayer()
    private(set) var pressed = false
    /// The window of a tab close button sets the pixel grid for the fill's vertical edges.
    weak var verticalAlignmentView: NSView?

    init(in host: NSView) {
        host.wantsLayer = true
        layer.cornerCurve = .continuous
        layer.actions = ["position": NSNull(), "bounds": NSNull(), "cornerRadius": NSNull(), "transform": NSNull()]
        host.layer?.insertSublayer(layer, at: 0)
    }

    /// Over the host's whole bounds, with its corners.
    func place(in bounds: CGRect, corner: CGFloat) {
        var fill = bounds
        if let view = verticalAlignmentView {
            let aligned = view.backingAlignedRect(bounds, options: .alignAllEdgesNearest)
            fill.origin.y = aligned.minY
            fill.size.height = aligned.height
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(origin: .zero, size: fill.size)
        layer.position = CGPoint(x: fill.midX, y: fill.midY)
        layer.cornerRadius = corner
        CATransaction.commit()
    }

    /// Held (`on`) or let go: the fill shrinks to SidebarButtonPress.fillScale or grows back, from wherever it is now.
    func press(_ on: Bool, animated: Bool = true) {
        guard on != pressed else { return }
        pressed = on
        Self.move(layer, keyPath: "transform.scale", to: SidebarButtonPress.scale(pressed: on), animated: animated)
    }

    /// Sets `keyPath` (a transform's scale or translation) to `value`, easing there over SidebarButtonPress.duration from
    /// what shows now; at once with Reduce Motion on.
    static func move(_ layer: CALayer, keyPath: String, to value: Double, animated: Bool) {
        let shown = (layer.presentation()?.value(forKeyPath: keyPath) as? NSNumber)?.doubleValue
            ?? (layer.value(forKeyPath: keyPath) as? NSNumber)?.doubleValue ?? value
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        layer.removeAnimation(forKey: keyPath)
        if animated, !ReduceMotion.isOn, shown != value {
            let a = CABasicAnimation(keyPath: keyPath)
            a.fromValue = shown
            a.toValue = value
            a.duration = SidebarButtonPress.duration
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(a, forKey: keyPath)
        }
        CATransaction.commit()
    }

    /// Scenarios (#1750): the fill's scale it is heading for.
    var debugScale: String { String(format: "%.2f", (layer.value(forKeyPath: "transform.scale") as? NSNumber)?.doubleValue ?? 1) }
}
