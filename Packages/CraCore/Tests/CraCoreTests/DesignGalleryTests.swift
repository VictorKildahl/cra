import CoreGraphics
import CraCore
import Testing

/// cra://design (docs/design-system.md): the address opens the gallery from the command bar or from outside, and the
/// gallery shows every token, so a role added to Design can't be left out of it.
struct DesignGalleryTests {
    @Test(arguments: ["cra://design", "CRA://Design", "cra://design/", " cra://design ", "chrome://design"])
    func theAddressIsTheGallery(typed: String) {
        #expect(DesignGallery.isGallery(typed))
    }

    /// What the command bar makes of a typed `cra://design` (Chromium's address, ChromePageAddress) is the gallery too.
    @Test func theCommandBarsURLIsTheGallery() {
        #expect(DesignGallery.isGallery(TypedURL.fromInput("cra://design")))
    }

    /// Chromium's own pages under cra:// and anything else stay what they were.
    @Test(arguments: ["cra://settings", "cra://designs", "cra://design/x", "https://design.com", "design", "cra://debug?design"])
    func otherAddressesAreNot(typed: String) {
        #expect(!DesignGallery.isGallery(typed))
    }

    /// Every corner, duration, type size and shadow the vocabulary has is on the page, once.
    @Test func everyTokenIsShown() {
        let radii = DesignGallery.radii.map(\.value)
        for r in [Design.Radius.badge, Design.Radius.settingsCard, Design.Radius.dialogField, Design.Radius.pageCard,
                  Design.Radius.glyphButton, Design.Radius.menuRow, Design.Radius.dialogButton, Design.Radius.popover,
                  Design.Radius.menu, Design.Radius.hoverCard, Design.Radius.toast, Design.Radius.tile] {
            #expect(radii.contains(r))
        }
        #expect(DesignGallery.radii.count == 12)
        #expect(Set(DesignGallery.radii.map(\.role)).count == DesignGallery.radii.count)
        #expect(Set(DesignGallery.durations.map(\.value)) ==
                [Design.Motion.sidebarSlide, Design.Motion.rowButtonHover, Design.Motion.hover, Design.Motion.press])
        #expect(DesignGallery.typeSizes.count == 7)
        #expect(DesignGallery.shadows.map(\.value) == [Design.Shadow.card, .popover, .hoverCard])
        #expect(DesignGallery.inks.count == 3 + Design.Ink.TextLevel.allCases.count)
    }

    /// Corners and type are shown smallest first, as a scale reads.
    @Test func rolesAreInOrder() {
        #expect(DesignGallery.radii.map(\.value) == DesignGallery.radii.map(\.value).sorted())
        #expect(DesignGallery.typeSizes.map(\.value) == DesignGallery.typeSizes.map(\.value).sorted(by: >))
    }

    /// "As drawn today" starts from the token, and every other entry there differs from it: an entry whose view was
    /// moved onto the token (and so matches it) leaves the list.
    @Test func asDrawnTodayListsOnlyDifferences() {
        let token = DesignGallery.glyphHoversToday[0]
        #expect(token.light == Design.Ink.glyphHover(light: true) && token.dark == Design.Ink.glyphHover(light: false))
        for sibling in DesignGallery.glyphHoversToday.dropFirst() {
            #expect(sibling.light != token.light || sibling.dark != token.dark, "\(sibling.role) matches the token now")
        }
        let fade = DesignGallery.hoverFadesToday[0].value
        #expect(DesignGallery.hoverFadesToday.dropFirst().allSatisfy { $0.value != fade })
        #expect(DesignGallery.cornersToday.contains { $0.value != Design.Radius.settingsCard })
    }

    /// Each ground is measured on its own: Arc's find bar was measured dark (1.176.1), never light, and the toolbar's
    /// hover light (1.174). What has no recorded measurement says so instead of naming an Arc.
    @Test func eachGroundSaysWhetherItWasMeasured() throws {
        let find = try #require(DesignGallery.glyphHoversToday.first { $0.role == "Find bar" })
        #expect(find.arc(light: false) == "Arc 1.176.1" && find.arc(light: true) == nil)
        #expect(DesignGallery.glyphHoversToday[0].arc(light: true) == "Arc 1.174")
        #expect(DesignGallery.shadows.allSatisfy { $0.arc == nil })
        #expect(DesignGallery.radii.first { $0.role == "Glyph button" }?.arc == nil)
    }

    /// A white hover on a light bar can't be seen: the page toolbar's was (#694), then the Peek bar's until 22 Dec 2026.
    @Test func everyBarsHoverShowsOnItsGround() {
        for pair in DesignGallery.glyphHoversToday {
            #expect(pair.light.white == 0, "\(pair.role) on a light ground")
            #expect(pair.dark.white == 1, "\(pair.role) on a dark ground")
        }
        #expect(!DesignGallery.glyphHoversToday.contains { $0.role == "Peek bar" })
    }
}
