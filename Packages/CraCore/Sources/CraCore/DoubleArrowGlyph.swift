import Foundation

/// Arc's double-headed ↻ for Refresh (Ignore Cache), from the 20 pt vector in Arc's ARCUI bundle
/// (icon-browser-navigation-force-reload; giladgd on #942, #1733). A circle open from its right (0°) round to its top
/// (90°) whose line runs on from the top into a head, and a second head on its own just ahead of it: no line joins the
/// two heads, and there's the width of a head between their tips. Points are offsets from the circle's centre in Arc's
/// points, y up; the app scales them so the outer edge lands where arrow.clockwise's does.
public enum DoubleArrowGlyph {
    public typealias Point = (x: Double, y: Double)

    /// The circle's outer edge and the line, as Arc draws them.
    public static let outerRadius = 6.977
    public static let lineWidth = 1.523
    /// The circle's line runs through the middle of its stroke.
    public static var circleRadius: Double { outerRadius - lineWidth / 2 }

    /// The back head's tip, where the circle's line, run on from the top of the circle, turns back as its upper arm.
    public static let backTip: Point = (3.0, 5.976)
    /// From the top of the circle to the back head's tip and back up its upper arm.
    public static let tail: [Point] = [(0, circleRadius), backTip, (-0.23, 9.241)]
    /// The back head's lower arm.
    public static let backLowerArm: [Point] = [backTip, (-0.23, 2.711)]
    /// The front head, a chevron on its own.
    public static let frontHead: [Point] = [(3.307, 9.218), (6.615, 5.891), (3.307, 2.564)]

    /// How far the front head's tip stands ahead of the back head's, in Arc's points.
    public static var headGap: Double { frontHead[1].x - backTip.x }
}
