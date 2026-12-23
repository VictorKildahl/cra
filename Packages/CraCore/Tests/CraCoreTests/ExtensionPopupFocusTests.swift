import CraCore
import Testing

/// An extension popup stays open while its DevTools take focus (GitHub #701), and while its page's alert is up.
struct ExtensionPopupFocusTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/701"))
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

    /// 0.1.70 kept the popup only for a sheet on Chrome's bubble, and "Sign in with a passkey" in a password manager's
    /// popup still lost the popup half a second in. The passkey prompt can hang on the popup's browser window instead,
    /// or come as AuthenticationServices' own window: both keep the popup, as Arc keeps it behind the prompt.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1498"))
    func thePasskeyPromptKeepsThePopupWhereverItHangs() {
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(isSheetOnPopupsWindow: true)))
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(classBundle: "com.apple.AuthenticationServices")))
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(classBundle: "com.apple.AuthenticationServicesCore")))
        #expect(ExtensionPopupFocus.keepsPopup(for: .init(classBundle: "com.apple.ViewBridge")))
    }

    /// Cra's and Chrome's own windows, and AppKit's, still close it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1498"))
    func otherFrameworksWindowsStillCloseIt() {
        #expect(!ExtensionPopupFocus.keepsPopup(for: .init(classBundle: "com.apple.AppKit")))
        #expect(!ExtensionPopupFocus.keepsPopup(for: .init(classBundle: "dk.kildahl.cra")))
        #expect(!ExtensionPopupFocus.keepsPopup(for: .init(classBundle: "org.chromium.Chromium.framework")))
    }

    /// Cra 1.0.0's log: macOS's passkey prompt (NSWindow.ViewBridge.rendezvous) hangs as a sheet on an AppKit sheet on
    /// the popup. Every window up the chain counts, nearest first, so the prompt finds the popup two looks up.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1498"))
    func aSheetOnASheetReachesThePopup() {
        final class Node { var sheetParent: Node?; init(_ p: Node? = nil) { sheetParent = p } }
        let popup = Node(), holder = Node(popup), prompt = Node(holder)
        let chain = ExtensionPopupFocus.sheetChain(from: prompt, sheetParent: { $0.sheetParent })
        #expect(chain.count == 2 && chain[0] === holder && chain[1] === popup)
        #expect(ExtensionPopupFocus.sheetChain(from: popup, sheetParent: { $0.sheetParent }).isEmpty)
        // A chain that loops ends instead of spinning.
        let a = Node(), b = Node(a)
        a.sheetParent = b
        #expect(ExtensionPopupFocus.sheetChain(from: a, sheetParent: { $0.sheetParent }).count == 2)
    }

    /// A press in Cra's window behind the popup only closes it, as in Arc (#2130): Cra closed it and passed the press
    /// on, so the tab under the pointer was picked too. The popup's own windows, its DevTools and its page's dialogs
    /// keep their presses, and so does every window while the page's alert is up (the popup stays then).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2130"))
    func aPressBehindThePopupOnlyClosesIt() {
        #expect(ExtensionPopupFocus.pressOnlyCloses(in: .init(classBundle: "dk.kildahl.cra"), modalDialogUp: false))
        #expect(ExtensionPopupFocus.pressOnlyCloses(in: .init(classBundle: "org.chromium.Chromium.framework"), modalDialogUp: false))
        #expect(!ExtensionPopupFocus.pressOnlyCloses(in: .init(isPopup: true), modalDialogUp: false))
        #expect(!ExtensionPopupFocus.pressOnlyCloses(in: .init(isChildOfPopup: true), modalDialogUp: false))
        #expect(!ExtensionPopupFocus.pressOnlyCloses(in: .init(title: "DevTools - chrome-extension://x/popup.html"), modalDialogUp: false))
        #expect(!ExtensionPopupFocus.pressOnlyCloses(in: .init(classBundle: "dk.kildahl.cra"), modalDialogUp: true))
    }

    /// Closing an extension's popup over a Peek (Escape, window.close(), ⌘W, or a click in the window behind the popup)
    /// returns keyboard focus to the Peek's page (#2304). Switching to another window, opening another popup, or an
    /// overlay holding the keys (command bar, sheet, alert) keeps its focus instead.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2304"))
    func closingPopupOverAPeekReturnsFocusOnlyWhenThePeekStaysInFront() {
        #expect(ExtensionPopupFocus.returnsFocusToPeek(cause: .chrome, hasFrontPeek: true))
        #expect(ExtensionPopupFocus.returnsFocusToPeek(cause: .command, hasFrontPeek: true))
        #expect(ExtensionPopupFocus.returnsFocusToPeek(cause: .outsidePress(inHostWindow: true), hasFrontPeek: true))
        #expect(ExtensionPopupFocus.returnsFocusToPeek(cause: .focusMoved(inHostWindow: true), hasFrontPeek: true))

        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .outsidePress(inHostWindow: false), hasFrontPeek: true))
        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .focusMoved(inHostWindow: false), hasFrontPeek: true))
        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .replaced, hasFrontPeek: true))

        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .chrome, hasFrontPeek: false))
        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .command, hasFrontPeek: false))
        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .outsidePress(inHostWindow: true), hasFrontPeek: false))

        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .chrome, hasFrontPeek: true, newPopupShown: true))
        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .chrome, hasFrontPeek: true, otherWindowTookKeys: true))
        #expect(!ExtensionPopupFocus.returnsFocusToPeek(cause: .chrome, hasFrontPeek: true, hostOverlayHasKeys: true))
    }
}
