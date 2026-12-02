import Foundation

/// Which window a tab an extension opens with chrome.tabs.create goes to (GitHub #1066). Chrome makes the tab in the
/// profile of the window it opens in: off the record when the extension, allowed in incognito, opens it from an incognito
/// window (Imagus Reborn's O on a hovered picture, by the page's tab or in the page's window). Such a tab stays in
/// incognito, as in Chrome: the incognito window it came from, else the one in use last, else a new one. Cra put every
/// one in a normal window, on the normal profile's history and cookies.
public enum ExtensionTabWindow: Equatable, Sendable {
    /// The normal window in use (a tab in a space on the extension's profile, ExtensionPagePlacement).
    case normal
    /// That incognito window.
    case incognito(UUID)
    /// A new incognito window.
    case newIncognito

    /// `offTheRecord`: Chrome made the tab off the record. `openerWindow`: the window of the page Chrome made it through,
    /// with whether it is incognito. `incognitoWindows`: the open incognito windows, the one in use last first.
    public static func place(offTheRecord: Bool, openerWindow: (id: UUID, incognito: Bool)?, incognitoWindows: [UUID]) -> ExtensionTabWindow {
        guard offTheRecord else { return .normal }
        if let opener = openerWindow, opener.incognito { return .incognito(opener.id) }
        return incognitoWindows.first.map { .incognito($0) } ?? .newIncognito
    }
}
