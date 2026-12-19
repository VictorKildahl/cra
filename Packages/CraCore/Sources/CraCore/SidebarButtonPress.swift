import Foundation

/// Arc's press on the sidebar's buttons (#1750): the fill under the glyph shrinks while the button is held and grows back
/// on release, and Back and Forward push their arrow the way it points. Measured on the reporter's 1x recordings of Arc
/// 1.177: the hovered fill, about 30 pt across, comes in about a point on every side (0.93), and the arrow moves and back
/// in about 0.1 s, about 3 pt (2.9 measured live in Arc 1.178.2 at 2x, Victor's Arc, 19 Dec; the 1x recordings read 1.5 to 2); the reporter puts the fill's change at 150 ms. Arc does it on the sidebar toggle, Back,
/// Forward, Refresh (which also turns its arrow), the Library button and the Space icons; its + doesn't, which the
/// reporter takes for an oversight, and Cra's + shrinks with the others. Cra's fill didn't move at all.
public enum SidebarButtonPress {
    /// The fill's scale while the button is held.
    public static let fillScale: Double = 0.93

    /// How long the fill takes to shrink or grow back, and the arrow to move.
    public static let duration: Double = 0.15

    /// The glyph's opacity while the button is held: nearly opaque, black on a light sidebar and white on a dark one
    /// (#1750). Measured live in Arc 1.178.2 at 2x on Back and Reload: the ink over the fill goes from about 57 % to 92 %.
    public static let heldGlyphOpacity: Double = 0.92

    /// The glyph's opacity, `resting` as it is drawn unpressed: held, it darkens to heldGlyphOpacity, never lighter.
    public static func glyphOpacity(resting: Double, pressed: Bool) -> Double {
        pressed ? max(resting, heldGlyphOpacity) : resting
    }

    /// Which button is held: Back and Forward move their arrow, the others keep their glyph still.
    public enum Kind: Equatable, Sendable {
        case back, forward, other
    }

    /// How far the glyph moves while held, in points along x: Back's arrow to the left, Forward's to the right.
    public static func nudge(_ kind: Kind) -> Double {
        switch kind {
        case .back: -3
        case .forward: 3
        case .other: 0
        }
    }

    /// The fill's scale for a button held (`pressed`) with the pointer on it (`inside`) or dragged off it: off the
    /// button the fill grows back, as the release there does nothing.
    public static func scale(pressed: Bool, inside: Bool = true) -> Double {
        pressed && inside ? fillScale : 1
    }
}
