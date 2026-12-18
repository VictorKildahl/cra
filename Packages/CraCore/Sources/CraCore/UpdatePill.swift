import CoreGraphics
import Foundation

/// Arc's newer update banner at the foot of the sidebar (#2002), read frame by frame from the reporter's two
/// recordings of Arc (268 × 158 pt, 1 pt a pixel, 18 Dec 2026). It replaced the white card with a heart (Arc 1.171's
/// `SidebarBanner`) that Cra had copied:
///
/// - A pill, "New Arc Version Available": 24 pt tall, the sidebar's width less 8 pt each side, round ends, white at
///   about 10 % over a dark sidebar with a lighter 1 pt rim.
/// - Under the pointer it opens upward, in about 0.3 s with a slight overshoot, into a black card 90 pt tall with the
///   same bottom edge: the title on a 23 pt band over a hairline, an "Automatic Updates" checkbox, and a 26 pt
///   "Restart and Update" button 7 pt in from the sides and 8 pt from the bottom, so the button lands about where the
///   pill was, under the pointer. The button is the space's own colours at full strength, drifting; a press shrinks it.
///   The card closes into the pill when the pointer leaves it.
/// - After the update, a black "Update Complete!" card: the title on a 24 pt band with an ✕, a hairline, then rows
///   24 pt apart, grey until the pointer is on them (UpdatedCardRow).
public enum UpdatePill {
    /// The pill, and the card it opens into, in points.
    public static let pillHeight: CGFloat = 24
    public static let cardHeight: CGFloat = 90
    public static let cardRadius: CGFloat = 12
    /// The title's band at the card's top, its hairline right under it.
    public static let titleBand: CGFloat = 23
    /// The button: 26 pt tall, 7 pt in from the card's sides and 8 pt up from its bottom.
    public static let buttonHeight: CGFloat = 26
    public static let buttonInset: CGFloat = 7
    public static let buttonBottom: CGFloat = 8
    public static let buttonRadius: CGFloat = 7
    /// How much a press shrinks the button (Arc's press, seen in the recording).
    public static let pressScale: CGFloat = 0.96
    /// The open and close: a spring that settles in about 0.3 s, overshooting a little.
    public static let springResponse: TimeInterval = 0.3
    public static let springDamping: Double = 0.78

    /// What the pill and the card's title say, for a found update and a downloaded one alike, and the button's word.
    public static let title = "New Cra Version Available"
    public static let button = "Restart and Update"
    public static let checkbox = "Automatic Updates"

    /// The pill's rect and the open card's in a view as tall as the card (y down from its top), both on its bottom edge.
    public static func pill(width: CGFloat) -> CGRect {
        CGRect(x: 0, y: cardHeight - pillHeight, width: width, height: pillHeight)
    }

    public static func card(width: CGFloat) -> CGRect {
        CGRect(x: 0, y: 0, width: width, height: cardHeight)
    }

    public static func button(width: CGFloat) -> CGRect {
        CGRect(x: buttonInset, y: cardHeight - buttonBottom - buttonHeight, width: max(0, width - 2 * buttonInset), height: buttonHeight)
    }

    /// Whether the pointer keeps (or makes) the card open: on the pill while it is closed, anywhere on the card once
    /// open. Above the pill a closed card takes nothing, so the list's rows there keep their hover and clicks.
    public static func open(pointer: CGPoint?, width: CGFloat, isOpen: Bool) -> Bool {
        guard let pointer else { return false }
        return (isOpen ? card(width: width) : pill(width: width)).contains(pointer)
    }

    /// The button's colours from the space's theme stops (red, green and blue, 0…1): the theme as it is, not the
    /// darkened sidebar made from it (Arc's purple space's blue and magenta came out at full strength; a grey and pink
    /// one as charcoal and mauve). One stop gets a lighter, brighter partner, so the button still drifts; none, Arc's
    /// purple.
    public static func buttonColors(stops: [(Double, Double, Double)]) -> [(Double, Double, Double)] {
        switch stops.count {
        case 0: return [(0.36, 0.2, 0.95), (0.85, 0.2, 0.9)]
        case 1:
            let c = stops[0]
            let lighter = (c.0 + (1 - c.0) * 0.45, c.1 + (1 - c.1) * 0.45, c.2 + (1 - c.2) * 0.45)
            return [c, lighter]
        default: return Array(stops.prefix(3))
        }
    }

    /// Text on the button: white, unless both of its colours are so light that white would not read (Arc's buttons
    /// in the recordings were all mid to dark, with white text).
    public static func buttonTextIsDark(colors: [(Double, Double, Double)]) -> Bool {
        func luminance(_ c: (Double, Double, Double)) -> Double {
            func lin(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
        }
        return !colors.isEmpty && colors.allSatisfy { luminance($0) > 0.6 }
    }
}
