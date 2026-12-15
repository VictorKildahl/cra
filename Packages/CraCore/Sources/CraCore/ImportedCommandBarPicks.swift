import Foundation

/// Arc's ⌘T memory (GitHub #1726): for each text typed in Arc's command bar, the row picked for it, so after a while
/// "gh" went straight to the page always picked for it. Cra's bar learns the same way (RankingData.queriesToSelected:
/// the learned address gets +150), but the Arc import left Arc's memory behind in StorableCommandBarAdditionalRanking.json,
/// and ⌘T started blank. The picks that carry a web address now come over with the import, in the room Cra's own leave.
public enum ImportedCommandBarPicks {
    /// What the row picked in Arc's bar was.
    public enum Kind: Sendable {
        /// A page: from history, an address typed or suggested, or one of Arc's top domains.
        case page
        /// An open tab, by its page's address: Arc's tab ids mean nothing in Cra, and the address still finds the row.
        case tab
        /// A search's results page. It stays behind: a months-old results page would outrank the live search row
        /// for the same words.
        case search
    }

    /// One of Arc's picks: the text as Arc stored it, the address of the row picked for it, and when (`selectedAt`).
    public struct Pick: Equatable, Sendable {
        public var query: String
        public var url: String
        public var selectedAt: Date?
        public var kind: Kind

        public init(query: String, url: String, selectedAt: Date?, kind: Kind) {
            self.query = query
            self.url = url
            self.selectedAt = selectedAt
            self.kind = kind
        }
    }

    /// As many picks as Cra keeps: SidebarStore.recordQuerySelection drops one past it, and an import fills only the
    /// room under it.
    public static let cap = 500

    /// The key SidebarStore.recordQuerySelection stores a pick under, so the bar finds an imported pick where it
    /// finds its own.
    public static func key(_ typed: String) -> String {
        typed.lowercased().trimmingCharacters(in: .whitespaces)
    }

    /// Every pick with a web address in a StorableCommandBarAdditionalRanking.json, all its profiles together: Cra keeps
    /// one ranking for the data folder. Arc writes `dataByProfile`, keyed by profile, as `[profile, data, …]`, and a
    /// profile's `queriesToSelectedArchetype` as an object; both are read in either form. What can't be read (another
    /// kind of pick, no web address, an empty text, a damaged entry) is left out, so an import never fails on it.
    /// Newest first, undated last, then by text, address and kind: JSONSerialization's objects come out in no set order,
    /// and two reads of one file must give the same plan.
    public static func picks(fromArcRanking data: Data) -> [Pick] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        let profiles: [Any]
        switch root["dataByProfile"] {
        case let byName as [String: Any]: profiles = Array(byName.values)
        // The profiles' own entries are objects too, with no queriesToSelectedArchetype: they add nothing.
        case let list as [Any]: profiles = list
        default: return []
        }
        let picks = profiles.flatMap { profile in
            entries((profile as? [String: Any])?["queriesToSelectedArchetype"]).compactMap { pick($0.typed, $0.selection) }
        }
        return picks.sorted { a, b in
            if let first = newer(a.selectedAt, than: b.selectedAt) { return first }
            if a.query != b.query { return a.query < b.query }
            if a.url != b.url { return a.url < b.url }
            return rank(a.kind) < rank(b.kind)
        }
    }

    /// `ranking` with Arc's picks in the room it has left. Cra's own win: a text Cra has a pick for keeps it, whichever
    /// page Arc picked. Of several picks for one text (two profiles, "GitHub" and "github"), the newest counts, and at
    /// the same moment a page before a tab. The newest fill the room first and undated ones last, so the result never
    /// holds more than `cap`, and a ranking already past it (a file from before the cap) gains and loses nothing.
    /// Searches stay behind. commandUsage and recentlySwitchedToTabs come back as they were: Arc's command keys and tab
    /// ids mean nothing in Cra.
    public static func merging(_ picks: [Pick], into ranking: RankingData) -> RankingData {
        let room = cap - ranking.queriesToSelected.count
        guard room > 0 else { return ranking }
        var best: [String: Pick] = [:]
        for pick in picks where pick.kind != .search {
            let k = key(pick.query)
            guard !k.isEmpty, ranking.queriesToSelected[k] == nil else { continue }
            if let known = best[k], !comesFirst(pick, known) { continue }
            best[k] = pick
        }
        let order = best.sorted { a, b in comesFirst(a.value, b.value) || (!comesFirst(b.value, a.value) && a.key < b.key) }
        var merged = ranking
        for (k, pick) in order.prefix(room) { merged.queriesToSelected[k] = pick.url }
        return merged
    }

    /// The newer pick first, then an undated one; at the same moment a page, a tab, then a search; then by address, so
    /// the result doesn't depend on the order Arc's profiles were read in.
    private static func comesFirst(_ a: Pick, _ b: Pick) -> Bool {
        if let first = newer(a.selectedAt, than: b.selectedAt) { return first }
        if a.kind != b.kind { return rank(a.kind) < rank(b.kind) }
        return a.url < b.url
    }

    /// Whether a pick made at `a` is newer than one made at `b`, an undated pick older than any; nil for the same moment.
    private static func newer(_ a: Date?, than b: Date?) -> Bool? {
        guard a != b else { return nil }
        guard let a else { return false }
        guard let b else { return true }
        return a > b
    }

    private static func rank(_ kind: Kind) -> Int {
        switch kind {
        case .page: return 0
        case .tab: return 1
        case .search: return 2
        }
    }

    /// A profile's texts and what was picked for each: an object, or `[text, pick, text, pick…]`, where a text that is
    /// no string or has no pick after it is stepped over (Importers.swift reads StorableSidebar.json's pairs the same way).
    private static func entries(_ map: Any?) -> [(typed: String, selection: [String: Any])] {
        if let object = map as? [String: Any] {
            return object.compactMap { typed, selection in (selection as? [String: Any]).map { (typed, $0) } }
        }
        guard let list = map as? [Any] else { return [] }
        var out: [(typed: String, selection: [String: Any])] = []
        var i = 0
        while i + 1 < list.count {
            if let typed = list[i] as? String, let selection = list[i + 1] as? [String: Any] {
                out.append((typed, selection))
                i += 2
            } else {
                i += 1
            }
        }
        return out
    }

    /// `{"archetype": {"type", "associatedValues": {"associatedValue0": row}}, "selectedAt": seconds since 2001}`. The
    /// row's address is its `url`, else its own `associatedValues.url`, else its `originalURL`. A search typed and never
    /// sent (`searchWhatYouTyped`) holds only its text, with no row and no address.
    private static func pick(_ typed: String, _ selection: [String: Any]) -> Pick? {
        guard !key(typed).isEmpty,
              let archetype = selection["archetype"] as? [String: Any],
              let row = (archetype["associatedValues"] as? [String: Any])?["associatedValue0"] as? [String: Any],
              let kind = kind(archetype["type"] as? String ?? "", subtype: row["type"] as? String ?? "") else { return nil }
        let inner = row["associatedValues"] as? [String: Any]
        guard let url = [row["url"], inner?["url"], row["originalURL"]].lazy.compactMap({ $0 as? String }).first(where: { !$0.isEmpty }),
              isWebAddress(url) else { return nil }
        let selectedAt = (selection["selectedAt"] as? Double).map { Date(timeIntervalSinceReferenceDate: $0) }
        return Pick(query: typed, url: url, selectedAt: selectedAt, kind: kind)
    }

    /// Arc's result archetypes (docs/arc-reverse-engineering.md, Command bar). Any other (a command, a bookmark, an
    /// answer) stays behind.
    private static func kind(_ type: String, subtype: String) -> Kind? {
        switch type {
        case "topDomain": return .page
        case "tab": return .tab
        case "chromiumArchetype":
            switch subtype {
            case "chromiumHistory", "chromiumNavigateWhatYouTyped", "chromiumNavigateSuggestion": return .page
            case "chromiumSearchWhatYouTyped", "chromiumSearchSuggestion", "chromiumSearchHistory": return .search
            default: return nil
            }
        default: return nil
        }
    }

    private static let notInAnAddress = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    /// http or https with nothing an address can't hold: the bar gives its boost to rows with this very address.
    private static func isWebAddress(_ url: String) -> Bool {
        let lower = url.lowercased()
        return (lower.hasPrefix("http://") || lower.hasPrefix("https://")) && url.rangeOfCharacter(from: notInAnAddress) == nil
    }
}
