import Foundation

/// A sheet over a Settings page with rows of its own that a search finds (scripts/settings-index.py's SHEETS).
public enum SettingsSheet: String, Hashable, Sendable {
    /// Privacy ▸ Block lists ▸ Advanced….
    case blockLists
}

/// One thing Settings names that a search can find (Discussion #1089): a row, a section, or a switch or button
/// inside one, with the tab and page it is on. `SettingsIndex.entries` lists them, generated from the panes by
/// scripts/settings-index.py.
public struct SettingsEntry: Hashable, Sendable {
    public let tab: SettingsTab
    /// The page of the tab it is on, for a tab with pages (SettingsTab.pages).
    public let page: SettingsPage?
    /// The section header it is under, if any ("" for none, and for a section itself).
    public let section: String
    public let title: String
    public let detail: String
    /// The row marks itself in its pane, so picking it scrolls to it and lights it. A plain button or switch
    /// doesn't: picking it goes to its section's header instead.
    public let marked: Bool
    /// Words that find it too, though Settings doesn't show them: "Dia" on each row that brings Dia's look or behavior
    /// (scripts/settings-index.py's KEYWORDS).
    public let keywords: String
    /// The sheet of its page it is on, which picking it opens; nil for what is on the page itself.
    public let sheet: SettingsSheet?

    public init(tab: SettingsTab, page: SettingsPage? = nil, section: String, title: String, detail: String, marked: Bool,
                keywords: String = "", sheet: SettingsSheet? = nil) {
        self.tab = tab
        self.page = page
        self.section = section
        self.title = title
        self.detail = detail
        self.marked = marked
        self.keywords = keywords
        self.sheet = sheet
    }

    /// Where picking it goes: its tab, on its page.
    public var place: SettingsPlace { SettingsPlace(tab, page: page) }

    /// "Design ▸ Sidebar ▸ Folders": the tab, its page and the section, each when there is one.
    public func trail(fullName: String = "") -> String {
        [tab.title(fullName: fullName), page?.title ?? "", L10n.lookup(section)].filter { !$0.isEmpty }.joined(separator: " ▸ ")
    }

    /// The title of the row its pane scrolls to and lights when it is picked: its own, or its section's. Nil when
    /// neither is on screen to find (a button outside any section, a title with a value spliced in).
    public var target: String? {
        if marked { return title.contains("…") && !title.hasSuffix("…") ? nil : title }
        return section.isEmpty ? nil : section
    }
}

/// The index Settings search looks through.
public enum SettingsIndex {}

/// Settings search (Discussion #1089, not in Arc: Arc's Settings has no search field). Every word typed has to
/// start a word somewhere in the entry (its title, detail, section, tab or keywords), so "dark" finds "Dark Mode" and
/// "Switch to Dark Mode" but "ark" finds neither; case and accents don't count. Chinese, Japanese and Thai put no spaces
/// between words, so a word typed in them may stand anywhere in the text. Titles rank above sections and
/// tabs, which rank above details and keywords; a title the whole query starts ranks first. In another language
/// (#240) an entry is found by its English words and by its translation's.
public enum SettingsSearch {
    /// Whether a key no field or control in Settings took opens the search: "/", as on many websites.
    public static func opens(typing characters: String?, modifiers: KeyChord.Modifiers) -> Bool {
        characters == "/" && modifiers.isDisjoint(with: [.command, .control, .option])
    }

    public static func results(for query: String, in entries: [SettingsEntry] = SettingsIndex.entries,
                               limit: Int = 60) -> [SettingsEntry] {
        let terms = words(query)
        guard !terms.isEmpty else { return [] }
        let phrase = terms.joined(separator: " ")
        var scored: [(entry: SettingsEntry, score: Int, order: Int)] = []
        for (order, e) in entries.enumerated() {
            let title = bothWords(e.title), detail = bothWords(e.detail) + words(e.keywords)
            let place = bothWords(e.section) + words((e.page?.title ?? "") + " " + e.tab.title)
            var score = 0
            var all = true
            for t in terms {
                let inside = t.first.map(isUnspaced) ?? false
                let found = { (word: String) in inside ? word.contains(t) : word.hasPrefix(t) }
                if title.contains(where: found) { score += 3 }
                else if place.contains(where: found) { score += 2 }
                else if detail.contains(where: found) { score += 1 }
                else { all = false; break }
            }
            guard all else { continue }
            let titles = Set([words(e.title), words(L10n.lookup(e.title))].map { $0.joined(separator: " ") })
            if titles.contains(where: { $0.hasPrefix(phrase) }) { score += 6 } else if titles.contains(where: { $0.contains(phrase) }) { score += 3 }
            scored.append((e, score, order))
        }
        var seen = Set<String>()
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
            .map(\.entry)
            .filter { seen.insert($0.place.name + "/" + $0.title).inserted }
            .prefix(limit)
            .map { $0 }
    }

    /// The words of `s` and of its translation into Cra's language, when it has one.
    static func bothWords(_ s: String) -> [String] {
        let translated = L10n.lookup(s)
        return translated == s ? words(s) : words(s) + words(translated)
    }

    /// Lowercased, accent-free words: letters and digits, with ⌘ ⌥ ⇧ ⌃ kept as words of their own, each in American
    /// spelling as Settings writes it. Text in a script without spaces is one word up to the next sign, space or word in
    /// another script: "在Cra中打开" is 在, cra and 中打开.
    static func words(_ s: String) -> [String] {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var out: [String] = []
        var word = ""
        for ch in folded {
            if ch.isLetter || ch.isNumber {
                if let last = word.last, isUnspaced(last) != isUnspaced(ch) { out.append(american(word)); word = "" }
                word.append(ch)
            } else {
                if !word.isEmpty { out.append(american(word)); word = "" }
                if "⌘⌥⇧⌃".contains(ch) { out.append(String(ch)) }
            }
        }
        if !word.isEmpty { out.append(american(word)) }
        return out
    }

    /// A letter of a script written without spaces between words: Chinese and Japanese, Thai, Lao, Burmese and Khmer.
    private static func isUnspaced(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        switch v {
        case 0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
             0x20000...0x3FFFF, 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF: return true
        default: return false
        }
    }

    /// British beginnings of words and the American ones Settings uses, so "favourites" finds Favorites (#1678).
    private static let britishStems: [(String, String)] = [
        ("favour", "favor"), ("colour", "color"), ("behaviour", "behavior"), ("honour", "honor"), ("grey", "gray"),
        ("customis", "customiz"), ("personalis", "personaliz"), ("organis", "organiz"), ("synchronis", "synchroniz"),
        ("optimis", "optimiz"), ("minimis", "minimiz"), ("maximis", "maximiz"), ("recognis", "recogniz"),
        ("prioritis", "prioritiz"), ("summaris", "summariz"), ("authoris", "authoriz"), ("dialogue", "dialog"),
    ]
    /// Whole British words whose American spelling isn't just a different beginning.
    private static let britishWords: [String: String] = [
        "centre": "center", "centred": "centered", "centres": "centers", "licence": "license", "licences": "licenses",
        "cancelled": "canceled", "cancelling": "canceling",
    ]

    static func american(_ word: String) -> String {
        if let whole = britishWords[word] { return whole }
        for (british, us) in britishStems where word.hasPrefix(british) { return us + word.dropFirst(british.count) }
        return word
    }
}
