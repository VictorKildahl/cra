import CraCore
import Testing

/// The space between split panes, as Arc 1.177 draws it: the gap follows the page margin (#1521), the
/// divider's pill always shows (#1521), and the focused pane glows on a dark space (#1522).
struct SplitPaneLookTests {
    /// Arc's 10 pt gap at Arc's 10 pt margin, so nobody's split changes at the default.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1521"))
    func arcsGapAtArcsMargin() {
        #expect(PageMargin.splitGap(margin: PageMargin.arc, fillsWindow: false) == 10)
        #expect(Double(SplitPaneLayout.Constants.gap) == PageMargin.splitGap(margin: PageMargin.arc, fillsWindow: false))
    }

    /// A thinner margin thins the gap with it, down to room for the pill: at 2 pt it was a 10 pt pillar.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1521"), arguments: [(9.0, 9.0), (7, 7), (6, 6), (4, 6), (2, 6), (1, 6)])
    func theGapFollowsTheMargin(margin: Double, gap: Double) {
        #expect(PageMargin.splitGap(margin: margin, fillsWindow: false) == gap)
    }

    /// Edge to edge (and full screen with the sidebar hidden) the pages fill the window; the gap is the slimmest.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1521"), arguments: [1.0, 5, 10])
    func edgeToEdgeTakesTheSlimmestGap(margin: Double) {
        #expect(PageMargin.splitGap(margin: margin, fillsWindow: true) == PageMargin.splitGapMinimum)
    }

    /// The pill fits the slimmest gap with room either side.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1521"))
    func thePillFitsTheSlimmestGap() {
        #expect(SplitPaneLook.pillThickness + 4 <= PageMargin.splitGapMinimum)
        #expect(SplitPaneLook.pillThickness == 2 && SplitPaneLook.pillLength == 24)
    }

    /// The pill shows at rest, fainter than hovered, on light and dark spaces.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1521"), arguments: [false, true])
    func thePillShowsAtRestAndBrightensHovered(dark: Bool) {
        let rest = SplitPaneLook.pillWhite(darkSpace: dark, hovered: false)
        let hovered = SplitPaneLook.pillWhite(darkSpace: dark, hovered: true)
        #expect(rest > 0.1)
        #expect(hovered > rest * 2)
    }

    /// The focused one of several panes glows on a dark space, white, as Arc 1.178.2 draws it: brightest at
    /// the ring and gone sooner than the first fit (0.5 over 8 pt).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1522"))
    func theFocusedPaneGlowsOnADarkSpace() {
        let glow = SplitPaneLook.glow(panes: 2, focused: true, fullscreen: false, darkSpace: true)
        #expect(glow == SplitPaneLook.Glow(white: 1, alpha: 0.46, sigma: 6.5))
    }

    /// No glow on the other pane, on a lone page, on a page in full screen, or on a light space.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1522"), arguments: [
        (2, false, false, true), (1, true, false, true), (3, true, true, true), (2, true, false, false),
    ])
    func noGlowElsewhere(panes: Int, focused: Bool, fullscreen: Bool, dark: Bool) {
        #expect(SplitPaneLook.glow(panes: panes, focused: focused, fullscreen: fullscreen, darkSpace: dark) == nil)
    }

    /// The glow's dark is the space's own colours as macOS shows them, not the translucent sidebar's glass, which an
    /// Auto space takes from macOS. An Auto orange from the theme editor (#D87249, which Arc 1.178.2 saves Light) has
    /// no glow on a dark Mac, as in Arc; a dark space and an Auto space's dark half still glow.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1522"))
    func glowFollowsTheSpaceColoursNotTheGlass() {
        let orange = SpaceTheme(colors: ["#D87249", "#D87249"], intensity: 0.56, noise: 0, appearance: "auto", solid: true, key: ["#D87249"])
        #expect(SidebarGlass.isDark(orange, systemDark: true), "the glass on a dark Mac is dark")
        #expect(!SplitPaneLook.glowSpaceIsDark(shown: orange.resolved(systemDark: true)), "the orange itself is light: no glow")

        let night = SpaceTheme(colors: ["#1B1E3A", "#1B1E3A"], intensity: 0.8, noise: 0, appearance: "dark", solid: true)
        #expect(SplitPaneLook.glowSpaceIsDark(shown: night.resolved(systemDark: false)))

        let linen = SpaceTheme(colors: ["#F4F1EA", "#E6DCC8"], intensity: 0.6, noise: 0.15, appearance: "auto",
                               dark: .init(colors: ["#1C242B", "#3A3660"], intensity: 0.6, noise: 0))
        #expect(SplitPaneLook.glowSpaceIsDark(shown: linen.resolved(systemDark: true)), "an Auto space's dark half glows")
        #expect(!SplitPaneLook.glowSpaceIsDark(shown: linen.resolved(systemDark: false)), "its light half doesn't")
    }
}
