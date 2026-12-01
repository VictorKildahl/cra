import Foundation

/// Extends the favicon's spatial color palette around the selected favorite's outline.
/// Foundation only, so harnesses that build FaviconCache from source need just this file;
/// the outline's colours are in FavoriteOutlineColors.swift.
public enum FavoriteSelectionTint {
    /// Clockwise stops from the top of premultiplied RGBA pixels. White backgrounds and
    /// transparent margins do not wash out a multicolor logo such as Gmail's.
    public static func sample(rgba: [UInt8], width: Int, height: Int) -> [String] {
        guard width > 0, height > 0, rgba.count / 4 / width == height,
              rgba.count == width * height * 4 else { return [] }
        var pixels: [(x: Double, y: Double, weight: Double, color: String)] = []
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let a = Double(rgba[i + 3])
                guard a >= 128 else { continue }
                let r = min(1, Double(rgba[i]) / a)
                let g = min(1, Double(rgba[i + 1]) / a)
                let b = min(1, Double(rgba[i + 2]) / a)
                let brightness = max(r, g, b)
                let saturation = brightness == 0 ? 0 : (brightness - min(r, g, b)) / brightness
                guard saturation > 0.18, brightness > 0.15 else { continue }
                let hex = String(format: "#%02X%02X%02X", Int((r * 255).rounded()),
                                 Int((g * 255).rounded()), Int((b * 255).rounded()))
                pixels.append(((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height),
                               a / 255 * saturation * brightness, hex))
            }
        }
        guard !pixels.isEmpty else { return [] }
        let stops = (0..<16).map { index -> String in
            let angle = Double(index) * .pi / 8 - .pi / 2
            let x = 0.5 + 0.7 * cos(angle), y = 0.5 + 0.7 * sin(angle)
            func score(_ pixel: (x: Double, y: Double, weight: Double, color: String)) -> Double {
                let distance = pow(pixel.x - x, 2) + pow(pixel.y - y, 2) + 0.02
                return pixel.weight / (distance * distance)
            }
            return pixels.max { score($0) < score($1) }!.color
        }
        return stops + [stops[0]]
    }

    /// The icon's main colour, as Arc's FaviconDominantColorFetcher gives the open favorite's rim
    /// (GitHub #1048): the coloured pixels of the most common hue (twelve 30° slices), averaged; nil
    /// when colour covers under a tenth of the icon (a black glyph, a white one, a small badge dot).
    public static func mainColor(rgba: [UInt8], width: Int, height: Int) -> String? {
        guard width > 0, height > 0, rgba.count == width * height * 4 else { return nil }
        var opaque = 0
        var slices = [(weight: Double, r: Double, g: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let a = Double(rgba[i + 3])
            guard a >= 128 else { continue }
            opaque += 1
            let r = min(1, Double(rgba[i]) / a), g = min(1, Double(rgba[i + 1]) / a), b = min(1, Double(rgba[i + 2]) / a)
            let hi = max(r, g, b), lo = min(r, g, b)
            guard hi > 0.15, (hi - lo) / hi > 0.25 else { continue }
            var hue: Double
            switch hi {
            case r: hue = (g - b) / (hi - lo)
            case g: hue = 2 + (b - r) / (hi - lo)
            default: hue = 4 + (r - g) / (hi - lo)
            }
            hue = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
            let w = a / 255
            let k = min(11, Int(hue / 30))
            slices[k].weight += w; slices[k].r += r * w; slices[k].g += g * w; slices[k].b += b * w
        }
        guard opaque > 0, let top = slices.max(by: { $0.weight < $1.weight }),
              top.weight >= Double(opaque) * 0.1 else { return nil }
        func byte(_ v: Double) -> Int { Int((v / top.weight * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(top.r), byte(top.g), byte(top.b))
    }
}
