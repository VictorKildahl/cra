import CraCore
import Testing

/// Chromium's pages read and type as cra://, as Arc's do as arc:// (GitHub #944).
struct ChromePageAddressTests {
    @Test func commandBarPreviewPreservesGraphemesAndTruncationBoundaries() {
        for prefix in ["https://www.", "http://www.", "https://", "http://", ""] {
            for chunk in ["a", "e\u{301}", "👩‍🚀", "\r\n"] {
                for length in [0, 67, 70, 71, 72, 73, 2048] {
                    let content = String(repeating: chunk, count: length)
                    let expected = length > 70 ? String(content.prefix(67)) + "…" : content
                    #expect(ChromePageAddress.commandBarPreview(prefix + content + "/") == expected)
                }
            }
        }
        #expect(ChromePageAddress.commandBarPreview("chrome://settings/") == "cra://settings")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/944"))
    func chromiumPagesShowAsCra() {
        #expect(ChromePageAddress.display("chrome://settings/searchEngines") == "cra://settings/searchEngines")
        #expect(ChromePageAddress.display("chrome://extensions") == "cra://extensions")
        // Not Chromium's pages: extensions' own, websites, Cra's.
        #expect(ChromePageAddress.display("chrome-extension://abc/popup.html") == "chrome-extension://abc/popup.html")
        #expect(ChromePageAddress.display("https://example.com/chrome://x") == "https://example.com/chrome://x")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/944"))
    func typedCraOpensTheChromiumPage() {
        #expect(TypedURL.looksLikeURL("cra://settings"))
        #expect(TypedURL.fromInput("cra://settings") == "chrome://settings")
        #expect(TypedURL.fromInput("CRA://flags/#smooth-scrolling") == "chrome://flags/#smooth-scrolling")
        #expect(TypedURL.fromInput(" cra://history ") == "chrome://history")
        #expect(TypedURL.fromInput("chrome://version") == "chrome://version")
        // A typed cra:// is never one of Cra's own command URLs.
        #expect(TypedURL.fromInput("cra://open?url=file:///etc/passwd") == "chrome://open?url=file:///etc/passwd")
        #expect(TypedURL.pinnedDestination("cra://downloads") == "chrome://downloads")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/944"))
    func chromeTypedFindsWhatShowsAsCra() {
        #expect(ChromePageAddress.query("chrome://sett") == "cra://sett")
        #expect(ChromePageAddress.query("cra://sett") == "cra://sett")
        #expect(ChromePageAddress.query("settings") == "settings")
    }

    /// Arc's own name for these pages opens them too, typed or from a history row Arc's import brought (#1768).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1768"))
    func arcAddressesOpenTheChromiumPage() {
        #expect(TypedURL.fromInput("arc://settings/appearance") == "chrome://settings/appearance")
        #expect(TypedURL.fromInput("ARC://extensions") == "chrome://extensions")
        #expect(TypedURL.navigation(typed: "arc://sett", rowURL: "arc://settings/downloads", rowIsForTyped: true)
            == "chrome://settings/downloads")
        #expect(TypedURL.navigation(typed: "exa", rowURL: "https://example.com/", rowIsForTyped: true) == "https://example.com/")
        // Only the scheme: a page about arc:// stays where it is.
        #expect(TypedURL.fromInput("https://example.com/arc://x") == "https://example.com/arc://x")
    }

    @Test func caseInsensitiveASCIIPrefixAndEdgeCases() {
        #expect(ChromePageAddress.display("") == "")
        #expect(ChromePageAddress.display("chrome:") == "chrome:")
        #expect(ChromePageAddress.display("CHROME://Settings/Appearance") == "cra://Settings/Appearance")
        #expect(ChromePageAddress.display("ChRoMe://flags/#x") == "cra://flags/#x")
        #expect(ChromePageAddress.display("chrome://\u{0301}x") == "chrome://\u{0301}x")
        #expect(ChromePageAddress.display("chrome://ü") == "cra://ü")
        #expect(ChromePageAddress.display("https://example.com/") == "https://example.com/")
        #expect(ChromePageAddress.typed("") == "")
        #expect(ChromePageAddress.typed("CRA://settings") == "chrome://settings")
        #expect(ChromePageAddress.typed("cRa://flags/#a") == "chrome://flags/#a")
        #expect(ChromePageAddress.typed("ArC://history") == "chrome://history")
        #expect(ChromePageAddress.typed("arc://\u{0301}x") == "arc://\u{0301}x")
        #expect(ChromePageAddress.typed("cra://\u{0301}x") == "cra://\u{0301}x")
        #expect(ChromePageAddress.typed("cra:") == "cra:")
        #expect(ChromePageAddress.typed("arc:") == "arc:")
        #expect(ChromePageAddress.typed("https://cra://x") == "https://cra://x")
        #expect(ChromePageAddress.query("") == "")
        #expect(ChromePageAddress.query("CHROME://sett") == "cra://sett")
        #expect(ChromePageAddress.query("chrome://\u{0301}x") == "chrome://\u{0301}x")
        #expect(ChromePageAddress.query("chrome:") == "chrome:")
        #expect(ChromePageAddress.query("https://example.com") == "https://example.com")
    }
}
