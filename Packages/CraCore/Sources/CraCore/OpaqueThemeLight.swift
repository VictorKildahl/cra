import Foundation

/// The colours an opaque theme shows on its light half (GitHub #1401).
///
/// Arc draws a theme's gradient over a light grey, as much of it as the theme's intensity leaves through. Measured by
/// barad1tos on Arc 1.177.0 and again here (offline Arc 1.177.0, 12 Dec 2026, a Blank Window in Light, active,
/// captured by window id, sRGB): the colourless theme (#CDCDFC → #FFE5E5 at 0.5) reads 219 219 242 at the top of the
/// sidebar and 231 224 237 at the bottom. That is the gradient mixed 40 % toward a grey of 233 at all 21 of his points
/// (within 1.7). Arc's blue at the top (242) is below the theme's own (252), so it is not a mix toward white, which is
/// what Cra did (30 % at 0.5), drawing 223 223 252: 7–9 bluer and a little paler everywhere.
///
/// How much grey shows follows intensity, and Arc's inactive lift (OpaqueThemeInactive) is that grey getting lighter:
/// the lift at each intensity divided by the grey's share gives the same 31.25 at 0.5 (12.5 / 0.4). So the share at
/// every intensity is the measured lift over 31.25: 0.93 at 0, 0.40 at 0.5, 0.18 at 1.
public enum OpaqueThemeLight {
    /// The grey under the gradient (0…1).
    public static let ground = 233.0 / 255

    /// How far the inactive grey rises over the active one (0…1): the lift at 0.5 over its 0.4 share.
    static let groundLift = 31.25 / 255

    /// The grey's share of each colour (0…1) at a theme's intensity.
    public static func weight(intensity: Double) -> Double {
        min(1, OpaqueThemeInactive.lightShift(intensity: intensity) / groundLift)
    }

    /// One channel (0…1) of a theme colour as Arc shows it on Light.
    public static func channel(_ value: Double, intensity: Double) -> Double {
        let w = weight(intensity: intensity)
        return value + (ground - value) * w
    }
}
