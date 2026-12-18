import CraCore
import Testing

/// Arc's "Block Cookie Banners": the consent managers' containers are hidden, nothing else.
struct CookieBannersTests {
    @Test(arguments: ["#onetrust-banner-sdk", "#CybotCookiebotDialog", "#didomi-host", ".qc-cmp2-container", "#usercentrics-root"])
    func hidesTheBigConsentManagers(selector: String) {
        #expect(CookieBanners.css.contains(selector))
    }

    @Test func givesClicksBackWithScrolling() {
        // A lock class can take the pointer too (Didomi's popup sets pointer-events: none on the body):
        // with the banner hidden, the page must still take clicks.
        let unlock = CookieBanners.css.components(separatedBy: "body.didomi-popup-open").dropFirst().first ?? ""
        let rule = unlock.prefix { $0 != "}" }
        #expect(rule.contains("overflow: auto !important"))
        #expect(rule.contains("pointer-events: auto !important"))
    }

    @Test func hidesOnlyIdsClassesAndAttributes() {
        // No bare element selectors: they would hide parts of every page.
        for s in CookieBanners.selectors {
            #expect(s.hasPrefix("#") || s.hasPrefix(".") || s.hasPrefix("["), "\(s)")
        }
    }
}
