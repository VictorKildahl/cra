import Foundation

/// The home page's row: the sites visited most in the space's profile, from Cra's own history (history.json), so it
/// asks nothing of the engine and nothing leaves the Mac. A site is a host (www. dropped); its visits are summed, each
/// page's weighted by how recent its last visit was, so a site used every day this month outranks one used a lot a
/// year ago.
public enum FrequentSites {
    /// Tiles in the row at most.
    public static let limit = 8
    /// A page's visits count half after this many days since its last visit, a quarter after twice as many.
    public static let halfLifeDays: Double = 30
    /// Under this score a site isn't shown (one visit about four months ago).
    public static let minimumScore: Double = 0.06

    public struct Site: Equatable, Codable, Sendable {
        /// The host without www., as the row and Hide know it.
        public let host: String
        /// What the tile opens: the site's front page.
        public let url: String
        /// The name under the tile.
        public let title: String

        public init(host: String, url: String, title: String) {
            self.host = host
            self.url = url
            self.title = title
        }
    }

    /// The host a page counts under: lowercased, without www.; nil for what isn't a website.
    public static func hostKey(_ url: String) -> String? {
        guard let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = u.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// The sites to show, best first.
    /// - Parameters:
    ///   - profile: the space's profile; a page visited only on another profile doesn't count (CommandBarProfileScope).
    ///   - hidden: hosts taken off the row (AppSettings.homeHiddenSites).
    public static func top(_ history: [HistoryEntry], profile: UUID?, hidden: [String], now: Date, limit: Int = limit) -> [Site] {
        let hiddenSet = Set(hidden.map { $0.lowercased() })
        struct Tally { var score = 0.0; var last = Date.distantPast; var https = false; var rootTitle: String?; var visits = 0 }
        var tallies: [String: Tally] = [:]
        for entry in history where CommandBarProfileScope.suggests(entry, on: profile) {
            guard let host = hostKey(entry.url), !hiddenSet.contains(host) else { continue }
            let days = max(0, now.timeIntervalSince(entry.lastVisit) / 86_400)
            var t = tallies[host] ?? Tally()
            t.score += Double(max(entry.visitCount, 1)) * pow(0.5, days / halfLifeDays)
            t.visits += max(entry.visitCount, 1)
            if entry.lastVisit > t.last { t.last = entry.lastVisit }
            if entry.url.lowercased().hasPrefix("https:") { t.https = true }
            if isFrontPage(entry.url), !entry.title.isEmpty { t.rootTitle = entry.title }
            tallies[host] = t
        }
        let ranked = tallies.filter { $0.value.score >= minimumScore }.sorted { a, b in
            if a.value.score != b.value.score { return a.value.score > b.value.score }
            if a.value.last != b.value.last { return a.value.last > b.value.last }
            return a.key < b.key
        }
        return ranked.prefix(max(0, limit)).map { host, t in
            Site(host: host, url: "\(t.https ? "https" : "http")://\(host)/", title: title(host: host, frontPageTitle: t.rootTitle))
        }
    }

    /// The tile's name: the front page's own title when it is short and plain ("GitHub", "YouTube"), else the host
    /// without its last label, capitalised ("News.ycombinator", "Figma"), which reads well under a small icon.
    public static func title(host: String, frontPageTitle: String?) -> String {
        if let t = frontPageTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.count <= 20,
           !["|", " - ", " — ", " – ", ":", "·", "(", "@"].contains(where: t.contains) {
            return t
        }
        var parts = host.split(separator: ".").map(String.init)
        if parts.count > 1 { parts.removeLast() }
        // A two-letter second level (co.uk, com.au) goes too.
        if parts.count > 1, let last = parts.last, ["co", "com", "org", "net", "ac", "gov"].contains(last) { parts.removeLast() }
        let name = parts.joined(separator: ".")
        // Capitalised, as the names of the sites that have a title of their own are.
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    private static func isFrontPage(_ url: String) -> Bool {
        guard let u = URL(string: url) else { return false }
        return (u.path.isEmpty || u.path == "/") && u.query == nil
    }
}
