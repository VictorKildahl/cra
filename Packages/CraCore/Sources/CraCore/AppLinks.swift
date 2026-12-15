import Foundation

/// Addresses a page hands to another app instead of loading (spotify:, zoommtg:, itms-apps:):
/// Chrome's external protocols. In Arc a link, target=_blank link or window.open to one opens no
/// tab: "Open Spotify?" comes up over the page and macOS opens the app (GitHub #207).
public enum AppLinks {
    public enum Kind: Equatable, Sendable {
        /// The engine loads it (http, about:blank, a page's own web+ handler, Chromium's pages).
        case page
        /// Another app's: "Open <app>?" first (Chrome's external protocol dialog).
        case asksFirst
        /// Another app's, opened without asking: Chrome's allowed schemes (mailto:).
        case opens
        /// Never handed to macOS: Chrome's denied schemes (afp: mounts a share) and cra:, Cra's
        /// own scripting scheme, which would reach the installed Cra.
        case refused
    }

    /// Schemes the engines handle themselves, allowed or not: Chromium opens View Page Source
    /// as a view-source: tab, runs a javascript: popup's script and refuses a web page's file: one.
    static let pageSchemes: Set<String> = [
        "http", "https", "about", "blob", "data", "filesystem", "ws", "wss", "file", "javascript",
        "view-source", "chrome", "chrome-extension", "chrome-untrusted", "chrome-search", "devtools",
    ]
    /// The rest of Chrome's kDeniedSchemes (external_protocol_handler.cc), plus cra:.
    static let refusedSchemes: Set<String> = [
        "afp", "disk", "disks", "hcp", "ie.http", "login", "mk", "ms-help", "nntp", "res", "shell",
        "vbscript", "vnd.ms.radio", "cra",
    ]
    /// Chrome's kAllowedSchemes.
    static let openedSchemes: Set<String> = ["mailto", "news", "snews"]

    /// The URL used both to find the receiving app and to open it.
    public static func target(_ address: String) -> URL? {
        switch address.prefix(while: { $0 != ":" }).lowercased() {
        case "ms-powerpoint", "ms-word", "ms-excel":
            // With literal pipes in ofe|u|, URL(string:) escapes the entire path on macOS 27,
            // turning SharePoint's https: into https%3A and %20 into %2520. Read the serialized
            // bytes so Foundation escapes the pipes and preserves the embedded document URL.
            return URL(dataRepresentation: Data(address.utf8), relativeTo: nil)
        default:
            return URL(string: address)
        }
    }

    /// Chrome's flood guard for a page's own redirect to another app (Slack's "Launching…" page
    /// after a sign-in, Spotify's "open in the app" on a first visit): a click asks every time;
    /// without one, a page asks once, then gets nothing until a page loads again (another page,
    /// or this one reloaded: Chrome's Reload button lets it ask again). history.pushState is not
    /// a load, so a page can't buy itself more questions with it. One per tab, in both engines.
    public struct RedirectGuard: Sendable {
        /// This load has had its one question without a click.
        private var asked = false

        public init() {}

        /// A page committed in the main frame (a new page, or a reload): it may ask once again.
        public mutating func pageLoaded() { asked = false }

        /// Whether a request to open another app may ask "Open <app>?".
        public mutating func mayAsk(userGesture: Bool) -> Bool {
            if userGesture { return true }
            if asked { return false }
            asked = true
            return true
        }
    }

    /// Whether a WebKit page's navigation to another app's address may ask "Open <app>?". A link click asks, and so
    /// does any navigation the person started (`userInitiated`, WebKit's word for a click or key press behind it), from
    /// any frame: Apple Music's "Open in Music" is a button whose script sends a hidden frame to music://, as it does
    /// in Safari, and Cra dropped it as "no click" (#1228). Chrome asks for a frame's navigation with a gesture too.
    /// Without one, only the main frame's own redirect asks, once per page load (`redirects`).
    public static func webKitMayAsk(linkClick: Bool, userInitiated: Bool, mainFrame: Bool, redirects: inout RedirectGuard) -> Bool {
        if linkClick || userInitiated { return redirects.mayAsk(userGesture: true) }
        return mainFrame && redirects.mayAsk(userGesture: false)
    }

    /// Whether a request to `url` with no click of its own may still go, once per page load (RedirectGuard):
    /// another app's address, asked about, and mail, opened. Chrome's flood guard lets either through once
    /// without a gesture; Cra let only the first through, so a new window a page sent to mailto: opened
    /// nothing (#684).
    public static func mayGoWithoutClick(_ url: String) -> Bool {
        let k = kind(of: url)
        return k == .asksFirst || k == .opens
    }

    /// Whether the page that asked for another app's address is a new tab or window that never showed a page
    /// (window.open(), then sent to mailto:): it closes once the address is handed to macOS, as Chrome closes
    /// a tab whose first navigation went to an app (external_protocol_handler.cc). It stayed as an empty
    /// about:blank window (#684).
    /// A Little Window or tab opened straight on another app's address (a mail link macOS handed to Cra, #821) never
    /// showed a page either: its address is the app's own, and it closes the same way.
    public static func closesRequester(currentURL: String, canGoBack: Bool) -> Bool {
        !canGoBack && (isBlank(currentURL) || kind(of: currentURL) != .page)
    }

    /// The same, knowing whether the tab ever showed a page (#1221): a new tab whose first navigation went to a web
    /// address that was sent on to an app before it showed anything (an extension's redirect, a site's own) never
    /// showed a page either, though its address is the web one it was opened on. Chrome closes it too: what it
    /// asks is the tab's IsInitialNavigation, not its address. `committedLoad` is whether the navigation under way
    /// committed (a page, an error page), `navigationStarts` how many main-frame navigations it started; only
    /// its very first, still uncommitted, is one that never showed a page. An engine that counts none (0) keeps
    /// the address rule.
    public static func closesRequester(currentURL: String, canGoBack: Bool, committedLoad: Bool, navigationStarts: Int) -> Bool {
        closesRequester(currentURL: currentURL, canGoBack: canGoBack)
            || (!canGoBack && !committedLoad && navigationStarts == 1)
    }

    /// Whether `url` is no page at all: empty, or about:blank with or without a fragment or query.
    static func isBlank(_ url: String) -> Bool {
        url.isEmpty || url == "about:blank" || url.hasPrefix("about:blank#") || url.hasPrefix("about:blank?")
    }

    /// The scheme alone ("mailto:", never the address after it) of another app's link that a page nobody
    /// sees (an agent's windowless tab, a prefetch) clicked or was sent to. Such a page hands nothing to
    /// macOS, so no app opens behind the user's back (#1659); nil when `url` loads as a page.
    public static func agentBlockedScheme(for url: String) -> String? {
        guard kind(of: url) != .page else { return nil }
        return MCPBlocker.sanitizeScheme(url)
    }

    /// What `url` is for a link or window.open that wants a new tab, or a WebKit page's own
    /// navigation to a scheme WebKit doesn't load.
    public static func kind(of url: String) -> Kind {
        guard let colon = url.firstIndex(of: ":") else { return .page }
        let scheme = url[..<colon].lowercased()
        // RFC 3986: a letter, then letters, digits, + - . (anything else is not a scheme).
        guard let first = scheme.first, first.isASCII, first.isLetter,
              scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else { return .page }
        // navigator.registerProtocolHandler's own schemes go to the page that registered them.
        if scheme.hasPrefix("web+") || pageSchemes.contains(scheme) { return .page }
        if refusedSchemes.contains(scheme) { return .refused }
        return openedSchemes.contains(scheme) ? .opens : .asksFirst
    }
}

// MARK: Typed addresses (#604)

extension AppLinks {
    /// What Return does with an address typed in the command bar (⌘T, ⌘L, a Little Window's bar).
    public enum Typed: Equatable, Sendable {
        /// A page: the engine loads it.
        case load
        /// Another app's address with an app that opens it: macOS opens it, no tab. Typed by the person,
        /// it is their click, so no "Open <app>?" first (#604: todoist:// opened nothing, as Arc did).
        case openApp
        /// Another app's address no app here opens: it is searched for, as Chrome treats a scheme
        /// nothing is registered for.
        case search
        /// A scheme never handed to macOS (afp:, cra:): nothing happens.
        case refuse
    }

    /// `appIsCra`: the app macOS has for it is Cra itself (`handsBackToCra`), which is no app to open it (#821).
    public static func typed(_ url: String, hasApp: Bool, appIsCra: Bool = false) -> Typed {
        switch kind(of: url) {
        case .page: return .load
        case .refused: return .refuse
        case .asksFirst, .opens: return hasApp && !appIsCra ? .openApp : .search
        }
    }

    /// Whether the app macOS would open another app's address with is Cra itself: Cra made the Mac's mail app (a
    /// site's registerProtocolHandler for mailto:, or a choice in Mail's settings). Handing the address over sent it
    /// straight back as a link from another app, which opened in a Little Window, which handed it over again, without
    /// end (#821). Chrome doesn't launch a scheme it is the default app for either (external_protocol_handler.cc: it
    /// "would lead to an infinite loop"). Another copy of Cra counts: macOS gives the link to the one running.
    public static func handsBackToCra(handlerBundleID: String?, handlerPath: String?, ownBundleID: String?, ownPath: String) -> Bool {
        if let handlerBundleID, let ownBundleID, handlerBundleID.caseInsensitiveCompare(ownBundleID) == .orderedSame { return true }
        guard let handlerPath else { return false }
        func plain(_ path: String) -> String { path.hasSuffix("/") ? String(path.dropLast()) : path }
        return plain(handlerPath) == plain(ownPath)
    }

    /// "Open <app>?" as Chrome's ExternalProtocolDialog asks it (GitHub #785). The question names the origin that
    /// started the navigation (an extension's chrome.tabs.update is the extension's own origin, tabs_api.cc), else the
    /// page's host. `rememberable`: Chrome may keep an "always allow" for that origin
    /// (ExternalProtocolHandler::MayRememberAllowDecisionsForThisOrigin: a potentially trustworthy origin, https or an
    /// extension's); then the question offers "Always allow <origin> to open links of this type in the associated app",
    /// and once ticked that origin opens the app without asking, as in Chrome and Arc.
    public struct Ask: Equatable, Sendable {
        public let title: String
        public let message: String
        /// The checkbox's words, nil when the question has none.
        public let alwaysAllow: String?
    }

    public static func ask(app: String, initiator: String?, rememberable: Bool, pageHost: String?) -> Ask {
        let who = initiator.map(displayOrigin) ?? pageHost ?? "This site"
        let always = initiator.flatMap { rememberable ? "Always allow \(displayOrigin($0)) to open links of this type in the associated app" : nil }
        return Ask(title: "Open \(app)?", message: "\(who) wants to open this application.", alwaysAllow: always)
    }

    /// An origin ("https://example.com", "chrome-extension://<id>") as Chrome shows it in that dialog
    /// (url_formatter::FormatOriginForSecurityDisplay, OMIT_CRYPTOGRAPHIC): https without its scheme, others with it.
    public static func displayOrigin(_ origin: String) -> String {
        for scheme in ["https://", "wss://"] where origin.lowercased().hasPrefix(scheme) { return String(origin.dropFirst(scheme.count)) }
        return origin
    }
}
