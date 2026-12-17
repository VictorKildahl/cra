import CoreGraphics

/// Device pixels for small pictures drawn in the middle of something (#1763). A 16 pt favicon centred in a favorite tile
/// that sits at a fractional point (a 1x display, a sidebar width that doesn't divide evenly) lands between pixels and
/// blurs; Cra floored its origin in the tile's own points, which also put it up to a pixel left of the middle. Arc's
/// icons sit on whole pixels at the tile's middle: snapped to the nearest pixel, not down.
public enum PixelGrid {
    /// `rect` (window coordinates) with its origin on the nearest device pixel at `scale`, its size kept.
    public static func snapped(_ rect: CGRect, scale: CGFloat) -> CGRect {
        let s = max(scale, 1)
        return CGRect(x: (rect.minX * s).rounded() / s, y: (rect.minY * s).rounded() / s, width: rect.width, height: rect.height)
    }
}
