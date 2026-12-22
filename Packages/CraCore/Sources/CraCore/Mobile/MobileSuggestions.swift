import CoreGraphics
import Foundation

/// The rows under the iPhone app's search field: what was typed, pages the phone knows that
/// match it, then the search engine's completions, four in all (Arc Search's count).
public enum MobileSuggestions {
    /// Where a page is, its space's name drawn on its own: `prefix` + `space` + `suffix` (#2389).
    public struct Place: Equatable {
        public var prefix: String
        public var space: String
        public var suffix: String

        /// `sentence` with the space's name in slot 0 (`L10n.tr("Today in \(L10nSlots.at(0))")`), so a translation
        /// puts the name where its grammar wants it.
        public init(_ sentence: String, space: String) {
            (prefix, suffix) = L10nSlots.around(sentence)
            self.space = space
        }

        public var text: String { prefix + space + suffix }
    }

    public struct Row: Equatable, Identifiable {
        public enum Kind: Equatable {
            /// Searches the default engine for `text`.
            case search
            /// Opens `text` as an address.
            case address
            /// A page the phone knows, shown by its title (`text`) and site icon.
            case site(url: String)
        }

        public var kind: Kind
        public var text: String
        /// How many leading characters of `text` the user typed. Arc Search draws them grey in a
        /// completion and leaves the row for the typed text itself all black.
        public var typedPrefixLength: Int
        public var place: Place?

        public var id: String { "\(kind)|\(text)" }

        public init(kind: Kind, text: String, typedPrefixLength: Int = 0, place: Place? = nil) {
            self.kind = kind
            self.text = text
            self.typedPrefixLength = typedPrefixLength
            self.place = place
        }
    }

    /// A page the phone already knows (a favorite, an open or archived tab, a pinned tab from the
    /// Mac), offered as a row when what is typed matches it.
    public struct Site: Equatable {
        public var title: String
        public var url: String
        public var place: Place?

        public init(title: String, url: String, place: Place? = nil) {
            self.title = title
            self.url = url
            self.place = place
        }
    }

    /// The Mac's tabs that typed search offers (#650): those pinned in each synced Space and its
    /// Today tabs, newest first, each saying where it lives: "Pinned in <Space>" or "Today in <Space>".
    /// Arc Search's label for a Today tab was not seen; "Today" is what Cra's sidebar calls them.
    public static func macSites(in document: SidebarDocument) -> [Site] {
        MobileSpaces.tabsWithPlace(in: document).enumerated().filter { !$0.element.tab.url.isEmpty }.sorted { left, right in
            switch (left.element.tab.timeLastActiveAt, right.element.tab.timeLastActiveAt) {
            case let (a?, b?): return a == b ? left.offset < right.offset : a > b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return left.offset < right.offset
            }
        }.map { _, entry in
            Site(title: MobileSpaces.tabTitle(item: entry.item, tab: entry.tab), url: entry.tab.url,
                 place: Place(entry.pinned ? L10n.tr("Pinned in \(L10nSlots.at(0))") : L10n.tr("Today in \(L10nSlots.at(0))"), space: entry.space))
        }
    }

    /// At most this many site rows, so the engine keeps at least two of the four.
    public static let maxSiteRows = 2

    /// The rows for `typed`: nothing for an empty field. Arc Search mixes site rows (icon and
    /// title, no "Browse for Me") above and below the typed text's row; here the site whose
    /// address starts with what was typed goes above it, as the likely destination, and a site
    /// matched by its title goes below. Then completions that differ from the typed text and from
    /// each other.
    public static func rows(typed: String, completions: [String], sites: [Site] = [],
                            limit: Int = MobileSearchSheet.visibleRows) -> [Row] {
        let query = typed.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return [] }
        let matches = siteMatches(typed: query, in: sites)
        let shown = Array((matches.byHost + matches.byTitle).prefix(min(maxSiteRows, max(0, limit - 1))))
        let siteRows = shown.map { Row(kind: .site(url: $0.url), text: title(of: $0), place: $0.place) }
        let typedRow = Row(kind: TypedURL.looksLikeURL(query, filePaths: false) ? .address : .search, text: query)
        let leadsWithSite = !matches.byHost.isEmpty && !siteRows.isEmpty
        var rows = leadsWithSite ? [siteRows[0], typedRow] + siteRows.dropFirst() : [typedRow] + siteRows
        var seen: Set<String> = [query.lowercased()]
        for completion in completions {
            guard rows.count < limit else { break }
            let text = completion.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, seen.insert(text.lowercased()).inserted else { continue }
            let typedLength = text.lowercased().hasPrefix(query.lowercased()) ? query.count : 0
            rows.append(Row(kind: .search, text: text, typedPrefixLength: typedLength))
        }
        return rows
    }

    /// The sites that match `typed`: those whose host starts with it (with or without "www."),
    /// and those with a title word starting with each typed word. Each group keeps `sites`'
    /// order, which is the caller's preference; a page listed twice counts once, and only web
    /// pages count.
    public static func siteMatches(typed: String, in sites: [Site]) -> (byHost: [Site], byTitle: [Site]) {
        let query = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return ([], []) }
        let queryWords = words(query)
        var byHost: [Site] = []
        var byTitle: [Site] = []
        var seen: Set<String> = []
        for site in sites {
            guard let url = URL(string: site.url), let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http", let host = url.host?.lowercased(), !host.isEmpty,
                  seen.insert(pageKey(url, host: host)).inserted else { continue }
            if bare(host).hasPrefix(query) || host.hasPrefix(query) {
                byHost.append(site)
            } else if !queryWords.isEmpty {
                let titleWords = words(site.title.lowercased())
                if queryWords.allSatisfy({ word in titleWords.contains { $0.hasPrefix(word) } }) {
                    byTitle.append(site)
                }
            }
        }
        return (byHost, byTitle)
    }

    private static func title(of site: Site) -> String {
        let title = site.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? bare(URL(string: site.url)?.host ?? site.url) : title
    }

    private static func bare(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// One page whatever its scheme, "www.", host case, trailing slash, fragment or default port (80 or 443);
    /// another port is another page. An address that isn't a web page is its own key.
    public static func pageKey(_ address: String) -> String {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), !host.isEmpty else { return address }
        return pageKey(url, host: host)
    }

    /// One page whatever its scheme, "www.", host case, trailing slash, fragment or default port (80 or 443);
    /// another port is another page.
    private static func pageKey(_ url: URL, host: String) -> String {
        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        // Two apps on one machine are two sites.
        let port = url.port.flatMap { $0 == 80 || $0 == 443 ? nil : $0 }
        return bare(host) + (port.map { ":\($0)" } ?? "") + path + (url.query.map { "?" + $0 } ?? "")
    }

    /// The questions Arc Search 1.49 puts under the empty field after its onboarding (Victor's
    /// recording, 1:21), in its order.
    public static let starterQueries = [L10n.tr("how do i make my boss like me"), L10n.tr("lebron vs lebron jr"), L10n.tr("tips for seasonal depression"),
                                        L10n.tr("will tiktok be banned")]

    /// Arc Search 1.13's "initial search suggestions" for someone new: with nothing typed, no
    /// favorites and no search made yet, sample questions fill the rows (Arc Search's own examples).
    public static func starterRows(favorites: Int, hasSearched: Bool, incognito: Bool,
                                   limit: Int = MobileSearchSheet.visibleRows) -> [Row] {
        guard favorites == 0, !hasSearched, !incognito else { return [] }
        return starterQueries.prefix(limit).map { Row(kind: .search, text: $0) }
    }

    /// Scrolling the list: rows pass up under the field one by one and the field takes each
    /// one's text; scrolled back to the top it shows what was typed (60fps.design's clip).
    public enum Scroll {
        /// How many rows have gone under the field at `offset`, the nearer whole row.
        public static func passedRows(offset: CGFloat, rowHeight: CGFloat, count: Int) -> Int {
            guard rowHeight > 0, count > 0 else { return 0 }
            return min(count, max(0, Int((offset / rowHeight).rounded())))
        }

        /// What the field shows at `offset`.
        public static func fieldText(typed: String, rows: [Row], offset: CGFloat, rowHeight: CGFloat) -> String {
            let passed = passedRows(offset: offset, rowHeight: rowHeight, count: rows.count)
            return passed == 0 ? typed : rows[passed - 1].text
        }

        /// Where a flick comes to rest: on a whole row, between the top and the last row in the field.
        public static func restingOffset(_ proposed: CGFloat, rowHeight: CGFloat, count: Int) -> CGFloat {
            guard rowHeight > 0 else { return 0 }
            return CGFloat(passedRows(offset: proposed, rowHeight: rowHeight, count: count)) * rowHeight
        }

        /// The list's scrolling height: every row, plus room for the last one to go under the field.
        public static func contentHeight(count: Int, rowHeight: CGFloat, visibleHeight: CGFloat) -> CGFloat {
            // A single row (what was typed) has nowhere to go.
            count > 1 ? CGFloat(count) * rowHeight + visibleHeight : CGFloat(count) * rowHeight
        }
    }

    /// Where a row goes: the address itself, or the engine's results for the text.
    public static func destination(for row: Row, engine: MobileSearch, browsesForMe: Bool = false) -> String {
        if case .site(let url) = row.kind { return url }
        return destination(forTyped: row.text, engine: engine, kind: row.kind, browsesForMe: browsesForMe)
    }

    /// Where the keyboard's Go key sends what was typed.
    /// `browsesForMe`: Browse for Me is the search engine (and the device can run it), so a
    /// search becomes a Browse for Me tab; an address still opens.
    public static func destination(forTyped typed: String, engine: MobileSearch, kind: Row.Kind? = nil,
                                   browsesForMe: Bool = false) -> String {
        let query = typed.trimmingCharacters(in: .whitespaces)
        let isAddress = kind.map { $0 == .address } ?? TypedURL.looksLikeURL(query, filePaths: false)
        if isAddress { return TypedURL.fromInput(query) }
        return browsesForMe ? MobileBrowseForMe.tabAddress(query: query) : engine.searchURL(query)
    }

    /// The completions in an OpenSearch suggest answer, `["query", ["one", "two", …], …]`, which
    /// Google, DuckDuckGo (`type=list`), Bing and Kagi all send. Google's `client=chrome` answer
    /// may open with `)]}'` and marks site suggestions NAVIGATION; those are left out, since the
    /// rows here are searches.
    public static func completions(fromOpenSearch data: Data) -> [String] {
        var body = data
        if let text = String(data: data, encoding: .utf8), text.hasPrefix(")]}'"),
           let stripped = text.dropFirst(4).data(using: .utf8) {
            body = stripped
        }
        guard let answer = try? JSONSerialization.jsonObject(with: body) as? [Any], answer.count > 1,
              let items = answer[1] as? [Any] else { return [] }
        let types = (answer.count > 4 ? answer[4] as? [String: Any] : nil)?["google:suggesttype"] as? [String] ?? []
        return items.enumerated().compactMap { index, item in
            guard let text = item as? String else { return nil }
            if index < types.count, types[index] == "NAVIGATION" { return nil }
            return text
        }
    }
}
