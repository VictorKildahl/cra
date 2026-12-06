import CraCore
import Foundation
import Testing

/// The Site Control Center on a light popover, against the reporter's Arc screenshot (4 Dec 2026, Arc's default theme
/// over arc.net): its switch circles and pinned badge are the space's colour where Cra's were near-black and grey,
/// and its action buttons carry a hairline Cra's barely showed (#1215).
struct SiteControlCenterTonesTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1215"))
    func aLightPopoversCirclesAreTheSpacesColour() throws {
        // Arc's default theme colour: its shaded tone is the reporter's #2D4AFC (Display P3 read as sRGB, which
        // clips Arc's out-of-gamut blue).
        let accent = try #require(SiteControlCenterTones.lightAccent(themeColor: "#C8CAFF"))
        let arc = RGB(45 / 255, 74 / 255, 252 / 255)
        #expect(abs(accent.r - arc.r) < 0.08 && abs(accent.g - arc.g) < 0.08 && abs(min(accent.b, 1) - arc.b) < 0.08)
        #expect(accent == SpaceTheme.shaded("#C8CAFF"), "the theme colour's shaded tone, Arc's primary palette")
        // Another space, another colour.
        #expect(SiteControlCenterTones.lightAccent(themeColor: "#E63333") == SpaceTheme.shaded("#E63333"))
        // Off: the same colour, faint (#8395FE over the popover's #A6B6FF).
        #expect(abs(SiteControlCenterTones.lightOffOpacity - 0.3) < 0.05)
        // The action buttons' hairline: #ADB0B8 round a #FBFBFB button.
        #expect(abs(SiteControlCenterTones.lightOutlineOpacity - 0.31) < 0.03)
    }

    @Test("Scrim stays translucent while guaranteeing readable contrast over bright or dark pages")
    func scrimPreservesBlurAndContrast() {
        let darkAlpha = SiteControlCenterTones.scrimOpacity(dark: true)
        let lightAlpha = SiteControlCenterTones.scrimOpacity(dark: false)
        // Translucent (< 1) so the popover's blurred backdrop still shows through, yet strong enough to anchor contrast.
        #expect(darkAlpha >= 0.78 && darkAlpha < 0.92)
        #expect(lightAlpha >= 0.78 && lightAlpha < 0.92)

        func srgbLuminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
            func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        }
        func contrast(_ l1: Double, _ l2: Double) -> Double {
            (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
        }

        // Worst-case dark popover over bright white page (glass ~0.58): #272728 scrim with #B2B2B7 secondary text.
        let darkBg = srgbLuminance(
            darkAlpha * (0x27 / 255.0) + (1 - darkAlpha) * 0.58,
            darkAlpha * (0x27 / 255.0) + (1 - darkAlpha) * 0.58,
            darkAlpha * (0x28 / 255.0) + (1 - darkAlpha) * 0.58
        )
        let darkSecondary = srgbLuminance(0xB2 / 255.0, 0xB2 / 255.0, 0xB7 / 255.0)
        #expect(contrast(darkSecondary, darkBg) >= 4.5)

        // Worst-case light popover over pure black page (glass ~0.38): #F4F4F5 scrim with #5A5A5F secondary text.
        let lightBg = srgbLuminance(
            lightAlpha * (0xF4 / 255.0) + (1 - lightAlpha) * 0.38,
            lightAlpha * (0xF4 / 255.0) + (1 - lightAlpha) * 0.38,
            lightAlpha * (0xF5 / 255.0) + (1 - lightAlpha) * 0.38
        )
        let lightSecondary = srgbLuminance(0x5A / 255.0, 0x5A / 255.0, 0x5F / 255.0)
        #expect(contrast(lightBg, lightSecondary) >= 4.5)
    }
}
