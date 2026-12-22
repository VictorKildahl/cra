import AppKit
import QuartzCore

/// Rounds a layer's corners each by its own radius (#1819). A CALayer has one `cornerRadius`; where the corners differ
/// (macOS 27, a window by a rounded screen corner) the layer keeps the least of them and a mask of four overlapping
/// quarters, each rounded only at its own corner with the layer's curve, cuts the rounder ones. Where they are all the
/// same (every window up to macOS 26) it is the layer's own `cornerRadius` and `maskedCorners`, as before, and no mask.
enum LayerCorners {
    /// The mask put on a layer here, so a caller can tell it from its own (a page's reveal mask).
    final class Mask: CALayer {}

    static let all: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

    static func hasMask(_ layer: CALayer) -> Bool { layer.mask is Mask }

    /// `radii` as seen on screen, on the `corners` that round; `flipped` when the layer's MinY edge is the top
    /// (a flipped view's layer).
    static func apply(_ layer: CALayer, radii: WindowCorners, corners: CACornerMask = all, flipped: Bool) {
        let bits: [(CACornerMask, Double)] = [
            (flipped ? .layerMinXMinYCorner : .layerMinXMaxYCorner, radii.topLeft),
            (flipped ? .layerMaxXMinYCorner : .layerMaxXMaxYCorner, radii.topRight),
            (flipped ? .layerMinXMaxYCorner : .layerMinXMinYCorner, radii.bottomLeft),
            (flipped ? .layerMaxXMaxYCorner : .layerMaxXMinYCorner, radii.bottomRight),
        ]
        let shown = bits.filter { corners.contains($0.0) }
        let least = CGFloat(shown.map(\.1).min() ?? Double(layer.cornerRadius))
        if layer.cornerRadius != least { layer.cornerRadius = least }
        if layer.maskedCorners != corners { layer.maskedCorners = corners }
        guard Set(shown.map(\.1)).count > 1 else {
            if layer.mask is Mask { layer.mask = nil }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = (layer.mask as? Mask) ?? Mask()
        mask.frame = layer.bounds
        if mask.sublayers?.count != 4 {
            mask.sublayers = (0..<4).map { _ in
                let q = CALayer()
                q.backgroundColor = NSColor.black.cgColor
                return q
            }
        }
        // Each quarter reaches 1 pt past the middle, so they overlap and no seam shows between them.
        let w = layer.bounds.width, h = layer.bounds.height
        let qw = min(w, w / 2 + 1), qh = min(h, h / 2 + 1)
        for (q, (bit, r)) in zip(mask.sublayers ?? [], bits) {
            let maxX = bit.contains(.layerMaxXMinYCorner) || bit.contains(.layerMaxXMaxYCorner)
            let maxY = bit.contains(.layerMinXMaxYCorner) || bit.contains(.layerMaxXMaxYCorner)
            q.frame = CGRect(x: maxX ? w - qw : 0, y: maxY ? h - qh : 0, width: qw, height: qh)
            q.cornerCurve = layer.cornerCurve
            q.maskedCorners = bit
            q.cornerRadius = corners.contains(bit) ? CGFloat(r) : 0
        }
        if layer.mask !== mask { layer.mask = mask }
        CATransaction.commit()
    }

    /// A rounded rect with each corner its own radius (circular arcs, for a shadow and its cut-out), corners as seen on
    /// screen; `flipped` when y grows down.
    static func path(_ r: CGRect, radii: WindowCorners, flipped: Bool) -> CGPath {
        func c(_ v: Double) -> CGFloat { min(CGFloat(max(v, 0)), r.width / 2, r.height / 2) }
        // Bottom and top as AppKit's y-up has them.
        let bl = c(flipped ? radii.topLeft : radii.bottomLeft), br = c(flipped ? radii.topRight : radii.bottomRight)
        let tl = c(flipped ? radii.bottomLeft : radii.topLeft), tr = c(flipped ? radii.bottomRight : radii.topRight)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX + bl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - br, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + br), radius: br)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - tr))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - tr, y: r.maxY), radius: tr)
        p.addLine(to: CGPoint(x: r.minX + tl, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - tl), radius: tl)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + bl))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + bl, y: r.minY), radius: bl)
        p.closeSubpath()
        return p
    }
}

/// The window's corners on macOS 27, one by one (#1819): a view over the whole window whose corners are concentric with
/// the window's, so at no inset each comes out as the window's own corner there, the rounder one by a rounded screen
/// corner included. It draws nothing and takes no clicks; the shell lays the pages out again when the corners change.
@available(macOS 27.0, *)
final class WindowCornerProbe: NSView {
    var onChange: (() -> Void)?

    override var cornerConfiguration: NSViewCornerConfiguration? { .corners(radius: .containerConcentric) }

    override func viewDidChangeEffectiveCornerRadii() {
        super.viewDidChangeEffectiveCornerRadii()
        onChange?()
    }

    var corners: WindowCorners? {
        effectiveCornerRadii.map {
            WindowCorners(topLeft: Double($0.topLeft), topRight: Double($0.topRight), bottomLeft: Double($0.bottomLeft),
                          bottomRight: Double($0.bottomRight))
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}
