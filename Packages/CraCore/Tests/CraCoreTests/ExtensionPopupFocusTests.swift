import CraCore
import Testing

/// An extension popup stays open while its DevTools take focus (GitHub #701), and while its page's alert is up.
struct ExtensionPopupFocusTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/701"))
    func chromiumsDevToolsWindowKeepsThePopup() {
        #expect(ExtensionPopupFocus.isDevTools(title: "DevTools - chrome-extension://aeblfdkhhhdcdjpifhhbdiojplfjncoa/popup.html"))
        #expect(ExtensionPopupFocus.isDevTools(title: "DevTools"))
        #expect(!ExtensionPopupFocus.isDevTools(title: "Cra"))
        #expect(!ExtensionPopupFocus.isDevTools(title: "DevToolsHelper"))
        #expect(!ExtensionPopupFocus.isDevTools(title: ""))
    }

    /// The popup's page asked with alert(): Chrome's app-modal dialog takes the keys, and the popup must stay under
    /// it until it's answered. Closing the popup there crashed Cra (Chrome focused the page that was going away).
    @Test(.bug(id: "crash-extension-popup-alert"))
    func itsPagesAlertKeepsThePopup() {
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(isModalDialog: true)))
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(isModalDialog: true, title: "Cra")))
        #expect(!ExtensionPopupFocus.closes(whileModalDialogUp: true))
        #expect(ExtensionPopupFocus.closes(whileModalDialogUp: false))
    }

    /// The popup's page asked for a passkey (a password manager's "Sign in with a passkey"): macOS's passkey sheet
    /// hangs on the popup as a sheet, not a child window, and takes the keys. Closing the popup then took the sheet and
    /// the sign-in away with it; Arc keeps the popup up behind the prompt.
    @Test func itsPagesPasskeySheetKeepsThePopup() {
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(isSheetOnPopup: true)))
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(isSheetOnPopup: true, title: "Cra")))
    }

    @Test func thePopupItsChildWindowsAndItsDevToolsKeepIt() {
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(isPopup: true)))
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(title: "DevTools - chrome-extension://aeblfdkhhhdcdjpifhhbdiojplfjncoa/popup.html")))
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(isChildOfPopup: true)))
    }

    @Test func anyOtherWindowClosesIt() {
        #expect(!ExtensionPopupFocus.keepsPopup(for: .init(title: "Cra")))
        #expect(!ExtensionPopupFocus.keepsPopup(for: .init()))
    }
}
