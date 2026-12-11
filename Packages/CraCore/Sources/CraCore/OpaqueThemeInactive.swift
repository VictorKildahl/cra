import Foundation

/// How an opaque theme looks in a window that isn't in front (GitHub #1401).
///
/// Arc changes its theme when the window goes inactive. Cra's see-through themes follow through their material
/// (SidebarBackdrop), but an opaque one (Arc's colourless theme, Cra's presets) covers the material, so it drew
/// the same colours either way, and an inactive Cra window read deeper than Arc's beside it.
///
/// Measured on Arc 1.176.1, 9 Dec 2026: a Blank Window (which draws Arc's colourless theme) captured by window id, in
/// front and with another app in front. On macOS Light every point of the sidebar's gradient rose by 12–13/255 on every
/// channel (220 219 241 → 232 232 254 at the top, 229 224 237 → 241 236 249 at the bottom). On macOS Dark it fell
/// by 26–27 (37 37 55 → 11 11 28). It is a flat shift, not a blend toward white or black: blue at 241 still rose 13.
/// The page card is a white veil over the theme in Arc and in Cra (CardVeil), so the page area moves by what the
/// veil lets through: +4 and −24 in Arc.
///
/// How far the light half moves follows the theme's intensity (Arc's intensityFactor), not its colours: offline Arc
/// 1.176.1, 10 Dec 2026, one space at each intensity, the colourless gradient and a red to blue one. Intensity 0 lifts
/// 29, 0.2 lifts 22, 0.35 lifts 17, 0.5 lifts 12.5 (the colourless theme's own), 0.65 lifts 10, 0.8 lifts 8 and 1
/// lifts 6, flat across the channels and the gradient either way. A flat 12.5 left a faint theme too deep behind another
/// app and a full one too pale. The dark half moves by intensity too (0.2: −55, 0.5: −39, 0.8: −26.5, 1: −18), but Cra
/// keeps no intensity for a dark opaque half: it saves the colours Arc shows at Arc's (ArcThemeImport) with intensity 1,
/// and those are Arc's colourless dark half at 0.8 or an import of it, so the dark half keeps 0.8's −26.7.
public enum OpaqueThemeInactive {
    /// The light half's lift (0…255) at each measured intensity, from 0 to 1.
    static let lightLifts: [(intensity: Double, lift: Double)] = [
        (0, 29), (0.2, 21.7), (0.35, 17), (0.5, 12.5), (0.65, 10), (0.8, 8), (1, 5.7),
    ]
    public static let darkShift = -26.7 / 255

    /// The light half's shift (0…1) for a theme's intensity: the measured lifts, straight between them.
    public static func lightShift(intensity: Double) -> Double {
        let i = min(1, max(0, intensity))
        for (a, b) in zip(lightLifts, lightLifts.dropFirst()) where i <= b.intensity {
            let t = (i - a.intensity) / (b.intensity - a.intensity)
            return (a.lift + (b.lift - a.lift) * t) / 255
        }
        return lightLifts[lightLifts.count - 1].lift / 255
    }

    /// What is added to each channel (0…1): nothing while the window is active or the theme shows its material.
    /// - Parameters:
    ///   - opaque: the theme covers the material (not vibrant, not over Arc's material, not the glass).
    ///   - dark: the theme is on its dark half.
    ///   - intensity: the theme's intensity (Arc's intensityFactor); 0.5 is the colourless theme's.
    public static func shift(opaque: Bool, dark: Bool, windowActive: Bool, intensity: Double = 0.5) -> Double {
        guard opaque, !windowActive else { return 0 }
        return dark ? darkShift : lightShift(intensity: intensity)
    }

    /// One channel (0…1) shifted, kept in range.
    public static func apply(_ channel: Double, shift: Double) -> Double { min(1, max(0, channel + shift)) }
}
