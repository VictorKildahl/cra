import CraCore
import Testing

/// The sidebar's rows and toggle where Arc 1.178.2 draws them (#2206), from window captures of Arc and Cra at 2x and
/// @giladgd's pixel-aligned pair at 1x.
struct SidebarRowLookTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2206"))
    func namesStartWhereArcsDo() {
        // Arc's tab names start 10.5 pt after the favicon (Cra's were 1 pt further), "New Tab" 1 pt later than Cra's.
        #expect(SidebarRowLook.tabTitleGap == 10)
        #expect(SidebarRowLook.newTabTitleGap == 10)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2206"))
    func aPageWithNoIconShowsArcsSquare() {
        #expect(SidebarRowLook.BlankFavicon.side == 14)
        #expect(SidebarRowLook.BlankFavicon.corner == 3)
        // White names at 92 % over Arc's dark grey (72) give its 119: 0.92 × 0.28 × 183 ≈ 47.
        #expect(abs(72 + 0.92 * SidebarRowLook.BlankFavicon.inkOpacity(dark: true) * 183 - 119) < 1.5)
        #expect(SidebarRowLook.BlankFavicon.inkOpacity(dark: false) < SidebarRowLook.BlankFavicon.inkOpacity(dark: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2206"))
    func theToggleSitsWhereArcsDoes() {
        // A 32 pt box with an 18 pt glyph: the glyph at 84–102, Arc's, centre 93.
        #expect(SidebarHeaderLayout.toggleAfterLights + (32 - 18) / 2 == 84)
        #expect(SidebarHeaderLayout.toggleGlyphDrop == 0.5)
        #expect(SidebarHeaderLayout.toggleX(width: 328, afterLights: SidebarHeaderLayout.toggleAfterLights) == 77)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2206"))
    func namesSitWhereArcsDoOnA1xScreen() {
        // A 17 pt name in a 40 pt row starts 11.5 pt down; on a 1x screen it goes a pixel up, as Arc's does.
        #expect(SidebarRowLook.titleTop(11.5, scale: 1) == 10.5)
        #expect(SidebarRowLook.titleTop(7.5, scale: 1) == 6.5)
        // At 2x (and 3x) Cra's names already draw where Arc's do.
        #expect(SidebarRowLook.titleTop(11.5, scale: 2) == 11.5)
        #expect(SidebarRowLook.titleTop(11.5, scale: 3) == 11.5)
        #expect(SidebarRowLook.titleTop(11.5, scale: 0) == 11.5)
    }
}
