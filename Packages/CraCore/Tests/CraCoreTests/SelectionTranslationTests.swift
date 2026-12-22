import CoreGraphics
import Testing
import CraCore
import Foundation

@Suite struct SelectionTranslationTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func availabilityRequiresMacOS15() {
        #expect(!SelectionTranslation.isSupported(macOS: 14))
        #expect(SelectionTranslation.isSupported(macOS: 15))
        #expect(SelectionTranslation.isSupported(macOS: 27))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func canOfferGatesOnSelectionLinkPasswordEditFlagsAndMacOS() {
        #expect(SelectionTranslation.canOffer(text: "Bonjour", hasLink: false, isPassword: false,
                                              canTranslate: true, macOS: 15))
        #expect(!SelectionTranslation.canOffer(text: "   \n\t ", hasLink: false, isPassword: false,
                                               canTranslate: true, macOS: 15))
        #expect(!SelectionTranslation.canOffer(text: "Bonjour", hasLink: true, isPassword: false,
                                               canTranslate: true, macOS: 15))
        #expect(!SelectionTranslation.canOffer(text: "secret", hasLink: false, isPassword: true,
                                               canTranslate: true, macOS: 15))
        #expect(!SelectionTranslation.canOffer(text: "Bonjour", hasLink: false, isPassword: false,
                                               canTranslate: false, macOS: 15))
        #expect(!SelectionTranslation.canOffer(text: "Bonjour", hasLink: false, isPassword: false,
                                               canTranslate: true, macOS: 14))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func menuTitleIfOfferedCombinesEligibilityAndLocalizedTitle() {
        #expect(SelectionTranslation.menuTitleIfOffered(text: "Bonjour", hasLink: false, isPassword: false,
                                                        canTranslate: true, macOS: 15) == "Translate \u{201C}Bonjour\u{201D}")
        #expect(SelectionTranslation.menuTitleIfOffered(text: "Bonjour", hasLink: false, isPassword: false,
                                                        canTranslate: true, macOS: 14) == nil)
        #expect(SelectionTranslation.menuTitleIfOffered(text: "secret", hasLink: false, isPassword: true,
                                                        canTranslate: true, macOS: 15) == nil)
        #expect(SelectionTranslation.menuTitleIfOffered(text: "   ", hasLink: false, isPassword: false,
                                                        canTranslate: true, macOS: 15) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func menuTitleQuotesCollapsesWhitespaceAndNeverSplitsEmoji() {
        #expect(SelectionTranslation.menuTitle(for: "Bonjour") == "Translate \u{201C}Bonjour\u{201D}")
        #expect(SelectionTranslation.menuTitle(for: "  hello \n\t world  ") == "Translate \u{201C}hello world\u{201D}")
        #expect(SelectionTranslation.menuTitle(for: "   \n ") == nil)

        let long = "If you're an Arc user like I used to be, the browser app won't poof"
        let title = SelectionTranslation.menuTitle(for: long, maxPreviewLength: 24)
        #expect(title == "Translate \u{201C}If you're an Arc user\u{2026}\u{201D}")

        let singleLongWord = "Supercalifragilisticexpialidocious"
        #expect(SelectionTranslation.menuTitle(for: singleLongWord, maxPreviewLength: 10)
                == "Translate \u{201C}Supercali\u{2026}\u{201D}")

        // Multi-scalar emoji (family ZWJ sequence) stays intact when truncated on grapheme clusters.
        let emojiText = "Hi👨‍👩‍👧‍👦🎉🚀✨"
        #expect(SelectionTranslation.menuTitle(for: emojiText, maxPreviewLength: 4)
                == "Translate \u{201C}Hi👨‍👩‍👧‍👦\u{2026}\u{201D}")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func targetLanguagePicksFirstUsablePreferredLanguage() {
        #expect(SelectionTranslation.targetLanguage(preferredLanguages: ["es-MX", "en-US"]) == "es-MX")
        #expect(SelectionTranslation.targetLanguage(preferredLanguages: ["", "  ", "zh-CN"]) == "zh-Hans")
        #expect(SelectionTranslation.targetLanguage(preferredLanguages: []) == "en")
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

        // Selection near top-left: most room is on the right (1000 pt) vs below (700 pt).
        let nearTopLeft = CGRect(x: 50, y: 720, width: 150, height: 20)
        let rightAnchor = SelectionTranslation.anchor(selection: nearTopLeft, in: viewport)
        #expect(rightAnchor?.side == .right)
        #expect(rightAnchor?.rect.midX == 200)
        #expect(rightAnchor?.rect.midY == 730)

        // Selection near top-right: most room is on the left (1000 pt).
        let nearTopRight = CGRect(x: 1000, y: 720, width: 150, height: 20)
        let leftAnchor = SelectionTranslation.anchor(selection: nearTopRight, in: viewport)
        #expect(leftAnchor?.side == .left)
        #expect(leftAnchor?.rect.midX == 1000)

        // Wide selection near top: neither left nor right fits 300 pt, so anchor below.
        let wideTop = CGRect(x: 200, y: 720, width: 800, height: 20)
        let belowAnchor = SelectionTranslation.anchor(selection: wideTop, in: viewport)
        #expect(belowAnchor?.side == .below)
        #expect(belowAnchor?.rect.midX == 600)
        #expect(belowAnchor?.rect.midY == 720)

        // Wide selection near bottom: anchor above.
        let wideBottom = CGRect(x: 200, y: 40, width: 800, height: 20)
        let aboveAnchor = SelectionTranslation.anchor(selection: wideBottom, in: viewport)
        #expect(aboveAnchor?.side == .above)
        #expect(aboveAnchor?.rect.midX == 600)
        #expect(aboveAnchor?.rect.midY == 60)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func anchorCentersOnViewportForEmptyOrHugeSelections() {
        let viewport = CGRect(x: 0, y: 0, width: 1000, height: 800)

        let empty = SelectionTranslation.anchor(selection: .zero, in: viewport)
        #expect(empty?.side == .below)
        #expect(empty?.rect.midX == 500)
        #expect(empty?.rect.midY == 400)

        let huge = SelectionTranslation.anchor(selection: CGRect(x: 50, y: 100, width: 850, height: 40), in: viewport)
        #expect(huge?.side == .below)
        #expect(huge?.rect.midX == 500)
        #expect(huge?.rect.midY == 400)

        #expect(SelectionTranslation.anchor(selection: CGRect(x: 10, y: 10, width: 50, height: 20),
                                            in: .zero) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2131"))
    func anchorFallsBackToLargestSpaceWhenNoSideFitsFullPopover() {
        let tinyViewport = CGRect(x: 0, y: 0, width: 250, height: 120)
        let selection = CGRect(x: 20, y: 50, width: 80, height: 20)
        let anchor = SelectionTranslation.anchor(selection: selection, in: tinyViewport)
        #expect(anchor?.side == .right)
        #expect(anchor?.rect.midX == 100)
    }

    /// Text already in the Mac's language, or in one Apple doesn't have, must not bring up the system's download
    /// pop-up (#2393): it never gets that far.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2131"))
    func aPairAppleDoesntHaveAsksForNoDownload() {
        #expect(!SelectionTranslation.canTranslate(.unsupported))
        #expect(SelectionTranslation.canTranslate(.installed))
        #expect(SelectionTranslation.canTranslate(.supported))
        #expect(SelectionTranslation.canTranslate(nil))
    }

    /// Apple's session fails without a source language, so the text's language decides first: no session for text
    /// already in the Mac's language, or whose language can't be told.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2131"))
    func theTextsLanguageDecidesWhatHappens() {
        #expect(SelectionTranslation.route(detected: "fr", target: "en") == .translate(from: "fr"))
        #expect(SelectionTranslation.route(detected: "en", target: "en-GB") == .alreadyIn("en"))
        #expect(SelectionTranslation.route(detected: "zh-Hans", target: "zh-Hant") == .translate(from: "zh-Hans"))
        #expect(SelectionTranslation.route(detected: "zh-Hant", target: "zh-Hant") == .alreadyIn("zh-Hant"))
        #expect(SelectionTranslation.route(detected: "und", target: "en") == .unknownLanguage)
        #expect(SelectionTranslation.route(detected: nil, target: "en") == .unknownLanguage)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2131"))
    func thePopoverSaysWhyThereIsNoTranslation() {
        let english = Locale(identifier: "en")
        #expect(SelectionTranslation.Answer.translated("Hello").note(locale: english) == nil)
        #expect(SelectionTranslation.Answer.alreadyIn("en").note(locale: english) == "This text is already in English.")
        #expect(SelectionTranslation.Answer.unknownLanguage.note(locale: english) == "Couldn\u{2019}t tell the text\u{2019}s language.")
        #expect(SelectionTranslation.Answer.failed.note(locale: english) == "Couldn\u{2019}t translate selection.")
    }
}
