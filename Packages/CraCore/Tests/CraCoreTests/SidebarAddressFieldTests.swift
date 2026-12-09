import Testing
@testable import CraCore

@Suite struct SidebarAddressFieldTests {
    /// With no tab open Arc's field is a magnifier and a short "Search..."; Cra drew "Search or Enter URL…", cut
    /// off in the middle. Placed as the reporter's capture of Arc has them: the glass's middle 17.5 pt in, the
    /// text from 34 pt.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func anEmptyFieldReadsSearchBehindAMagnifier() {
        let empty = SidebarAddressField.reads(address: "", hasPage: false)
        #expect(empty == SidebarAddressField(text: "Search...", showsGlass: true, textLeading: 34))
        #expect(SidebarAddressField.glassCentre == 17.5)
    }

    /// Arc's short handle: it ends about 1 pt past the ring, and the whole glyph stays inside its box.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func theMagnifiersHandleIsShort() {
        typealias F = SidebarAddressField
        let ringEdge = F.glassRingCentre + F.glassRingRadius + F.glassStroke / 2
        let handleTip = F.glassHandleEnd + F.glassStroke / 2
        #expect(handleTip <= F.glassBox)
        #expect((1.0...1.2).contains(handleTip - ringEdge))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func aPagesAddressHasNoMagnifier() {
        let page = SidebarAddressField.reads(address: "example.com", hasPage: true)
        #expect(page == SidebarAddressField(text: "example.com", showsGlass: false, textLeading: 12))
    }

    /// Arc sets "Search..." heavier than a page's address: medium against regular, both 13 pt. Measured on the 2x
    /// capture in PR #1451, the placeholder's strokes are 9.6 px wide in Arc, 8.0 in Cra's regular and 9.6 in medium.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func thePlaceholderIsMediumAndAnAddressRegular() {
        #expect(SidebarAddressField.reads(address: "", hasPage: false).textIsMedium)
        #expect(SidebarAddressField.reads(address: "example.com", hasPage: true, searching: true).textIsMedium)
        #expect(!SidebarAddressField.reads(address: "example.com", hasPage: true).textIsMedium)
    }

    /// The placeholder is dimmer than the field's glass on a dark space, as Arc's; on a light one it stays the
    /// tertiary ink.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1400"))
    func thePlaceholderIsDimmed() {
        #expect(SidebarTones.addressPlaceholder(dark: true) == SidebarTones.Tone(white: true, alpha: 0.30))
        #expect(SidebarTones.addressPlaceholder(dark: false) == SidebarTones.Tone(white: false, alpha: 0.38))
    }

    /// GitHub #1397: a page's address in the sidebar's field was the palette's primary ink, white 0.92 on a dark space.
    /// Arc's is dim: in the reporter's capture of an active Arc window it is about white 0.65 over the field, the ink of
    /// its Copy Link and site controls beside it. A light space wasn't captured and keeps the primary ink.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1397"))
    func aPagesAddressIsDimOnADarkSpace() {
        #expect(SidebarTones.address(dark: true) == SidebarTones.Tone(white: true, alpha: 0.65))
        #expect(SidebarTones.address(dark: false) == nil)
    }
}
