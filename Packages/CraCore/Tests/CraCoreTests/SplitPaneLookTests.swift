import CraCore
import Foundation
import Testing

/// The space between split panes, as Arc 1.177 draws it: the gap follows the page margin (#1521), the
/// divider's pill always shows (#1521), and the focused pane glows on a dark space (#1522).
struct SplitPaneLookTests {
    /// Arc's 10 pt gap at Arc's 10 pt margin, so nobody's split changes at the default.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1521"))
    func arcsGapAtArcsMargin() {
        #expect(PageMargin.splitGap(margin: PageMargin.arc, fillsWindow: false) == 10)
        #expect(Double(SplitPaneLayout.Constants.gap) == PageMargin.splitGap(margin: PageMargin.arc, fillsWindow: false))
    }

    /// A thinner margin thins the gap with it, down to room for the pill: at 2 pt it was a 10 pt pillar.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1521"), arguments: [(9.0, 9.0), (7, 7), (6, 6), (4, 6), (2, 6), (1, 6)])
    func theGapFollowsTheMargin(margin: Double, gap: Double) {
        #expect(PageMargin.splitGap(margin: margin, fillsWindow: false) == gap)
    }

    /// Edge to edge (and full screen with the sidebar hidden) the pages fill the window; the gap is the slimmest.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1521"), arguments: [1.0, 5, 10])
    func edgeToEdgeTakesTheSlimmestGap(margin: Double) {
        #expect(PageMargin.splitGap(margin: margin, fillsWindow: true) == PageMargin.splitGapMinimum)
    }

    /// The pill fits the slimmest gap with room either side.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1521"))
    func thePillFitsTheSlimmestGap() {
        #expect(SplitPaneLook.pillThickness + 4 <= PageMargin.splitGapMinimum)
        #expect(SplitPaneLook.pillThickness == 2 && SplitPaneLook.pillLength == 24)
    }

    /// The pill shows at rest, fainter than hovered, on light and dark spaces.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1521"), arguments: [false, true])
    func thePillShowsAtRestAndBrightensHovered(dark: Bool) {
        let rest = SplitPaneLook.pillWhite(darkSpace: dark, hovered: false)
        let hovered = SplitPaneLook.pillWhite(darkSpace: dark, hovered: true)
        #expect(rest > 0.1)
        #expect(hovered > rest * 2)
    }

    /// The focused one of several panes glows on a dark space, white, 50 % at its edge over 8 pt.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1522"))
    func theFocusedPaneGlowsOnADarkSpace() {
        let glow = SplitPaneLook.glow(panes: 2, focused: true, fullscreen: false, darkSpace: true)
        #expect(glow == SplitPaneLook.Glow(white: 1, alpha: 0.5, sigma: 8))
    }

    /// No glow on the other pane, on a lone page, on a page in full screen, or on a light space.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1522"), arguments: [
        (2, false, false, true), (1, true, false, true), (3, true, true, true), (2, true, false, false),
    ])
    func noGlowElsewhere(panes: Int, focused: Bool, fullscreen: Bool, dark: Bool) {
        #expect(SplitPaneLook.glow(panes: panes, focused: focused, fullscreen: fullscreen, darkSpace: dark) == nil)
    }
}

/// Settings ▸ Tabs ▸ Views ▸ Split View ▸ "Glow around the focused pane": on by default, as #1522 shipped it; off, the
/// focused pane of a split on a dark space has its ring alone.
struct SplitFocusGlowSettingTests {
    @Test func offLeavesTheFocusedPaneWithoutAGlow() {
        #expect(SplitPaneLook.glow(panes: 2, focused: true, fullscreen: false, darkSpace: true, enabled: false) == nil)
        #expect(SplitPaneLook.glow(panes: 2, focused: true, fullscreen: false, darkSpace: true, enabled: true) == SplitPaneLook.darkGlow)
    }

    /// On for a new Mac and for settings saved before the switch; off is saved and read back.
    @Test func onByDefaultAndOffIsKept() throws {
        #expect(AppSettings().splitFocusGlow)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).splitFocusGlow)
        var off = AppSettings()
        off.splitFocusGlow = false
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off))
        #expect(!back.splitFocusGlow)
    }
}
