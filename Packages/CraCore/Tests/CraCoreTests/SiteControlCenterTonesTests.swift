import CraCore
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
}
