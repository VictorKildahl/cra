import Testing
@testable import CraCore

@Suite struct SidebarAddressFieldTests {
    /// With no tab open Arc's field is a magnifier and a short "Search..."; Cra drew "Search or Enter URL…", cut
    /// off in the middle. Placed as the reporter's capture of Arc has them: the glass's middle 17.5 pt in, the
    /// text from 34 pt.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1400"))
    func anEmptyFieldReadsSearchBehindAMagnifier() {
        let empty = SidebarAddressField.reads(address: "", hasPage: false)
        #expect(empty == SidebarAddressField(text: "Search...", showsGlass: true, textLeading: 34))
        #expect(SidebarAddressField.glassCentre == 17.5)
    }

    /// Arc's short handle: it ends about 1 pt past the ring, and the whole glyph stays inside its box.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1400"))
    func theMagnifiersHandleIsShort() {
        typealias F = SidebarAddressField
        let ringEdge = F.glassRingCentre + F.glassRingRadius + F.glassStroke / 2
        let handleTip = F.glassHandleEnd + F.glassStroke / 2
        #expect(handleTip <= F.glassBox)
        #expect((1.0...1.2).contains(handleTip - ringEdge))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1400"))
    func aPagesAddressHasNoMagnifier() {
        let page = SidebarAddressField.reads(address: "example.com", hasPage: true)
        #expect(page == SidebarAddressField(text: "example.com", showsGlass: false, textLeading: 13))
    }

    /// A page's address starts 13 pt into the field, 1 pt further in than Cra had it: @giladgd's captures of Arc and Cra
    /// side by side at 1x put Arc's first letter one pixel to the right of Cra's (#1763).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1763"))
    func aPagesAddressStartsWhereArcsDoes() {
        #expect(SidebarAddressField.addressLeading == 13)
        #expect(SidebarAddressField.reads(address: "github.com", hasPage: true).textLeading == 13)
        #expect(SidebarAddressField.reads(address: "x", hasPage: true, url: "https://github.com/").textLeading == 13)
        // The magnifier's text and the lock's keep their 34 pt, so the slide between them is 21 pt.
        #expect(SidebarAddressField.slide(from: SidebarAddressField.reads(address: "", hasPage: false),
                                          to: SidebarAddressField.reads(address: "github.com", hasPage: true)) == 21)
    }

    /// An http page off this Mac reads behind Arc's red crossed-out lock, where the magnifier sits, from 34 pt; this
    /// Mac's own http addresses, https and the search field don't (giladgd's captures of Arc in #942).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1737"))
    func anHttpPageOffThisMacReadsBehindARedLock() {
        let off = SidebarAddressField.reads(address: "neverssl.com", hasPage: true, url: "http://neverssl.com/")
        #expect(off == SidebarAddressField(text: "neverssl.com", showsGlass: false, textLeading: 34, showsInsecureLock: true))
        for url in ["https://example.com/", "http://localhost:3000/", "http://127.0.0.1:8080/x", "file:///tmp/a.html"] {
            #expect(SidebarAddressField.reads(address: "x", hasPage: true, url: url)
                    == SidebarAddressField(text: "x", showsGlass: false, textLeading: 13), "\(url)")
        }
        // ⌃Space's search field keeps the magnifier over an insecure page.
        #expect(SidebarAddressField.reads(address: "neverssl.com", hasPage: true, searching: true, url: "http://neverssl.com/")
                == SidebarAddressField(text: "Search...", showsGlass: true, textLeading: 34))
        #expect(SidebarAddressField.lockSymbol == DeveloperBarAddress.Glyph.insecure.symbol)
    }

    /// The text doesn't slide when the lock and the magnifier trade places: both read from 34 pt.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1737"))
    func theLockAndTheMagnifierTradePlacesWithoutASlide() {
        let lock = SidebarAddressField.reads(address: "neverssl.com", hasPage: true, url: "http://neverssl.com/")
        let empty = SidebarAddressField.reads(address: "", hasPage: false)
        let page = SidebarAddressField.reads(address: "example.com", hasPage: true, url: "https://example.com/")
        #expect(SidebarAddressField.slide(from: lock, to: empty) == nil)
        #expect(SidebarAddressField.slide(from: empty, to: lock) == nil)
        #expect(SidebarAddressField.slide(from: empty, to: page) == 21)
    }

    /// A page Safari's engine plays shows its compass where the magnifier sits, the address from the same 34 pt, so the
    /// fact stays on screen once the notice folded into it (SafariEngineNotice). The red lock of an http page keeps its
    /// place, and the search field its magnifier.
    @Test func aSafariEnginePageReadsBehindItsCompass() {
        let page = SidebarAddressField.reads(address: "tv.apple.com", hasPage: true, url: "https://tv.apple.com/", safariEngine: true)
        #expect(page == SidebarAddressField(text: "tv.apple.com", showsGlass: false, textLeading: 34, showsSafariEngine: true))
        #expect(SidebarAddressField.reads(address: "x", hasPage: true, url: "https://example.com/").showsSafariEngine == false)
        let insecure = SidebarAddressField.reads(address: "neverssl.com", hasPage: true, url: "http://neverssl.com/", safariEngine: true)
        #expect(insecure.showsInsecureLock && !insecure.showsSafariEngine && insecure.textLeading == 34)
        let searching = SidebarAddressField.reads(address: "tv.apple.com", hasPage: true, searching: true, url: "https://tv.apple.com/",
                                                  safariEngine: true)
        #expect(searching == SidebarAddressField(text: "Search...", showsGlass: true, textLeading: 34))
        // The compass and the magnifier trade places at 34 pt: no slide.
        #expect(SidebarAddressField.slide(from: page, to: SidebarAddressField.reads(address: "", hasPage: false)) == nil)
    }

    /// Arc sets "Search..." heavier than a page's address: medium against regular, both 13 pt. Measured on the 2x
    /// capture in PR #1451, the placeholder's strokes are 9.6 px wide in Arc, 8.0 in Cra's regular and 9.6 in medium.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1400"))
    func thePlaceholderIsMediumAndAnAddressRegular() {
        #expect(SidebarAddressField.reads(address: "", hasPage: false).textIsMedium)
        #expect(SidebarAddressField.reads(address: "example.com", hasPage: true, searching: true).textIsMedium)
        #expect(!SidebarAddressField.reads(address: "example.com", hasPage: true).textIsMedium)
    }

    /// The placeholder is dimmer than the field's glass on a dark space, as Arc's; on a light one it stays the
    /// tertiary ink.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1400"))
    func thePlaceholderIsDimmed() {
        #expect(SidebarTones.addressPlaceholder(dark: true) == SidebarTones.Tone(white: true, alpha: 0.30))
        #expect(SidebarTones.addressPlaceholder(dark: false) == SidebarTones.Tone(white: false, alpha: 0.38))
    }

    /// GitHub #1397: a page's address in the sidebar's field was the palette's primary ink, white 0.92 on a dark space.
    /// Arc's is dim: in the reporter's capture of an active Arc window it is about white 0.65 over the field, the ink of
    /// its Copy Link and site controls beside it. A light space wasn't captured and keeps the primary ink.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1397"))
    func aPagesAddressIsDimOnADarkSpace() {
        #expect(SidebarTones.address(dark: true) == SidebarTones.Tone(white: true, alpha: 0.65))
        #expect(SidebarTones.address(dark: false) == nil)
    }

    /// Switching from a space with a page to an empty one (and back), Arc slides the field's text and magnifier
    /// across rather than swapping them (#1492, measured frame by frame on the reporter's 60 fps recording): the new
    /// text starts where the old one stood and moves the 21 pt between the two leadings (22 before #1763), ease-out, in 0.11 s.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1492"))
    func theTextSlidesWhenTheMagnifierComesOrGoes() {
        let page = SidebarAddressField.reads(address: "claude.ai", hasPage: true)
        let empty = SidebarAddressField.reads(address: "", hasPage: false)
        // To "Search...": it starts 21 pt to the left, the magnifier coming in from the field's edge.
        #expect(SidebarAddressField.slide(from: page, to: empty) == -21)
        // Back to the address: it starts at "Search..."'s place and the magnifier leaves to the left.
        #expect(SidebarAddressField.slide(from: empty, to: page) == 21)
        #expect(SidebarAddressField.slideDuration == 0.11)
    }

    /// Only the magnifier fades during the slide: in from dimmed, and out well before the text is home.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1492"))
    func theMagnifierFadesAsItSlides() {
        #expect(SidebarAddressField.glassArrives == .init(from: 0.4, to: 1, seconds: 0.08))
        #expect(SidebarAddressField.glassLeaves == .init(from: 1, to: 0, seconds: 0.055))
        #expect(SidebarAddressField.glassArrives.seconds < SidebarAddressField.slideDuration)
    }

    /// One page to another, or the field first drawn, swaps in place as Arc's does; Reduce Motion swaps too.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1492"))
    func noSlideWhileTheMagnifierStays() {
        let a = SidebarAddressField.reads(address: "claude.ai", hasPage: true)
        let b = SidebarAddressField.reads(address: "github.com", hasPage: true)
        let empty = SidebarAddressField.reads(address: "", hasPage: false)
        #expect(SidebarAddressField.slide(from: a, to: b) == nil)
        #expect(SidebarAddressField.slide(from: empty, to: empty) == nil)
        #expect(SidebarAddressField.slide(from: nil, to: empty) == nil)
        #expect(SidebarAddressField.slide(from: a, to: empty, reduceMotion: true) == nil)
    }

    /// An address longer than the field shows its start and fades out before the link button, as Arc's (#1489):
    /// 16 pt of fade ending 2 pt short of the button. Cra cut it in the middle ("theo…t.com").
    @Test(.bug("https://github.com/crabrowser/cra/issues/1489"))
    func aLongAddressFadesBeforeTheButtons() {
        #expect(SidebarAddressField.fade(textWidth: 130, room: 75) == 57...73)
        #expect(SidebarAddressField.fadeWidth == 16 && SidebarAddressField.fadeEndsBeforeButtons == 2)
    }

    /// One that fits needs no fade; a field with almost no room fades from its start.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1489"))
    func aShortAddressHasNoFade() {
        #expect(SidebarAddressField.fade(textWidth: 60, room: 75) == nil)
        #expect(SidebarAddressField.fade(textWidth: 75, room: 75) == nil)
        #expect(SidebarAddressField.fade(textWidth: 80, room: 10) == 0...8)
    }
}
