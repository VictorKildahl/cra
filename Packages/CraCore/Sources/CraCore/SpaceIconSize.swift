import CoreGraphics
import Foundation

/// Optical size normalization across emojis, SF symbols and custom space pictures (Settings ▸ Design ▸ Sidebar ▸
/// "Normalize space icon sizes"). Trims transparent margins on images and symbols, and dampens perceptually heavy
/// filled shapes (like solid square emojis or solid blocks) so sparse line glyphs, flags, symbols and logos share
/// one balanced visual weight in the dock and space header.
public enum SpaceIconSize {
    /// Minimum alpha (of 255) counted as visible ink when trimming transparent padding.
    static let alphaThreshold: UInt8 = 12
    /// Target optical box in the space header when normalization is on.
    public static let headerTarget: CGFloat = 15

    /// Target optical box in a dock cell of width `cellWidth`: 14 pt at Arc's normal cell width, scaling down
    /// proportionally in narrow sidebars alongside `SpaceDock.iconSize`.
    public static func dockTarget(cellWidth: CGFloat) -> CGFloat {
        (SpaceDock.iconSize(cellWidth: cellWidth) * 14.0 / SpaceDock.iconPointSize).rounded()
    }

    /// Measured ink of an icon bitmap: its tight opaque bounding box (in pixel coordinates) and its visual density
    /// (`fillRatio`: alpha-weighted ink area divided by the bounding square's area, 0…1).
    public struct ContentMetrics: Equatable, Sendable {
        public let bounds: CGRect
        public let fillRatio: CGFloat

        public init(bounds: CGRect, fillRatio: CGFloat) {
            self.bounds = bounds
            self.fillRatio = fillRatio
        }
    }

    /// Measures an 8-bit premultiplied RGBA bitmap (`width × height`). Returns nil when no pixel passes the alpha
    /// threshold.
    public static func contentMetrics(rgba: [UInt8], width: Int, height: Int) -> ContentMetrics? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        var minX = width, minY = height, maxX = -1, maxY = -1
        var alphaSum = 0.0
        for y in 0..<height {
            let row = y * width * 4
            for x in 0..<width {
                let a = rgba[row + x * 4 + 3]
                guard a > alphaThreshold else { continue }
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
                alphaSum += Double(a) / 255.0
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let bw = CGFloat(maxX - minX + 1)
        let bh = CGFloat(maxY - minY + 1)
        let maxSide = max(bw, bh)
        let fill = CGFloat(min(1.0, max(0.0, alphaSum / Double(maxSide * maxSide))))
        return ContentMetrics(bounds: CGRect(x: CGFloat(minX), y: CGFloat(minY), width: bw, height: bh), fillRatio: fill)
    }

    /// Smooth optical dampening for perceptually dense shapes: sparse glyphs (`fillRatio <= 0.28`, such as thin
    /// line symbols and wordmarks) keep 1.0, while solid filled squares (`fillRatio >= 0.90`) scale to 0.76 so
    /// they match the visual weight of lighter icons beside them.
    public static func opticalScale(fillRatio: CGFloat) -> CGFloat {
        let t = min(1, max(0, (fillRatio - 0.28) / 0.62))
        return 1.0 - 0.24 * t
    }

    /// Aspect-fitted destination rect for artwork of `contentSize` centred inside a `canvas × canvas` square,
    /// optically scaled by `fillRatio`.
    public static func fittedRect(contentSize: CGSize, inCanvas canvas: CGFloat, fillRatio: CGFloat) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0, canvas > 0 else { return .zero }
        let limit = canvas * opticalScale(fillRatio: fillRatio)
        let scale = min(limit / contentSize.width, limit / contentSize.height)
        let w = contentSize.width * scale
        let h = contentSize.height * scale
        return CGRect(x: (canvas - w) / 2, y: (canvas - h) / 2, width: w, height: h)
    }

    /// Font point size for an emoji measured at `sampleFontSize` (at 1x) so its rendered optical extent matches
    /// `target * opticalScale(fillRatio:)`, clamped safely against extreme glyphs.
    public static func emojiFontSize(target: CGFloat, sampleFontSize: CGFloat, metrics: ContentMetrics) -> CGFloat {
        let extent = max(metrics.bounds.width, metrics.bounds.height)
        guard extent > 0, sampleFontSize > 0 else { return target }
        let desired = target * opticalScale(fillRatio: metrics.fillRatio)
        let raw = sampleFontSize * (desired / extent)
        return min(target * 1.15, max(target * 0.62, raw))
    }
}
