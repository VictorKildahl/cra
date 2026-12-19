import CraCore
import Testing

/// The space between split panes, as Arc 1.177 draws it: the gap follows the page margin (#1521), the
/// divider's pill always shows (#1521). The focused pane has no glow (#1522 reversed, split-gap-and-glow.scenario).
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
}
