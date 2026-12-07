import Foundation

/// Standard blocks YouTube's ads as Brave's default does (asked on X, 7 Dec 2026), not only Strict (#845). YouTube
/// changes how it serves ads every few weeks, and what keeps its videos playing without them is uBlock Origin's own
/// YouTube rules, kept current by its volunteers: a script that rewrites one of YouTube's inline scripts, request
/// edits, and the data pruning. So while Cra's built-in lists are on, Cra fetches uBlock filters and uBlock filters –
/// Quick fixes as it fetches Strict's lists, and runs only their rules for YouTube's own sites. The rest of those lists
/// stays Strict's. A list the person already subscribes to (Strict) runs whole instead.
public enum StandardYouTubeRules {
    /// The lists YouTube's rules come from.
    public static let sources = [DesktopFilterList.ublockFiltersAddress, DesktopFilterList.ublockQuickFixesAddress]

    /// YouTube's sites: the rules for them, and only those, run on Standard.
    static let hosts = ["youtube.com", "youtube-nocookie.com", "youtubekids.com"]

    /// The lists Standard fetches for YouTube: none while the built-in lists are off, and none the person subscribes
    /// to already. `sources` stands in for the default ones (a scenario's local copy).
    public static func addresses(builtInSources: [String], subscribed: [String], sources: [String] = sources) -> [String] {
        guard !builtInSources.isEmpty else { return [] }
        return sources.filter { !subscribed.contains($0) }
    }

    /// The page rules of `list` for YouTube's sites alone: scriptlets, element and procedural hiding, and their
    /// exceptions, each naming only YouTube's hosts (a rule for every site, or one shared with other sites, stays out).
    public static func rules(_ list: CachedBlocklist) -> [String] {
        list.hidingRules.filter(isYouTubeOnly)
    }

    static func isYouTubeOnly(_ line: String) -> Bool {
        guard let parts = FilterList.cosmetic(line), let domains = PageRuleDomains.parse(String(parts.domains)),
              !domains.only.isEmpty else { return false }
        return domains.only.allSatisfy(isYouTube)
    }

    static func isYouTube(_ host: String) -> Bool {
        hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
