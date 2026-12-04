import Foundation

/// Every SF Symbol the icon picker's search can offer, with the SF Symbols app's categories and
/// search keywords ("home" finds `house`). The data is a snapshot (SFSymbolCatalog+Data.swift,
/// written by scripts/make-sf-symbol-catalog.py) rather than the system's own metadata read at run
/// time: there is no public API for the list, the files beside the glyphs are undocumented, and
/// the iPhone has none. The snapshot comes from the newest macOS, so a catalog is built for the OS
/// it runs on and leaves out what that OS can't draw yet.
public struct SFSymbolCatalog: Sendable {
    public struct Category: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        /// The symbol that stands for the category, as in the SF Symbols app's sidebar.
        public let icon: String
    }

    public enum Platform: Sendable { case macOS, iOS }

    /// Browsing order: category by category, as the SF Symbols app groups them.
    public let symbols: [String]
    /// Only categories with at least one symbol on this OS.
    public let categories: [Category]
    private let entries: [Entry]

    struct Entry: Sendable {
        let name: String
        let release: String
        let categories: [String]
        /// The name between its dots: `house.fill` is "house" and "fill".
        let parts: [String]
        /// The SF Symbols app's search keywords, a word each ("credit card" is two), lowercased.
        let words: [String]
    }

    /// The symbols `platform` at `version` can draw.
    public init(platform: Platform, version: OperatingSystemVersion) {
        let releases = Self.releaseData
        let entries = Self.parsed.filter { entry in
            guard let first = releases[entry.release] else { return false }
            return Self.version(platform == .macOS ? first.macOS : first.iOS, isAtMost: version)
        }
        let used = Set(entries.flatMap(\.categories))
        self.entries = entries
        symbols = entries.map(\.name)
        categories = Self.categoryData.filter { used.contains($0.0) }.map { Category(id: $0.0, title: $0.1, icon: $0.2) }
    }

    /// The symbols matching every word of `query`, in `category` (nil: all of them), best first.
    /// A word can match a whole part of the name (`star`, `star.fill`), the start of a part
    /// (`moon.stars`), the start of a keyword ("home" finds `house`) or letters inside a word
    /// ("code" finds `qrcode`), in that order, and a symbol ranks by its weakest word. Ties go to
    /// names that start with a typed word, then to shorter names. Return picks the first result,
    /// so "star" has to put `star` there.
    public func search(_ query: String, in category: Category.ID? = nil) -> [String] {
        let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var ranked: [Int] = []
        var browsed: [String] = []
        for (index, entry) in entries.enumerated() {
            if let category, !entry.categories.contains(category) { continue }
            guard !terms.isEmpty else { browsed.append(entry.name); continue }
            var weakest = Match.part
            var matchesAll = true
            for term in terms {
                guard let match = Self.match(term, entry) else { matchesAll = false; break }
                weakest = max(weakest, match)
            }
            guard matchesAll else { continue }
            let leads = terms.contains { entry.parts[0].utf8.starts(with: $0.utf8) }
            // Packed into one Int so the sort compares numbers: match, lead, length, browsing order.
            ranked.append(((weakest.rawValue * 2 + (leads ? 0 : 1)) << 8 | min(entry.name.utf8.count, 255)) << 20 | index)
        }
        guard !terms.isEmpty else { return browsed }
        ranked.sort()
        return ranked.map { entries[$0 & 0xFFFFF].name }
    }

    private enum Match: Int, Comparable {
        case part, partPrefix, keyword, inside
        static func < (a: Match, b: Match) -> Bool { a.rawValue < b.rawValue }
    }

    private static func match(_ term: String, _ entry: Entry) -> Match? {
        let wanted = term.utf8
        var best: Match?
        for part in entry.parts where part.utf8.starts(with: wanted) {
            if part.utf8.count == wanted.count { return .part }
            best = .partPrefix
        }
        if let best { return best }
        if entry.words.contains(where: { $0.utf8.starts(with: wanted) }) { return .keyword }
        return entry.name.contains(term) ? .inside : nil
    }

    private static let parsed: [Entry] = rowData.split(separator: "\n").compactMap { line in
        let fields = line.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 4, !fields[0].isEmpty else { return nil }
        return Entry(name: String(fields[0]), release: String(fields[1]),
                     categories: fields[2].split(separator: ",").map(String.init),
                     parts: fields[0].split(separator: ".").map(String.init),
                     words: fields[3].lowercased().split { $0 == "," || $0 == " " }.map(String.init))
    }

    /// "14.0" against the running version: only major and minor count, as in name_availability.plist.
    static func version(_ text: String, isAtMost version: OperatingSystemVersion) -> Bool {
        let parts = text.split(separator: ".").compactMap { Int($0) }
        let major = parts.first ?? .max, minor = parts.count > 1 ? parts[1] : 0
        return (major, minor) <= (version.majorVersion, version.minorVersion)
    }
}

extension SFSymbolCatalog {
    /// What the Icon tab's grid draws from, chosen in the menu beside its search field.
    public enum Scope: Hashable, Sendable {
        /// The picker's own list (Arc's 56, then Cra's extras), until something is typed.
        case suggested
        case all
        case category(Category.ID)
    }

    /// The Icon tab's grid. Searching the suggestions alone would find next to nothing, so a query
    /// typed there searches every symbol.
    public func pickerResults(query: String, scope: Scope, suggestions: [String]) -> [String] {
        switch scope {
        case .suggested:
            query.trimmingCharacters(in: .whitespaces).isEmpty ? suggestions : search(query)
        case .all:
            search(query)
        case .category(let id):
            search(query, in: id)
        }
    }

    /// What Return in the search field picks: the first match, or nothing while the field is
    /// empty (the first cell is then just where the grid starts).
    public func returnPick(query: String, scope: Scope, suggestions: [String]) -> String? {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return pickerResults(query: query, scope: scope, suggestions: suggestions).first
    }

    /// Where the tab opens: on the suggestions, unless the current symbol came from the search and
    /// would not be there to show as chosen.
    public func openingScope(current: String?, suggestions: [String]) -> Scope {
        guard let current, !suggestions.contains(current), symbols.contains(current) else { return .suggested }
        return .all
    }
}
