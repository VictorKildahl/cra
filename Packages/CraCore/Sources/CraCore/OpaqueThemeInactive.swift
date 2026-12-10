import Foundation

/// How an opaque theme looks in a window that isn't in front (GitHub #1401).
///
/// Arc changes its theme when the window goes inactive. Cra's see-through themes follow through their material
/// (SidebarBackdrop), but an opaque one (Arc's colourless theme, Cra's presets) covers the material, so it drew
/// the same colours either way, and an inactive Cra window read deeper than Arc's beside it.
///
/// Measured on Arc 1.176.1, 9 Dec 2026: a Blank Window (the colourless theme) captured by window id, in front and
/// with another app in front. On macOS Light every point of the sidebar's gradient rose by 12–13/255 on every
/// channel (220 219 241 → 232 232 254 at the top, 229 224 237 → 241 236 249 at the bottom). On macOS Dark it fell
/// by 26–27 (37 37 55 → 11 11 28). It is a flat shift, not a blend toward white or black: blue at 241 still rose 13.
/// The page card is a white veil over the theme in Arc and in Cra (CardVeil), so the page area moves by what the
/// veil lets through: +4 and −24 in Arc.
public enum OpaqueThemeInactive {
    public static let lightShift = 12.5 / 255
    public static let darkShift = -26.7 / 255

    /// What is added to each channel (0…1): nothing while the window is active or the theme shows its material.
    /// - Parameters:
    ///   - opaque: the theme covers the material (not vibrant, not over Arc's material, not the glass).
    ///   - dark: the theme is on its dark half.
    public static func shift(opaque: Bool, dark: Bool, windowActive: Bool) -> Double {
        guard opaque, !windowActive else { return 0 }
        return dark ? darkShift : lightShift
    }

    /// One channel (0…1) shifted, kept in range.
    public static func apply(_ channel: Double, shift: Double) -> Double { min(1, max(0, channel + shift)) }
}
