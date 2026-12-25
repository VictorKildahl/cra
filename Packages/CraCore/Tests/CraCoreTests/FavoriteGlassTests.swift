import Testing
@testable import CraCore

@Suite struct FavoriteGlassTests {
    private func glass(open: Bool, newTab: Bool = false, activeOnly: Bool = true, mono: Bool = true, clear: Bool = false,
                       opacity: Double? = 0.65) -> FavoriteGlass {
        FavoriteGlass(open: open, newTabTakesGlass: newTab, activeOnly: activeOnly, monochromeTint: mono, clear: clear, controlOpacity: opacity)
    }

    /// ⌘T moves the glass to the New Tab row; the open Favorite keeps its neutral look without it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2704")) func theOpenFavoriteStaysMonochromeWhileNewTabHasTheGlass() {
        #expect(glass(open: true).opacity == 0.65)
        #expect(glass(open: true).monochrome)
        #expect(glass(open: true, newTab: true).opacity == nil)
        #expect(glass(open: true, newTab: true).monochrome)
        #expect(!glass(open: false, newTab: true).monochrome)
    }

    @Test func onlyTheOpenFavoriteHasActiveOnlyGlass() {
        #expect(glass(open: false).opacity == nil)
        #expect(!glass(open: false).monochrome)
        #expect(glass(open: false, activeOnly: false, mono: false).opacity == 0.65)
        #expect(!glass(open: true, mono: false).monochrome)
    }

    /// Off, 0 % or Reduce transparency: the tile's usual colours. Clear glass is on every tile and has no monochrome look.
    @Test func withoutTintedGlassTheresNoMonochromeLook() {
        #expect(glass(open: true, opacity: nil) == glass(open: false, opacity: nil))
        #expect(!glass(open: true, opacity: nil).monochrome)
        #expect(glass(open: false, clear: true).opacity == 0.65)
        #expect(!glass(open: true, clear: true).monochrome)
    }
}
