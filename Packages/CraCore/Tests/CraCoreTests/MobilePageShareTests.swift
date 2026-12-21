import CraCore
import Testing

/// The page's share sheet offers Add to Home Screen, as Arc Search's and Safari's do: iOS adds it when the page's web
/// view is shared with its address, for web pages only (GitHub #1307).
struct MobilePageShareTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1307"))
    func aWebPageIsSharedForTheHomeScreen() {
        #expect(MobilePageShare.offersHomeScreen("https://example.com/"))
        #expect(MobilePageShare.offersHomeScreen("HTTPS://Example.com/app?start=1"))
        #expect(MobilePageShare.offersHomeScreen("http://127.0.0.1:8080/page"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1307"))
    func anythingElseSharesItsAddressAlone() {
        for address in ["file:///private/var/mobile/page.html", "about:blank", "data:text/html,hi", "blob:https://example.com/1",
                        "cra://settings", "https://", "", "not an address"] {
            #expect(!MobilePageShare.offersHomeScreen(address), "\(address)")
        }
        #expect(!MobilePageShare.offersHomeScreen(nil))
    }

    /// iOS's own Open in Safari (Safari's action extension) hands the plain address to the default browser, which is Cra
    /// when Cra is the default, so it opened a Cra tab. Cra's own action opens Safari's x-safari-https address instead,
    /// which only Safari answers, and leaves the system's out of the sheet.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2246"))
    func openInSafariGoesToSafariWhateverTheDefaultBrowser() {
        #expect(MobilePageShare.safariAddress("https://example.com/a?b=1#c") == "x-safari-https://example.com/a?b=1#c")
        #expect(MobilePageShare.safariAddress("HTTPS://Example.com/") == "x-safari-https://Example.com/")
        #expect(MobilePageShare.safariAddress("https://user@example.com:8443/a%20b/") == "x-safari-https://user@example.com:8443/a%20b/")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2246"))
    func onlyAnHTTPSPageHasASafariAddress() {
        // Safari answers x-safari-https only, so an http page keeps iOS's own Open in Safari.
        for address in ["http://127.0.0.1:8080/plain", "file:///private/var/mobile/page.html", "about:blank", "data:text/html,hi", "blob:https://example.com/1",
                        "cra://settings", "x-safari-https://example.com/", "mailto:a@b.c", "https://", "", "not an address"] {
            #expect(MobilePageShare.safariAddress(address) == nil, "\(address)")
        }
    }
}
