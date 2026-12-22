import CoreGraphics
import Testing
import CraCore

@Suite struct SelectionTranslationTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func availabilityRequiresMacOS14Point4() {
        #expect(!SelectionTranslation.isSupported(macOSMajor: 14, macOSMinor: 0))
        #expect(!SelectionTranslation.isSupported(macOSMajor: 14, macOSMinor: 3))
        #expect(SelectionTranslation.isSupported(macOSMajor: 14, macOSMinor: 4))
        #expect(SelectionTranslation.isSupported(macOSMajor: 15, macOSMinor: 0))
        #expect(SelectionTranslation.isSupported(macOSMajor: 27, macOSMinor: 3))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func canOfferGatesOnSelectionLinkPasswordEditFlagsAndMacOS() {
        #expect(SelectionTranslation.canOffer(text: "Bonjour", hasLink: false, isPassword: false,
                                              canTranslate: true, macOSMajor: 15, macOSMinor: 0))
        #expect(!SelectionTranslation.canOffer(text: "   \n\t ", hasLink: false, isPassword: false,
                                               canTranslate: true, macOSMajor: 15, macOSMinor: 0))
        #expect(!SelectionTranslation.canOffer(text: "Bonjour", hasLink: true, isPassword: false,
                                               canTranslate: true, macOSMajor: 15, macOSMinor: 0))
        #expect(!SelectionTranslation.canOffer(text: "secret", hasLink: false, isPassword: true,
                                               canTranslate: true, macOSMajor: 15, macOSMinor: 0))
        #expect(!SelectionTranslation.canOffer(text: "Bonjour", hasLink: false, isPassword: false,
                                               canTranslate: false, macOSMajor: 15, macOSMinor: 0))
        #expect(!SelectionTranslation.canOffer(text: "Bonjour", hasLink: false, isPassword: false,
                                               canTranslate: true, macOSMajor: 14, macOSMinor: 3))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func menuTitleQuotesCollapsesWhitespaceAndTruncatesCleanly() {
        #expect(SelectionTranslation.menuTitle(for: "Bonjour") == "Translate \u{201C}Bonjour\u{201D}")
        #expect(SelectionTranslation.menuTitle(for: "  hello \n\t world  ") == "Translate \u{201C}hello world\u{201D}")
        #expect(SelectionTranslation.menuTitle(for: "   \n ") == nil)

        let long = "If you're an Arc user like I used to be, the browser app won't poof"
        let title = SelectionTranslation.menuTitle(for: long, maxPreviewLength: 24)
        #expect(title == "Translate \u{201C}If you're an Arc user\u{2026}\u{201D}")

        let singleLongWord = "Supercalifragilisticexpialidocious"
        #expect(SelectionTranslation.menuTitle(for: singleLongWord, maxPreviewLength: 10)
                == "Translate \u{201C}Supercali\u{2026}\u{201D}")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func appKitRectFlipsPageCoordinatesFromTopLeft() {
        let flipped = SelectionTranslation.appKitRect(fromPageRect: CGRect(x: 40, y: 100, width: 120, height: 20),
                                                      viewHeight: 800)
        #expect(flipped == CGRect(x: 40, y: 680, width: 120, height: 20))
        #expect(SelectionTranslation.appKitRect(fromPageRect: .zero, viewHeight: 800) == .zero)
        #expect(SelectionTranslation.appKitRect(fromPageRect: CGRect(x: 10, y: 10, width: 50, height: 10),
                                                viewHeight: 0) == .zero)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func anchorPicksSideWithMostRoomWhenPopoverFits() {
        let viewport = CGRect(x: 0, y: 0, width: 1200, height: 800)

        // Selection near top-left: most room is on the right (1000 pt) vs bottom (700 pt).
        let nearTopLeft = CGRect(x: 50, y: 720, width: 150, height: 20)
        let rightAnchor = SelectionTranslation.anchor(selection: nearTopLeft, in: viewport)
        #expect(rightAnchor?.edge == .leading)
        #expect(rightAnchor?.rect.midX == 200)
        #expect(rightAnchor?.rect.midY == 730)

        // Selection near top-right: most room is on the left (1000 pt).
        let nearTopRight = CGRect(x: 1000, y: 720, width: 150, height: 20)
        let leftAnchor = SelectionTranslation.anchor(selection: nearTopRight, in: viewport)
        #expect(leftAnchor?.edge == .trailing)
        #expect(leftAnchor?.rect.midX == 1000)

        // Wide selection near top: neither left nor right fits 340 pt, so anchor below (.top arrow).
        let wideTop = CGRect(x: 200, y: 720, width: 800, height: 20)
        let belowAnchor = SelectionTranslation.anchor(selection: wideTop, in: viewport)
        #expect(belowAnchor?.edge == .top)
        #expect(belowAnchor?.rect.midX == 600)
        #expect(belowAnchor?.rect.midY == 720)

        // Wide selection near bottom: anchor above (.bottom arrow).
        let wideBottom = CGRect(x: 200, y: 40, width: 800, height: 20)
        let aboveAnchor = SelectionTranslation.anchor(selection: wideBottom, in: viewport)
        #expect(aboveAnchor?.edge == .bottom)
        #expect(aboveAnchor?.rect.midX == 600)
        #expect(aboveAnchor?.rect.midY == 60)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func anchorCentersOnViewportForEmptyOrHugeSelections() {
        let viewport = CGRect(x: 0, y: 0, width: 1000, height: 800)

        let empty = SelectionTranslation.anchor(selection: .zero, in: viewport)
        #expect(empty?.edge == .top)
        #expect(empty?.rect.midX == 500)
        #expect(empty?.rect.midY == 400)

        let huge = SelectionTranslation.anchor(selection: CGRect(x: 50, y: 100, width: 850, height: 40), in: viewport)
        #expect(huge?.edge == .top)
        #expect(huge?.rect.midX == 500)
        #expect(huge?.rect.midY == 400)

        #expect(SelectionTranslation.anchor(selection: CGRect(x: 10, y: 10, width: 50, height: 20),
                                            in: .zero) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func anchorFallsBackToLargestSpaceWhenNoSideFitsFullPopover() {
        let tinyViewport = CGRect(x: 0, y: 0, width: 300, height: 200)
        let selection = CGRect(x: 20, y: 80, width: 80, height: 20)
        let anchor = SelectionTranslation.anchor(selection: selection, in: tinyViewport)
        #expect(anchor?.edge == .leading)
        #expect(anchor?.rect.midX == 100)
    }
}
