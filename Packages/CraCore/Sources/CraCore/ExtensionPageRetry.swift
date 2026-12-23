import Foundation

/// A tab restored at launch can ask for an extension's page (its options page, say) before
/// Chromium has loaded the extension: `--load-extension` loads the `Extensions` folder after the
/// restored tabs start loading (the same race ForceWebRequestProxyForTest covers for webRequest).
/// Chromium then blocks the page with ERR_BLOCKED_BY_CLIENT and shows its error page until a
/// reload. Arc and Chrome install their extensions before restoring tabs, so the page just loads.
/// Cra loads it again a few times while the extension comes up. An extension that is off or gone
/// in the tab's profile is not retried: its error page is the answer.
public enum ExtensionPageRetry {
    /// net::ERR_BLOCKED_BY_CLIENT.
    public static let blockedByClient = -20
    /// 0.25, 0.5, 1, 2, 4, 4 s: about 12 s in all.
    public static let attempts = 6

    /// The extension ID of a `chrome-extension://<id>/…` address.
    public static func extensionID(of url: String) -> String? {
        guard let u = URLComponents(string: url), u.scheme == "chrome-extension", let id = u.host, !id.isEmpty else { return nil }
        return id
    }

    /// How long to wait before loading `url` again after it failed with `errorCode` for the
    /// `attempt`-th time (0 first), or nil to leave the error. `isOn` says whether the
    /// extension is installed and turned on in the tab's profile.
    public static func delay(url: String, errorCode: Int, attempt: Int, isOn: (String) -> Bool) -> TimeInterval? {
        guard errorCode == blockedByClient, attempt >= 0, attempt < attempts,
              let id = extensionID(of: url), isOn(id) else { return nil }
        return min(0.25 * pow(2, Double(attempt)), 4)
    }
}

/// A new profile's first page waits in the engine until the ad filter has its rules, so nothing is requested
/// unfiltered (bridge.mm, profileIsStartingFilters). The engine gives up after 20 s with ERR_BLOCKED_BY_CLIENT, which
/// a slow Mac reaches at launch: the tab showed an error for a page that was never asked for. Cra asks again, and the
/// engine holds the page as before, so it still can't load ahead of the filter.
public enum HeldPageRetry {
    /// With the first try, 80 s of waiting.
    public static let attempts = 3
    public static let wait: TimeInterval = 0.25

    /// How long to wait before asking for `url` again after it failed with `errorCode`, or nil to show the error.
    /// `navigatingURL` is the last address the page's main frame set off for: a site that a filter blocks did set off,
    /// and its error is the answer.
    public static func delay(url: String, errorCode: Int, navigatingURL: String?, attempt: Int) -> TimeInterval? {
        guard errorCode == ExtensionPageRetry.blockedByClient, attempt >= 0, attempt < attempts, navigatingURL != url,
              let scheme = URLComponents(string: url)?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return wait
    }
}

/// Focus asked for while the engine holds a page's first load for the ad filter (HeldPageRetry): it reaches the blank
/// page that stands there until then, and the page that comes has none, so it got no keys and its date and colour
/// pickers never opened. Cra focuses the tab again as that page commits.
public struct HeldPageFocus: Equatable, Sendable {
    /// The page was focused before its first load had set off.
    public private(set) var waits = false
    public init() {}

    /// The page is focused now. One loading, or with a page, keeps the focus itself.
    public mutating func focused(loading: Bool, committed: Bool) { waits = !loading && !committed }

    /// A page committed: whether to focus it again. Not once another tab has the focus, nor while something else (the
    /// command bar, a text field of Cra's, the find bar, another window) has the keys.
    public mutating func committed(stillFocused: Bool, keysElsewhere: Bool) -> Bool {
        defer { waits = false }
        return waits && stillFocused && !keysElsewhere
    }
}
