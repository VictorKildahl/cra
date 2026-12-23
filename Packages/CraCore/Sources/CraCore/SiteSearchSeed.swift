import Foundation

/// Arc's sites as rows of each profile's Chromium `keywords` table, where Arc put them (docs/arc-reverse-engineering.md,
/// Site Search; #2563): the search engines page then lists what Tab offers, and Chromium's own remove, deactivate and
/// rename decide it. Cra puts them in once per profile, and `SiteSearch.all` stands in until it has.
public enum SiteSearchSeed {
    /// What seeding does for one of Arc's sites.
    public enum Step: Equatable, Sendable {
        /// The profile has no row for the site: one goes in, active, and not Chromium's to replace when the site is visited.
        case add(ChromiumSearchEngine)
        /// Chromium added the site by itself as it was searched on, and left it inactive: it becomes active.
        case activate(keyword: String)

        /// As the engine takes it (CraEngineRuntime.seedSiteSearches): step, keyword, and an added row's name and url.
        public var fields: [String: String] {
            switch self {
            case .add(let row): ["step": "add", "keyword": row.keyword, "name": row.name, "url": row.url]
            case .activate(let keyword): ["step": "activate", "keyword": keyword]
            }
        }

        var keyword: String {
            switch self {
            case .add(let row): row.keyword
            case .activate(let keyword): keyword
            }
        }
    }

    /// The marker in the profile's folder, written once the seed's rows are in Web Data: a profile with one is seeded, so a
    /// site removed after that never comes back. Only whether it is there counts.
    public static let fileName = "Cra Site Search Seed"
    public static let fileContents = Data("seeded\n".utf8)

    /// The steps for a profile whose keywords are `rows`. A site a row already stands for keeps it as it is: one the
    /// user added, edited or activated, and one deactivated, which stays off. Only a site Chromium added by itself and
    /// left inactive is activated; one it named after the host it searched on (open.spotify.com for Spotify) also gets
    /// the site's own row, so the site still answers from its first letter.
    public static func steps(for rows: [ChromiumSearchEngine], sites: [SiteSearch] = SiteSearch.all) -> [Step] {
        sites.flatMap { site -> [Step] in
            let own = rows.filter { $0.starterPackID == 0 && row($0, standsFor: site) }
            guard !own.isEmpty else { return [.add(row(for: site))] }
            guard own.allSatisfy(\.isAddedByChromiumInactive) else { return [] }
            if let underHost = own.first(where: { $0.keyword.lowercased() == site.host }) { return [.activate(keyword: underHost.keyword)] }
            return [.activate(keyword: own[0].keyword), .add(row(for: site))]
        }
    }

    /// The row one of Arc's sites becomes: its name, its host as the keyword, its address with Chromium's placeholder.
    public static func row(for site: SiteSearch) -> ChromiumSearchEngine {
        ChromiumSearchEngine(name: site.name, keyword: site.host, url: site.template, safeForAutoreplace: false, isActive: 1)
    }

    /// Whether `row` is the site's: under the site's keyword; or, under a keyword that isn't another of Arc's sites (x.com
    /// and twitter.com search the same page), Chromium's own row for the site's search page, or a row the user made with
    /// the site's own search address under a keyword of their own ("yt"). A user's other search on that page (GitHub's
    /// issues as "ghi") isn't the site's.
    static func row(_ row: ChromiumSearchEngine, standsFor site: SiteSearch) -> Bool {
        let keyword = row.keyword.lowercased()
        if keyword == site.host { return true }
        if SiteSearch.all.contains(where: { $0.host == keyword }) { return false }
        if row.isAddedByChromium {
            guard let page = searchPage(row.url) else { return false }
            return page == searchPage(site.template)
        }
        return searchAddress(row.url) == searchAddress(site.template)
    }

    /// Host, without `www.`, and path of a search address with no words: "youtube.com/results", "google.com/maps/search".
    private static func searchPage(_ template: String) -> String? {
        guard let url = URL(string: ChromiumSearchEngine.expand(template, query: "")), var host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
        return host + path
    }

    /// A search address without its scheme, `www.`, optional placeholders ("page={startPage?}") and tracking
    /// ("utm_source=opensearch"), as Chromium's row for a site carries them and Arc's address doesn't.
    private static func searchAddress(_ template: String) -> String {
        var rest = Substring(template.lowercased())
        for scheme in ["https://", "http://"] where rest.hasPrefix(scheme) { rest = rest.dropFirst(scheme.count) }
        if rest.hasPrefix("www.") { rest = rest.dropFirst(4) }
        let fragment = rest.firstIndex(of: "#").map { String(rest[$0...]) } ?? ""
        if let hash = rest.firstIndex(of: "#") { rest = rest[..<hash] }
        guard let question = rest.firstIndex(of: "?") else { return String(rest) + fragment }
        let kept = rest[rest.index(after: question)...].split(separator: "&").filter { part in
            let value = part.split(separator: "=", maxSplits: 1).last ?? ""
            return !(value.hasPrefix("{") && value.hasSuffix("?}")) && !part.hasPrefix("utm_")
        }
        return String(rest[..<question]) + "?" + kept.joined(separator: "&") + fragment
    }

    /// Whether rows read from Web Data show a seed's write landed: Chromium writes the table up to five seconds after the
    /// seed, all its queued keyword changes at once, and a quit or crash before that loses the rows. Any row the seed
    /// added is there, or for a seed that only activated, one it activated is active; a step the user undid in those
    /// seconds (YouTube removed) doesn't hold it back.
    public static func landed(_ steps: [Step], in rows: [ChromiumSearchEngine]) -> Bool {
        func has(_ keyword: String, active: Bool) -> Bool {
            rows.contains { $0.keyword.lowercased() == keyword.lowercased() && (!active || $0.isActive == 1) }
        }
        let added = steps.compactMap { step -> String? in
            guard case .add(let row) = step else { return nil }
            return row.keyword
        }
        guard added.isEmpty else { return added.contains { has($0, active: false) } }
        return steps.contains { has($0.keyword, active: true) }
    }

    /// The sites Tab offers from what a profile's typed text starts, from one letter on (#1244): Arc's list until the
    /// profile is seeded, then the profile's rows under those sites' keywords, in Arc's order. A site removed or
    /// deactivated on the search engines page then offers nothing, and one given another keyword answers to that.
    public static func sites(seeded: Bool, keywords: [ChromiumSearchEngine]) -> [SiteSearch] {
        guard seeded else { return SiteSearch.all }
        let offered = keywords.filter(\.takesTab)
        return SiteSearch.all.compactMap { site in offered.first { $0.keyword.lowercased() == site.host }.map(SiteSearch.init) }
    }
}

extension ChromiumSearchEngine {
    /// A site Chromium added by itself as it was searched on.
    var isAddedByChromium: Bool { safeForAutoreplace && prepopulateID == 0 && starterPackID == 0 }

    /// One Chromium added by itself and never activated, edited or deactivated.
    var isAddedByChromiumInactive: Bool { isAddedByChromium && isActive == 0 }
}
