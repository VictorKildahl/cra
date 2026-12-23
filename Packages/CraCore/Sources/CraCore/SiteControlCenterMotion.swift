import CoreGraphics

/// How the Site Control Center answers the pointer (GitHub #1815), measured frame by frame on giladgd's recordings of
/// Arc (Dec 2026, 1x, 60 fps) from the area each control covers, which reads a tenth of a pixel.
public enum SiteControlCenterMotion {
    /// A boost's or a setting's circle, with the pointer anywhere on its row: its edge moves out 0.39 pt all round.
    public static let circleHoverScale: CGFloat = 1.025
    /// The Secure pill and the "…". Under the pointer they step up from one frame to the next, and pressed they shrink
    /// past their size at rest.
    public static let footerHoverScale: CGFloat = 1.02
    public static let footerPressedScale: CGFloat = 0.975
    /// The circle's growth, the footer's press and release, and an extension's pin badge fading in and out.
    public static let duration = 0.1
    /// What a press lays over the footer's fill: 83 to 99 on the pill and 45 to 64 on the "…".
    public static let footerPressedOpacity = 0.09

    public static func circleScale(hovered: Bool) -> CGFloat { hovered ? circleHoverScale : 1 }

    public static func footerScale(hovered: Bool, pressed: Bool) -> CGFloat {
        pressed ? footerPressedScale : hovered ? footerHoverScale : 1
    }

    /// Only a press, and letting go of one, eases.
    public static func footerEases(wasPressed: Bool, pressed: Bool) -> Bool { wasPressed != pressed }

    /// The unpinned badge under the pointer: white (black on a light popover) at this opacity over what is behind it.
    public static let badgeOpacity = 0.28
}

/// Where the tips of the Site Control Center's extensions hang (GitHub #1815): each from one square corner on what it
/// names. Cra's hung below the middle of the tile, over the next row. Screen points, y growing upwards.
public enum SiteControlTip {
    /// An extension's name, and Add Extension: its bottom left corner in the tile's top right one.
    public static func tile(_ tile: CGRect, size: CGSize) -> CGPoint {
        CGPoint(x: tile.maxX - 5.5, y: tile.maxY - 5.5)
    }

    /// Pin and Unpin: its top left corner just off the badge's middle.
    public static func badge(_ badge: CGRect, size: CGSize) -> CGPoint {
        CGPoint(x: badge.midX + 1.5, y: badge.midY - 2 - size.height)
    }
}

extension BoostSparks {
    /// A boost's circle that is on, with the twinkling sparks cut out of it (#1815): `circle` with a star-shaped hole for
    /// each spark as it is at `t`. Filled even-odd. Every moment has the same elements, so one path runs into the next.
    public static func circle(_ circle: CGRect, at t: Double, spread: Double, flipped: Bool) -> CGPath {
        let path = CGMutablePath()
        path.addEllipse(in: circle)
        let middle = SiteControlsGlyph.box / 2, angle = rotation(at: t) * (flipped ? 1 : -1)
        for (spark, scale) in zip(sparks, scales(at: t)) {
            let dx = (spark.x - middle) * spread, dy = (spark.y - middle) * spread * (flipped ? 1 : -1)
            // A spark that isn't out is a point, not nothing, or the path would lose its elements.
            let size = max(scale, 0.001)
            path.addPath(star(radius: spark.radius),
                         transform: CGAffineTransform(translationX: circle.midX + dx, y: circle.midY + dy).rotated(by: angle).scaledBy(x: size, y: size))
        }
        return path
    }
}
