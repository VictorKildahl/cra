import AppKit

/// A tiny tiled grain texture, like Arc's "grain" overlay modifier: 96 pt, one random grey a point, drawn at 2x
/// whatever screen is main. Made with lockFocus it took the main screen's scale, so a Cra started on a 1x monitor
/// tiled a 1x grain, scaled up and blurred, on a Retina screen; at 2x a 1x screen averages each 2 × 2 block back
/// to its one grey.
enum NoiseTexture {
    static let points = 96

    static let image: NSImage = {
        let px = points * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: px * 4, bitsPerPixel: 32)!
        let data = rep.bitmapData!
        var rng = SystemRandomNumberGenerator()
        for y in 0..<points {
            for x in 0..<points {
                let v = UInt8.random(in: 0...255, using: &rng)
                for dy in 0..<2 {
                    for dx in 0..<2 {
                        let i = ((y * 2 + dy) * px + (x * 2 + dx)) * 4
                        data[i] = v; data[i + 1] = v; data[i + 2] = v; data[i + 3] = 255
                    }
                }
            }
        }
        rep.size = NSSize(width: points, height: points)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }()

    /// The texture a theme's grain is drawn with (Arc's overlay, #1293). Cra's own, made here, not Arc's pictures:
    /// grain as it always was, sand coarser and lighter, denim a twill weave, tweed soft blotches.
    static func image(_ texture: ThemeOverlay) -> NSImage {
        switch texture {
        case .grain: return image
        case .sand: return sand
        case .denim: return denim
        case .tweed: return tweed
        }
    }

    /// What the theme editor's dial shows in its centre.
    static func knob(_ texture: ThemeOverlay) -> NSImage { image(texture) }

    /// How much bigger than in the sidebar the dial's 41 pt centre draws a texture, so each reads there as Arc's knob
    /// pictures do: grain as it always was, sand's specks and denim's weave magnified.
    static func knobScale(_ texture: ThemeOverlay) -> CGFloat {
        switch texture {
        case .grain: return 0.5
        case .sand, .tweed: return 1
        case .denim: return 2
        }
    }

    /// How strongly each texture is laid over the gradient at full grain (multiplied over light themes, screened
    /// over dark ones), so a theme's grain amount reads about as strong whichever texture it has.
    static func strength(_ texture: ThemeOverlay, isDark: Bool) -> Double {
        switch texture {
        case .grain, .tweed: return isDark ? 0.1 : 0.09
        case .sand: return isDark ? 0.12 : 0.11
        case .denim: return isDark ? 0.14 : 0.13
        }
    }

    /// A seeded generator, so a texture is the same at every launch.
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A square grey tile of `points` pt at 2x, each pixel's grey from `grey(x, y)` (0...1, pixels from the top left).
    private static func tile(points: Int, _ grey: (Int, Int) -> Double) -> NSImage {
        let px = points * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: px * 4, bitsPerPixel: 32)!
        let data = rep.bitmapData!
        for y in 0..<px {
            for x in 0..<px {
                let v = UInt8(max(0, min(255, (grey(x, y) * 255).rounded())))
                let i = (y * px + x) * 4
                data[i] = v; data[i + 1] = v; data[i + 2] = v; data[i + 3] = 255
            }
        }
        rep.size = NSSize(width: points, height: points)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    /// Fine specks, mostly pale with darker ones among them and a few clumped together: coarser and lighter than
    /// grain, and with more contrast.
    static let sand: NSImage = {
        let points = 96, px = points * 2
        var rng = SplitMix(state: 1293_1)
        func speck() -> Double {
            Double.random(in: 0...1, using: &rng) < 0.68 ? Double.random(in: 0.78...1, using: &rng) : Double.random(in: 0.25...0.6, using: &rng)
        }
        // One speck a point (2 × 2 pixels), then clumps of two or three points here and there.
        var field = [Double](repeating: 0, count: px * px)
        for y in stride(from: 0, to: px, by: 2) {
            for x in stride(from: 0, to: px, by: 2) {
                let v = speck()
                for d in [(0, 0), (1, 0), (0, 1), (1, 1)] { field[(y + d.1) * px + x + d.0] = v }
            }
        }
        for _ in 0..<(px * px / 40) {
            let cx = Int.random(in: 0..<px, using: &rng), cy = Int.random(in: 0..<px, using: &rng), v = speck()
            for dy in 0..<3 { for dx in 0..<3 { field[((cy + dy) % px) * px + (cx + dx) % px] = v } }
        }
        return tile(points: points) { field[$1 * px + $0] }
    }()

    /// A 2/1 twill, light: threads rising to the right every 3 pt, a little unevenness along them and a fine grain
    /// over it. The period divides the tile, so it repeats without a seam.
    static let denim: NSImage = {
        let points = 96, px = points * 2, period = 6
        var rng = SplitMix(state: 1293_2)
        let threads = (0..<px).map { _ in Double.random(in: -0.02...0.02, using: &rng) }
        let fine = (0..<(px * px)).map { _ in Double.random(in: -0.05...0.05, using: &rng) }
        return tile(points: points) { x, y in
            let d = ((x - y) % period + period) % period
            let twill = d < 4 ? 0.9 : 0.74
            return twill + threads[(x + y) % px] + fine[y * px + x]
        }
    }()

    /// Soft blotches a few points across: two coarse random grids, smoothed and added, with fine grain over them.
    static let tweed: NSImage = {
        let points = 96, px = points * 2
        var rng = SplitMix(state: 1293_3)
        func layer(_ cells: Int) -> (Int, Int) -> Double {
            let grid = (0..<(cells * cells)).map { _ in Double.random(in: -1...1, using: &rng) }
            let step = Double(px) / Double(cells)
            func g(_ i: Int, _ j: Int) -> Double { grid[(j % cells) * cells + i % cells] }
            return { x, y in
                let fx = Double(x) / step, fy = Double(y) / step
                let i = Int(fx), j = Int(fy)
                let tx = fx - Double(i), ty = fy - Double(j)
                let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
                let top = g(i, j) + (g(i + 1, j) - g(i, j)) * sx
                let bottom = g(i, j + 1) + (g(i + 1, j + 1) - g(i, j + 1)) * sx
                return top + (bottom - top) * sy
            }
        }
        let broad = layer(12), small = layer(48)
        let fine = (0..<(px * px)).map { _ in Double.random(in: -0.05...0.05, using: &rng) }
        return tile(points: points) { x, y in 0.76 + 0.07 * broad(x, y) + 0.06 * small(x, y) + fine[y * px + x] }
    }()
}

/// NoiseOverlay in AppKit: the noise texture tiled in points at 9–10%, multiplied over light themes,
/// screened over dark. The layer's background is the texture as a pattern, which Core Animation tiles:
/// a view that drew it in `draw(_:)` had a window-sized backing store, in half float on a wide-colour
/// display: the browser process's largest single allocation at one tab (16 Nov 2026).
final class ThemeNoiseView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(patternImage: NoiseTexture.image).cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var texture = ThemeOverlay.grain

    /// `texture` is the theme's (Arc's overlay, #1293); the strength keeps each about as strong at the same grain.
    func apply(noise: Double, isDark: Bool, texture: ThemeOverlay = .grain) {
        if texture != self.texture {
            self.texture = texture
            layer?.backgroundColor = NSColor(patternImage: NoiseTexture.image(texture)).cgColor
        }
        let opacity = noise * NoiseTexture.strength(texture, isDark: isDark)
        alphaValue = opacity
        setBlendActive(noise > 0 && ThemeOverlay.isVisible(opacity: opacity), isDark: isDark)
    }

    /// Hides the layer and clears its blend filter when inactive so WindowServer skips blending it.
    func setBlendActive(_ active: Bool, isDark: Bool) {
        let filter: String? = active ? (isDark ? "screenBlendMode" : "multiplyBlendMode") : nil
        if isHidden == active { isHidden = !active }
        if (layer?.compositingFilter as? String) != filter {
            layer?.compositingFilter = filter
        }
    }

    /// cra://debug?themeTexture=: the texture drawn over the theme (#1293).
    var debugTexture: ThemeOverlay { texture }
}
