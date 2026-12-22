import Foundation

/// The command bar's ranking pieces that need no store (SuggestionEngine, GitHub #617): how much a
/// recent visit lifts a row, which switches count, the empty bar's most recent tabs, and the space the
/// typed text names. At 5,000 tabs a keystroke built a Date() twice per matching tab and the empty bar
/// sorted every tab to take seven.
public enum CommandBarRanking {
    /// Switches to a tab this recent count towards its rank.
    public static let switchWindow: TimeInterval = 7 * 86400

    /// What a visit `age` seconds ago adds to a row's score (nil: never visited).
    public static func recencyBoost(age: TimeInterval?) -> Double {
        guard let age else { return 0 }
        if age < 600 { return 30 }
        if age < 3600 { return 22 }
        if age < 86400 { return 14 }
        if age < switchWindow { return 7 }
        return 0
    }

    /// How many of `switches` fall in the last week before `now`, at most 10.
    public static func recentSwitches(_ switches: [Date]?, now: Date) -> Int {
        guard let switches else { return 0 }
        let since = now.addingTimeInterval(-switchWindow)
        return min(switches.lazy.filter { $0 > since }.count, 10)
    }

    /// Drop switches that can no longer affect ranking, once when loading commandbar.json.
    public static func pruneExpiredSwitches(in ranking: inout RankingData, now: Date) {
        let since = now.addingTimeInterval(-switchWindow)
        ranking.recentlySwitchedToTabs = ranking.recentlySwitchedToTabs.compactMapValues { dates in
            let recent = dates.filter { $0 > since }
            return recent.isEmpty ? nil : recent
        }
    }

    /// The `count` items with the latest `date`, latest first, ties in their given order: what sorting all
    /// of them and taking the first `count` gave, in one pass with no full sort.
    public static func mostRecent<T>(_ items: some Sequence<T>, count: Int, date: (T) -> Date) -> [T] {
        guard count > 0 else { return [] }
        var top: [(item: T, date: Date)] = []
        top.reserveCapacity(count + 1)
        for item in items {
            let d = date(item)
            if top.count == count, let last = top.last, d.isAtOrBefore(last.date) { continue }
            // After the last one with a date at least as late: ties keep their order.
            let at = top.firstIndex { $0.date < d } ?? top.count
            top.insert((item, d), at: at)
            if top.count > count { top.removeLast() }
        }
        return top.map(\.item)
    }

    /// Bounded top-K collector by descending score (ties in first-seen order), collapsing duplicate primary keys
    /// in place so repeated archived URLs do not crowd out unique results.
    public struct TopScored<Item> {
        public let capacity: Int
        private struct Entry {
            let key: String
            var item: Item
            var score: Double
            let order: Int
        }
        private var entries: [Entry] = []
        private var keyIndex: [String: Int] = [:]
        private var nextOrder = 0

        public init(capacity: Int) {
            self.capacity = max(1, capacity)
            entries.reserveCapacity(self.capacity + 1)
            keyIndex.reserveCapacity(self.capacity + 1)
        }

        public var minScore: Double? {
            entries.count == capacity ? entries.last?.score : nil
        }

        public mutating func consider(key: String, score: Double, item: () -> Item) {
            consider(score: score, key: { key }, item: item)
        }

        public mutating func consider(score: Double, key: () -> String, item: () -> Item) {
            if entries.count == capacity, let last = entries.last, score <= last.score { return }
            let k = key()
            if let existing = keyIndex[k] {
                guard score > entries[existing].score else { return }
                let order = entries[existing].order
                entries.remove(at: existing)
                let entry = Entry(key: k, item: item(), score: score, order: order)
                let at = insertionIndex(score: score, order: order)
                entries.insert(entry, at: at)
                rebuildKeyIndex(from: min(existing, at))
                return
            }
            let order = nextOrder
            nextOrder += 1
            let entry = Entry(key: k, item: item(), score: score, order: order)
            let at = insertionIndex(score: score, order: order)
            entries.insert(entry, at: at)
            if entries.count > capacity {
                let removed = entries.removeLast()
                keyIndex.removeValue(forKey: removed.key)
            }
            rebuildKeyIndex(from: at)
        }

        public var items: [Item] { entries.map(\.item) }

        private func insertionIndex(score: Double, order: Int) -> Int {
            var lo = 0, hi = entries.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                let e = entries[mid]
                if e.score > score || (e.score == score && e.order < order) {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            return lo
        }

        private mutating func rebuildKeyIndex(from start: Int) {
            for i in start..<entries.count { keyIndex[entries[i].key] = i }
        }
    }

    /// Which of the ranked `rows` goes above the typed search: the one whose space's name (`spaceTitle`, nil for a row
    /// that switches to no space) the typed text `q` names (`namesSpace`). Arc lists "Focus on FINANCE" first for
    /// "finan" and selects it, so Return goes to the space. With several, the exact name wins ("rndm": RNDM before
    /// RNDM EU), then the shortest name, then the rank order. Nil for a single letter or an address ("localhost").
    /// When the text ended in a space (`endsInSpace`), only a space whose name has each typed word whole counts, so "new "
    /// finds New York and not News, whatever the order of the two.
    public static func leadingSpace<T>(_ q: String, endsInSpace: Bool = false, in rows: some Sequence<T>, spaceTitle: (T) -> String?) -> Int? {
        guard q.count >= 2, !TypedURL.looksLikeURL(q) else { return nil }
        let typed = q.lowercased()
        var best: (index: Int, exact: Bool, length: Int)?
        for (i, row) in rows.enumerated() {
            guard let name = spaceTitle(row)?.lowercased(), namesSpace(typed, name: name), !endsInSpace || namesWholeWords(typed, name: name) else { continue }
            let exact = name == typed
            if let b = best, b.exact || (!exact && b.length <= name.count) { continue }
            best = (i, exact, name.count)
        }
        return best?.index
    }

    /// Whether the typed text `q` names the space called `name`, in any case: the whole name starts with it ("finan",
    /// FINANCE), as in Arc, or each typed word starts a word of the name, in order, from its first word ("lo s" and
    /// "lo spac ne", LONG SPACE NEME), past Arc. The match starts at the name's first word: a word from inside the name
    /// ("proj", Side Projects; "space", LONG SPACE NEME) would take Return from a search that shares a word with the space.
    public static func namesSpace(_ q: String, name: String) -> Bool {
        let q = q.lowercased(), name = name.lowercased()
        if name.hasPrefix(q) { return true }
        let typed = CommandBarScore.Query(q).tokens.map(\.text)
        let words = CommandBarScore.Key(title: name, url: "", host: "").words
        return typed.count <= words.count && zip(typed, words).allSatisfy { $1.hasPrefix($0) }
    }

    /// Letters typed before a command whose name they start is lifted over the pages (`namedCommand`): two letters start
    /// too many names ("re": Reload, Rename, Restore…) to pick one over the pages.
    public static let liftsCommandFrom = 3

    /// The command the bar lists among its first rows, as an index of the ranked `rows`, nil for none: the top row when
    /// it's a command the text names (`named`: "sett", Settings), and otherwise, from `liftsCommandFrom` letters of `q`,
    /// the best-ranked command whose name the text starts (`startsName`). Arc lists a command the text names near the top
    /// in general ("new" → Add Split View, "clear" → Clear Cache and Refresh, above the typed row); Cra led with one only
    /// when no page outranked it, so "dar" left "Extension: Dark Reader" under darkreader.org, two Chrome Web Store pages
    /// and an archived help tab, out of the five rows in view (#1775, mareszhar).
    public static func namedCommand<T>(_ q: String, in rows: [T], named: (T) -> Bool, startsName: (T) -> Bool) -> Int? {
        if let first = rows.first, named(first) { return 0 }
        guard q.trimmingCharacters(in: .whitespaces).count >= liftsCommandFrom else { return nil }
        return rows.firstIndex(where: startsName)
    }

    /// Where `namedCommand`'s row goes once the first row is placed: first (`.command`), or right under the typed row
    /// when the completing row leads, above the pages. A space's lead (its row, the completing row and the typed row)
    /// leaves the command where it ranked, and `.typed` has none.
    public static func namedCommandSlot(_ first: FirstRow) -> Int? {
        switch first {
        case .command: return 0
        case .completion: return 2
        case .space, .typed: return nil
        }
    }

    /// The row the command bar lists first and selects.
    public enum FirstRow: Equatable {
        /// The space's "Focus on" row at this index of the ranked rows. The row that completed the text, if any, comes
        /// next, then the typed row, and the field completes nothing, so Return goes to the space.
        case space(Int)
        /// The row at this index, which supplies the inline completion; the typed row comes next.
        case completion(Int)
        /// The command the text names (`namedCommand`: "sett", Settings); the typed row comes next (Arc 1.171).
        case command
        /// The typed row.
        case typed
    }

    /// What goes first in the command bar: `typed`, the text as typed, before the rest of the bar trims it; `space`,
    /// `leadingSpace`'s row and its space's name; `completion`, the row whose address completes the text; `command`,
    /// whether the top row is a command the text names. A space the text names goes before a completing address: with
    /// spaces RNDM and RNDM EU and a tab on rndm-ad…, "rndm" put the tab first, completed the text to its address, and
    /// left the space's row out of the five shown. A command the text names keeps the first row while nothing completes,
    /// unless a space follows whole words of the name: Arc puts "Focus on RT" first for "rt ". "print " with a space
    /// called Printing keeps Print first, as "print" only starts the name.
    public static func firstRow(_ typed: String, space: (index: Int, name: String)?, completion: Int?, command: Bool) -> FirstRow {
        let commandLeads = command && completion == nil
        if let space, !commandLeads || typed.hasSuffix(" ") && namesWholeWords(typed, name: space.name) { return .space(space.index) }
        if let completion { return .completion(completion) }
        return command ? .command : .typed
    }

    /// Whether each typed word of `q` is the whole word of `name` in its place, from its first word, in any case:
    /// "rndm eu" for RNDM EU, but not "new" for News or "rndm e" for RNDM EU.
    static func namesWholeWords(_ q: String, name: String) -> Bool {
        let typed = CommandBarScore.Key(title: q.lowercased(), url: "", host: "").words
        let words = CommandBarScore.Key(title: name.lowercased(), url: "", host: "").words
        return !typed.isEmpty && typed.count <= words.count && zip(typed, words).allSatisfy { $0 == $1 }
    }
}
