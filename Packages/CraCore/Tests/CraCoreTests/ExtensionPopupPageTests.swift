import CraCore
import Testing

/// Which pages Chrome reports are an extension's popup page, so Cra waits for its window and frames it.
struct ExtensionPopupPageTests {
    static let bitwarden = "nngceckbapebfimnlniiiahkandclblb"

    /// Bitwarden sets its popup to "popup/index.html#/" (chrome.action.setPopup, after its inline menu or a notification
    /// opened the popup). Cra skipped a popup address with a fragment: it waited 3 s, not for the page, and a slower
    /// open came up bare where Chrome put it, no title bar or lights (GitHub #1710, Chandraprakash-Darji).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1710"))
    func aPopupAddressWithAFragmentIsThePopup() {
        let popup = "popup/index.html"
        #expect(ExtensionPopupPage.isPopup(address: "chrome-extension://\(Self.bitwarden)/popup/index.html#/",
                                           extensionID: Self.bitwarden, popupPath: popup))
        #expect(ExtensionPopupPage.isPopup(address: "chrome-extension://\(Self.bitwarden)/popup/index.html#/at-risk-passwords",
                                           extensionID: Self.bitwarden, popupPath: popup))
        #expect(ExtensionPopupPage.isPopup(address: "chrome-extension://\(Self.bitwarden)/popup/index.html",
                                           extensionID: Self.bitwarden, popupPath: popup), "as before")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1710"))
    func aManifestPopupWithAQueryOrFragmentCountsByItsPath() {
        let id = "abcdefghijklmnopabcdefghijklmnop"
        #expect(ExtensionPopupPage.isPopup(address: "chrome-extension://\(id)/popup.html?mode=popup",
                                           extensionID: id, popupPath: "popup.html?mode=popup"))
        #expect(ExtensionPopupPage.isPopup(address: "chrome-extension://\(id)/popup.html?slow=1#/",
                                           extensionID: id, popupPath: "/popup.html"))
        #expect(ExtensionPopupPage.isPopup(address: "chrome-extension://\(id)/app/popup.html#/",
                                           extensionID: id, popupPath: "app/popup.html#/home"))
    }

    @Test func otherPagesAreNotThePopup() {
        let id = Self.bitwarden
        #expect(!ExtensionPopupPage.isPopup(address: "chrome-extension://\(id)/options.html", extensionID: id, popupPath: "popup/index.html"))
        #expect(!ExtensionPopupPage.isPopup(address: "chrome-extension://\(id)/popup/index.html.map", extensionID: id, popupPath: "popup/index.html"))
        #expect(!ExtensionPopupPage.isPopup(address: "chrome-extension://otherotherotherotherotherotherot/popup/index.html",
                                            extensionID: id, popupPath: "popup/index.html"), "another extension's")
        #expect(!ExtensionPopupPage.isPopup(address: "https://\(id)/popup/index.html", extensionID: id, popupPath: "popup/index.html"))
        #expect(!ExtensionPopupPage.isPopup(address: "chrome-extension://\(id)/", extensionID: id, popupPath: "#/"), "no path")
        #expect(!ExtensionPopupPage.isPopup(address: "about:blank", extensionID: id, popupPath: "popup/index.html"))
    }
}
