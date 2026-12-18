import AppKit
import CoreImage

/// Glass style ▸ Clear: what a favorite's icon gives its open tile (CraCore TileIcon): its mean colour and whether it is
/// colourful, read from the icon fitted within 32 points, and for a colourful one the same small icon blurred on a clear
/// margin, which the tile spreads behind its ring. Worked out once per icon image.
final class ClearTileIconArt {
    let icon: TileIcon?
    let blurred: CGImage?

    private init(icon: TileIcon?, blurred: CGImage?) {
        self.icon = icon
        self.blurred = blurred
    }

    private static let cache = NSCache<NSImage, ClearTileIconArt>()
    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    static func of(_ image: NSImage) -> ClearTileIconArt {
        if let found = cache.object(forKey: image) { return found }
        let art = make(image)
        cache.setObject(art, forKey: image)
        return art
    }

    private static func make(_ image: NSImage) -> ClearTileIconArt {
        let size = image.size
        guard size.width > 0, size.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return ClearTileIconArt(icon: nil, blurred: nil) }
        let side = CGFloat(ClearGlass.iconSide)
        let scale = side / max(size.width, size.height)
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return ClearTileIconArt(icon: nil, blurred: nil)
        }
        ctx.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let small = ctx.makeImage(), let data = ctx.data else { return ClearTileIconArt(icon: nil, blurred: nil) }
        let bytes = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var pixels: [(r: Double, g: Double, b: Double, a: Double)] = []
        pixels.reserveCapacity(w * h)
        for i in 0..<(w * h) {
            let a = Double(bytes[i * 4 + 3]) / 255
            guard a > 0 else { pixels.append((0, 0, 0, 0)); continue }
            pixels.append((Double(bytes[i * 4]) / 255 / a, Double(bytes[i * 4 + 1]) / 255 / a, Double(bytes[i * 4 + 2]) / 255 / a, a))
        }
        let icon = TileIcon.classify(pixels)
        guard icon?.colourful == true else { return ClearTileIconArt(icon: icon, blurred: nil) }
        let margin = CGFloat(ClearGlass.ringMargin)
        let source = CIImage(cgImage: small)
        let blur = source.applyingGaussianBlur(sigma: ClearGlass.ringBlur)
        let blurred = context.createCGImage(blur, from: source.extent.insetBy(dx: -margin, dy: -margin))
        return ClearTileIconArt(icon: icon, blurred: blurred)
    }
}
