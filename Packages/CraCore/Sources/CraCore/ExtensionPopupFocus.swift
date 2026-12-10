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
        public var title: String

        public init(isPopup: Bool = false, isChildOfPopup: Bool = false, isModalDialog: Bool = false,
                    isSheetOnPopup: Bool = false, title: String = "") {
            self.isPopup = isPopup
            self.isChildOfPopup = isChildOfPopup
            self.isModalDialog = isModalDialog
            self.isSheetOnPopup = isSheetOnPopup
            self.title = title
        }
    }

    /// Whether the popup stays open while `window` takes focus or a press. Its page's alert taking the keys closed
    /// the popup under it: that took the page away while its alert closed, and Chrome focused the page on its way
    /// out (crash-extension-popup-alert, 0.1.61–0.1.63). Its page's passkey sheet taking the keys closed the popup the
    /// same way, and the sheet with it: a password manager's "Sign in with a passkey" flashed the sheet and lost both
    /// (0.1.69, since passkeys go through macOS's sheet). Arc keeps the popup up behind the passkey prompt.
    public static func keepsPopup(for window: Window) -> Bool {
        window.isPopup || window.isChildOfPopup || window.isSheetOnPopup || window.isModalDialog
            || isDevTools(title: window.title)
    }

    /// Whether a request to close the popup (⌘W, a click elsewhere, another window taking focus) closes it now. Not
    /// while an app-modal dialog is up: that is the popup's page asking, and its page must outlive the answer. The
    /// popup stays until the dialog is answered, as everything under an app-modal dialog does.
    public static func closes(whileModalDialogUp modal: Bool) -> Bool {
        !modal
    }
}
