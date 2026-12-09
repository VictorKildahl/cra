import AppKit

/// Arc's short-handled magnifier as the command bar, the toolbar pill and the Find bar draw it (PR #1441): drawn from
/// the sidebar address field's measurements (#1400), once a size, at the size asked for, as a template image.
@main
enum ArcGlassImageTests {
    private static var checks = 0

    static func main() {
        drawnOnceASize()
        shortHandledGlass()
        print("ArcGlassImage: \(checks) checks passed")
    }

    /// The bar refreshes its glyph on every keystroke and the pill on every hover: the same image comes back.
    private static func drawnOnceASize() {
        let twelve = ArcGlassImage.image(size: 12)
        expect(twelve.isTemplate, "template, so the image view's tint colours it")
        expect(twelve.size == NSSize(width: 12, height: 12), "12 pt asked, 12 pt drawn: \(twelve.size)")
        expect(ArcGlassImage.image(size: 12) === twelve, "the second ask is the cached image")
        let fourteen = ArcGlassImage.image(size: 14)
        expect(fourteen !== twelve && fourteen.size.width == 14, "each size its own image")
    }

    /// The ink is a ring with a handle that ends just past it, inside the square, at every size the app asks for.
    private static func shortHandledGlass() {
        for size in [12.0, 13, 14] as [CGFloat] {
            let scale: CGFloat = 4
            let px = Int(size * scale)
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                             bytesPerRow: 0, bitsPerPixel: 0) else { return expect(false, "bitmap") }
            rep.size = NSSize(width: size, height: size)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            ArcGlassImage.image(size: size).draw(in: NSRect(x: 0, y: 0, width: size, height: size))
            NSGraphicsContext.restoreGraphicsState()
            // Rows from the top, as SidebarAddressField measures.
            func inked(_ x: Int, _ y: Int) -> Bool { (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 }
            let k = size / CGFloat(SidebarAddressField.glassBox) * scale
            let c = Int(CGFloat(SidebarAddressField.glassRingCentre) * k)
            let r = CGFloat(SidebarAddressField.glassRingRadius) * k
            expect(!inked(c, c), "\(size) pt: the ring is hollow")
            expect(inked(c, c - Int(r)), "\(size) pt: the ring's top is inked")
            expect(inked(c - Int(r), c), "\(size) pt: the ring's left is inked")
            let end = Int(CGFloat(SidebarAddressField.glassHandleEnd) * k)
            expect(inked(end, end), "\(size) pt: the handle reaches its end")

            var maxX = 0, ringRight = 0
            for y in 0..<px { for x in 0..<px where inked(x, y) { maxX = max(maxX, x); if y == c { ringRight = max(ringRight, x) } } }
            expect(maxX < px - 1, "\(size) pt: the handle stays inside the square")
            // Arc's handle reaches about a tenth of the ring's width past it; SF's magnifyingglass about a quarter.
            let reach = CGFloat(maxX - ringRight) / (2 * r)
            expect(reach > 0.03 && reach < 0.16, "\(size) pt: the handle is Arc's short one, \(String(format: "%.2f", reach)) of the ring")
        }
    }

    private static func expect(_ ok: Bool, _ what: String) {
        guard ok else { print("FAIL: \(what)"); exit(1) }
        checks += 1
    }
}
