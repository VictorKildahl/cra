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
}
