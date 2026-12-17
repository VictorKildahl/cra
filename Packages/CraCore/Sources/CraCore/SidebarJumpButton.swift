import Foundation

/// Arc's button back to the open tab (GitHub #1747). While the selected tab's row is scrolled wholly past an edge of the
/// sidebar's list, a white disc with an arrow pointing at it stands centred 7 pt inside that edge. It grows a little under
/// the pointer and shrinks while pressed; its tip is the open tab's title; a click hides it at once and scrolls the tab
/// into the middle of the list in 0.2 s. Cra drew Dia's dark capsule with the tab's favicons there and scrolled in 0.45 s.
///
/// Measured on the reporter's Arc recording (1x, a dark space, 15 Dec 2026): a 28 pt disc, #EDEDF0, with an 11 pt arrow
/// in #252528, 2 pt strokes; 30.2 pt across under the pointer, reached in about 0.12 s; 26.1 pt while pressed, in about
/// 0.08 s; the list scrolled for about 0.2 s after the release.
public enum SidebarJumpButton {
    public static let diameter: Double = 28
    /// From the list's edge to the disc's.
    public static let inset: Double = 7
    public static let fill: UInt32 = 0xEDEDF0
    public static let arrow: UInt32 = 0x252528
    public static let arrowSize: Double = 13
    public static let hoverScale: Double = 30.2 / 28.1
    public static let pressScale: Double = 26.1 / 28.1
    public static let hoverDuration: Double = 0.12
    public static let pressDuration: Double = 0.08
    public static let scrollDuration: Double = 0.2

    /// The disc's scale for the pointer's state: pressed wins over hovered.
    public static func scale(hovered: Bool, pressed: Bool) -> Double {
        pressed ? pressScale : hovered ? hoverScale : 1
    }

    /// The tip: the open tab's title, nothing for a tab with none.
    public static func tip(tabTitle: String?) -> String? {
        guard let t = tabTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    /// Components of a 0xRRGGBB colour, 0...1.
    public static func components(_ hex: UInt32) -> (r: Double, g: Double, b: Double) {
        (Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
}
