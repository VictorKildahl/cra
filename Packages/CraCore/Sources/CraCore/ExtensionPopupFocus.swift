import Foundation

/// Which windows taking focus leave an extension's popup open. Chrome closes a popup when it loses focus,
/// except to the DevTools inspecting it (GitHub #701): Inspect in the popup's menu opens Chromium's own
/// DevTools window, titled "DevTools - chrome-extension://<id>/<page>", and the popup stays while it's
/// inspected. Cra closed it as for any other window, so Inspect did nothing.
public enum ExtensionPopupFocus {
    public static func isDevTools(title: String) -> Bool {
        title == "DevTools" || title.hasPrefix("DevTools - ")
    }

    /// A window of Cra's that took focus, or a press, and how it stands to the popup on screen: the popup itself
    /// (Cra's frame or Chrome's bubble), a child window of the bubble (a select's menu, a permission bubble), a sheet
    /// on it, or the app-modal dialog in front. Chrome shows a popup page's alert(), confirm() and prompt() app-modal
    /// (tabs have Cra's own sheets), so that dialog is the popup's page asking something. A sheet on the popup is
    /// macOS's passkey sheet (navigator.credentials from the popup's page): Chrome presents it on the page's own
    /// window, which for a popup is the bubble, and a sheet is no child window.
    public struct Window: Equatable, Sendable {
        public var isPopup: Bool
        public var isChildOfPopup: Bool
        public var isModalDialog: Bool
        public var isSheetOnPopup: Bool
        /// A sheet on the browser window the popup hangs from (#1498: the passkey sheet may go there rather than on
        /// the bubble, when Chrome anchors macOS's prompt on the page's top-level window).
        public var isSheetOnPopupsWindow: Bool
        /// The bundle of the window's class: macOS's own passkey prompt comes from AuthenticationServices (#1498).
        public var classBundle: String
        public var title: String

        public init(isPopup: Bool = false, isChildOfPopup: Bool = false, isModalDialog: Bool = false,
                    isSheetOnPopup: Bool = false, isSheetOnPopupsWindow: Bool = false, classBundle: String = "",
                    title: String = "") {
            self.isPopup = isPopup
            self.isChildOfPopup = isChildOfPopup
            self.isModalDialog = isModalDialog
            self.isSheetOnPopup = isSheetOnPopup
            self.isSheetOnPopupsWindow = isSheetOnPopupsWindow
            self.classBundle = classBundle
            self.title = title
        }
    }

    /// The windows `window` hangs from as a sheet, nearest first. macOS's passkey prompt is a sheet on a sheet: an
    /// AppKit window hangs on the popup, and the prompt itself (a ViewBridge window, whose class reports Cra's bundle)
    /// hangs on that one, so one look up found no popup and the prompt closed it (#1498, Cra 1.0.0's log). `limit` stops
    /// a chain that loops.
    public static func sheetChain<W: AnyObject>(from window: W, sheetParent: (W) -> W?, limit: Int = 8) -> [W] {
        var chain: [W] = []
        var next = sheetParent(window)
        while let w = next, chain.count < limit, !chain.contains(where: { $0 === w }) {
            chain.append(w)
            next = sheetParent(w)
        }
        return chain
    }

    /// macOS's credential prompts (the passkey sheet, iCloud Keychain's) and the view service windows that host them.
    public static func isSystemCredentialPrompt(classBundle: String) -> Bool {
        classBundle.hasPrefix("com.apple.AuthenticationServices") || classBundle == "com.apple.ViewBridge"
    }

    /// Whether the popup stays open while `window` takes focus or a press. Its page's alert taking the keys closed
    /// the popup under it: that took the page away while its alert closed, and Chrome focused the page on its way
    /// out (crash-extension-popup-alert, 0.1.61–0.1.63). Its page's passkey sheet taking the keys closed the popup the
    /// same way, and the sheet with it: a password manager's "Sign in with a passkey" flashed the sheet and lost both
    /// (0.1.69, since passkeys go through macOS's sheet). Arc keeps the popup up behind the passkey prompt.
    /// 0.1.70 kept it for a sheet on the bubble only, and a password manager's popup still went (#1498): the prompt
    /// may hang on the popup's browser window, or come as a window of AuthenticationServices' own, so both keep it too.
    public static func keepsPopup(for window: Window) -> Bool {
        window.isPopup || window.isChildOfPopup || window.isSheetOnPopup || window.isModalDialog
            || window.isSheetOnPopupsWindow || isSystemCredentialPrompt(classBundle: window.classBundle)
            || isDevTools(title: window.title)
    }

    /// Whether a request to close the popup (⌘W, a click elsewhere, another window taking focus) closes it now. Not
    /// while an app-modal dialog is up: that is the popup's page asking, and its page must outlive the answer. The
    /// popup stays until the dialog is answered, as everything under an app-modal dialog does.
    public static func closes(whileModalDialogUp modal: Bool) -> Bool {
        !modal
    }

    /// Whether a press in `window` does nothing but close the popup, as in Arc (#2130): there the press on the window
    /// behind takes the keys back and closes the popup on the way down, and goes no further (no tab selected, no
    /// button pressed, no link followed). Cra closed the popup and passed the press on, so it also picked the tab under
    /// it. A press the popup keeps, or one under its page's dialog (which leaves the popup open), is the window's own.
    public static func pressOnlyCloses(in window: Window, modalDialogUp: Bool) -> Bool {
        !keepsPopup(for: window) && closes(whileModalDialogUp: modalDialogUp)
    }

    /// Why an extension's popup closed, to decide whether keyboard focus returns to a Peek still over the popup's
    /// window (#2304).
    public enum CloseCause: Equatable, Sendable {
        /// Chrome closed its own bubble (Escape in the popup, or the popup calling `window.close()`).
        case chrome
        /// Cra closed the popup itself (⌘W, its close button, or toggling its extension button or shortcut).
        case command
        /// A press outside the popup closed it; `inHostWindow` is true when the press landed on the browser window
        /// hosting the Peek (its card, dim backdrop, sidebar or toolbar), false for another window of Cra's.
        case outsidePress(inHostWindow: Bool)
        /// Another window took key focus; `inHostWindow` is true only when the browser window hosting the Peek itself
        /// became key (not another browser window, Settings, a panel or a sheet).
        case focusMoved(inHostWindow: Bool)
        /// Replaced by another extension's popup opening right away.
        case replaced
    }

    /// Whether closing an extension's popup returns keyboard focus to the Peek over the popup's window (#2304).
    /// Escape, the popup closing itself, ⌘W or a press in the window behind the popup (which only closes it, #2130)
    /// leave the Peek still in front, so keys go back to its page. Moving focus to another window, opening another
    /// popup, or an overlay on the window (the command bar, a sheet, an alert) keeps the keys it took.
    public static func returnsFocusToPeek(
        cause: CloseCause,
        hasFrontPeek: Bool,
        newPopupShown: Bool = false,
        otherWindowTookKeys: Bool = false,
        hostOverlayHasKeys: Bool = false
    ) -> Bool {
        guard hasFrontPeek, !newPopupShown, !otherWindowTookKeys, !hostOverlayHasKeys else { return false }
        switch cause {
        case .chrome, .command:
            return true
        case .outsidePress(let inHostWindow), .focusMoved(let inHostWindow):
            return inHostWindow
        case .replaced:
            return false
        }
    }
}
