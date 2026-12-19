import Foundation

/// How the island player's artwork is loaded (Discussion #761, #2045). A `data:` picture is decoded where it is; an
/// http(s) one on a Chromium page goes through the page's own network (its DevTools session: the page's proxy and
/// profile, no cookies); one on a page in Safari's engine, which has no DevTools session, is fetched as the page's
/// icon is, with no cookies. Before #2045 that last case failed, and the island showed the site's icon in place of the
/// cover (Spotify, Apple Music, Tidal and Deezer open in Safari's engine).
public enum NowPlayingArtworkRoute: Equatable, Sendable {
    case decode
    case pageNetwork
    case direct
    case none

    /// The largest picture kept, decoded or downloaded.
    public static let maxBytes = 4 << 20

    public static func route(for url: String, pageHasDevTools: Bool) -> NowPlayingArtworkRoute {
        if url.hasPrefix("data:") { return .decode }
        guard let scheme = URL(string: url)?.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return .none }
        return pageHasDevTools ? .pageNetwork : .direct
    }

    /// Whether a direct download's answer is kept: a 2xx answer within `maxBytes`. `expected` is the length the answer
    /// announced (-1 when it didn't), so a picture said to be too large is never downloaded at all.
    public static func accepts(status: Int, expected: Int64 = -1, received: Int) -> Bool {
        (200..<300).contains(status) && expected <= Int64(maxBytes) && received > 0 && received <= maxBytes
    }
}
