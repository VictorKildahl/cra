import Foundation

/// Which pages Notify Me may watch. A watched page is loaded unseen, on a schedule, long after the person looked at
/// it, so it gets the same limits as 5-Second Previews' fetches: web pages only, and nothing on this Mac or the local
/// network (a router's admin page, a dev server). Nothing from a private window is kept.
public enum PageWatchPolicy {
    public enum Refusal: Equatable, Sendable {
        /// Not http or https (a file, cra://, chrome://, a PDF viewer's own address).
        case notAWebPage
        /// The page is in an incognito window.
        case incognito
        /// The host is on this Mac or the local network, or the address carries a user name or password
        /// (`LinkSummaryFetchPolicy.target`).
        case localNetwork

        public var message: String {
            switch self {
            case .notAWebPage: L10n.tr("Only web pages can be watched.")
            case .incognito: L10n.tr("Pages in an Incognito window can't be watched.")
            case .localNetwork: L10n.tr("Pages on this Mac or your local network can't be watched.")
            }
        }
    }

    /// Why `url` may not be watched, or nil when it may. The app also asks this of the address a check's page ended
    /// up at after redirects, before reading it.
    public static func refusal(url: String, incognito: Bool) -> Refusal? {
        if incognito { return .incognito }
        guard let scheme = URL(string: url)?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return .notAWebPage }
        // The fetch policy's check, not a copy: it also refuses the hexadecimal and octal IPv4 forms Chromium
        // would turn into a private address after a host check had passed them.
        guard LinkSummaryFetchPolicy.target(url, httpsOnly: false) != nil else { return .localNetwork }
        return nil
    }

    /// A document request a check's page is about to send, as DevTools reports it paused (`Fetch.requestPaused`):
    /// the watched address, each redirect of it, and each frame's document.
    public struct PausedRequest: Equatable, Sendable {
        public let id: String
        public let url: String
        public let frameID: String
        /// False for a web address on this Mac or the local network. The check runs unseen with the profile's
        /// cookies, so a public page must not be able to send it there: by the time the page has loaded and
        /// `loadRefusal` sees where it ended up, the request has been made.
        public let isAllowed: Bool
    }

    /// `params` of a `Fetch.requestPaused` event, or nil when it names no request. What isn't http or https goes
    /// nowhere on the network (about:blank, data:, blob: in a frame) and is allowed.
    public static func pausedRequest(_ params: String) -> PausedRequest? {
        guard let json = try? JSONSerialization.jsonObject(with: Data(params.utf8)) as? [String: Any],
              let id = json["requestId"] as? String, !id.isEmpty else { return nil }
        let url = (json["request"] as? [String: Any])?["url"] as? String ?? ""
        let scheme = URL(string: url)?.scheme?.lowercased()
        let allowed = !url.isEmpty && (scheme == "http" || scheme == "https" ? refusal(url: url, incognito: false) == nil : scheme != nil)
        return PausedRequest(id: id, url: url, frameID: json["frameId"] as? String ?? "", isAllowed: allowed)
    }

    public static func canWatch(url: String, incognito: Bool) -> Bool {
        refusal(url: url, incognito: incognito) == nil
    }

    /// Why a check's page must not become the watch's snapshot.
    public enum LoadRefusal: Equatable, Sendable {
        /// Redirects ended somewhere `refusal` refuses: the local network, or no web page (Chromium's error page).
        case notAllowed(Refusal)
        /// The server answered 400 or above: its error page is not the page being watched.
        case errorStatus(Int)
        /// Redirected to a sign-in page: the profile was signed out of the site.
        case signIn
    }

    /// Why the page a check of `watchedURL` loaded, at `finalURL` after redirects with HTTP status `status` (0 when
    /// unknown), is no snapshot, or nil when it is one. Snapshotting a sign-in or error page would report the page as
    /// changed twice, once when it broke and once when it came back, and the model would judge the sign-in form.
    public static func loadRefusal(watchedURL: String, finalURL: String, status: Int) -> LoadRefusal? {
        if let refusal = refusal(url: finalURL, incognito: false) { return .notAllowed(refusal) }
        if status >= 400 { return .errorStatus(status) }
        // A watch on a sign-in page itself (a status page behind one) keeps its own address.
        if PageWatches.address(finalURL) != PageWatches.address(watchedURL), isSignIn(finalURL), !isSignIn(watchedURL) {
            return .signIn
        }
        return nil
    }

    /// Hosts and path segments sign-in pages use: accounts.google.com, login.microsoftonline.com, github.com/login,
    /// amazon.com/ap/signin, /oauth/authorize. Only asked of an address the watched page redirected to, so a word
    /// that also names an ordinary page costs at most a check recorded as failed.
    static func isSignIn(_ url: String) -> Bool {
        guard let u = URL(string: url) else { return false }
        let firstLabel = u.host()?.lowercased().split(separator: ".").first.map(String.init) ?? ""
        if signInHosts.contains(firstLabel) { return true }
        return u.path().lowercased().split(separator: "/").contains { signInSegments.contains(String($0)) }
    }

    static let signInHosts: Set<String> = ["login", "signin", "accounts", "auth", "sso", "idp"]
    static let signInSegments: Set<String> = ["login", "log-in", "logon", "signin", "sign-in", "sign_in", "auth", "authorize",
                                              "oauth", "oauth2", "sso", "saml"]
}
