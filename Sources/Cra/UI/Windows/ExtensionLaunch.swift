import Foundation

/// What a click on an extension's button does (toolbar, sidebar URL pill, Extensions menu,
/// a shortcut): MainWindowController performs it. Only an extension installed and turned on in
/// the focused page's profile runs; one turned off in chrome://extensions is out of the toolbar
/// and the menus (GitHub #41) and must not be reached from a stale button or a shortcut either.
enum ExtensionLaunch: Equatable {
    case nothing
    /// Chrome's action on the focused page; its popup hangs from the toolbar.
    case runAction
    /// No page for Chrome's popup to attach to: the popup page in a popup-sized window.
    case popupWindow(url: String)
    /// No popup at all: the options page, else Chrome's details page for the extension.
    case openTab(url: String)

    struct Extension: Equatable {
        let id: String
        var popupPath: String?
        var optionsPath: String?
        var enabled = true
    }

    /// `available`: the extensions of the focused page's profile. `hasPage`: a page and a
    /// toolbar to anchor Chrome's popup. `onWebKitPage`: the page plays in Safari's engine
    /// (docs/protected-media.md), where Chrome can't run an action: an extension with a popup
    /// opens it in a window of its own (1Password's, to copy a login), one without does nothing.
    /// `noTab`: a normal window with no tab selected, where `tablessPages` open instead of the popup.
    static func decide(_ id: String, available: [Extension], hasPage: Bool, onWebKitPage: Bool = false,
                       noTab: Bool = false) -> ExtensionLaunch {
        guard let e = available.first(where: { $0.id == id }), e.enabled else { return .nothing }
        if onWebKitPage { return runsOnWebKitPage(e) ? fallback(e) : .nothing }
        if hasPage { return .runAction }
        if noTab, let page = tablessPages[e.id] { return .openTab(url: "chrome-extension://\(e.id)/\(page)") }
        return fallback(e)
    }

    /// Extensions whose popup closes itself at once when no tab is active (it asks for the active tab first),
    /// by id, with the page of their own that opens in a tab instead (PR #1646). NordPass 7.13.8.
    static let tablessPages = ["eiaeiblijfjekdanodkjadfinkhbfgcd": "app.html"]

    /// Whether its button works on a WebKit page (else it dims there): only a popup can open
    /// without the page, and it can't fill the page or see it.
    static func runsOnWebKitPage(_ e: Extension) -> Bool { e.enabled && e.popupPath != nil }

    /// Also what follows when Chrome could not run the action on the page.
    static func fallback(_ e: Extension) -> ExtensionLaunch {
        guard e.enabled else { return .nothing }
        let base = "chrome-extension://\(e.id)/"
        if let popup = e.popupPath { return .popupWindow(url: base + popup) }
        return .openTab(url: e.optionsPath.map { base + $0 } ?? "chrome://extensions/?id=\(e.id)")
    }
}
