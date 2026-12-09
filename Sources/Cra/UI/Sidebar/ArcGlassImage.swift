import AppKit

/// Arc's short-handled magnifier (SidebarAddressField's measurements, #1400), for the places that show a glass before
/// an address or a search: the sidebar address field's layer, and as a template image the command bar, its search
/// rows, the toolbar address pill and the Find bar (PR #1441). SF's `magnifyingglass` reaches twice as far past the ring.
enum ArcGlassImage {
    /// Drawn and read on the main thread, as every glyph is. One image a size: the bar and the pill ask on every update.
    nonisolated(unsafe) private static var cache: [CGFloat: NSImage] = [:]

    /// The ring and the 45° handle in a `side`-point square, measured from its top left (a flipped space).
    static func path(side: CGFloat) -> CGPath {
        typealias F = SidebarAddressField
        let scale = side / CGFloat(F.glassBox)
        let c = CGFloat(F.glassRingCentre) * scale, r = CGFloat(F.glassRingRadius) * scale
        let end = CGFloat(F.glassHandleEnd) * scale
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: c - r, y: c - r, width: 2 * r, height: 2 * r))
        let start = c + r * CGFloat(0.5.squareRoot())
        path.move(to: CGPoint(x: start, y: start))
        path.addLine(to: CGPoint(x: end, y: end))
        return path
    }

    /// The stroke's width in a `side`-point square.
    static func stroke(side: CGFloat) -> CGFloat {
        CGFloat(SidebarAddressField.glassStroke) * side / CGFloat(SidebarAddressField.glassBox)
    }

    /// The glass as a `size`-point template image, tinted by the image view as the SF Symbols beside it are.
    static func image(size: CGFloat) -> NSImage {
        if let hit = cache[size] { return hit }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.addPath(path(side: size))
            cg.setLineWidth(stroke(side: size))
            cg.setLineCap(.round)
            cg.setStrokeColor(NSColor.black.cgColor)
            cg.strokePath()
            return true
        }
        image.isTemplate = true
        cache[size] = image
        return image
    }
}
