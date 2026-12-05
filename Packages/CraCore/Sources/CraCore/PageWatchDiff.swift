import Foundation

/// Notify Me's plain-code comparison of a page with its last snapshot, so the model only runs when the text changed.
///
/// A snapshot is the page's readable text as lines: each trimmed, its runs of whitespace made one space, empty lines
/// dropped, a line repeated right below itself kept once. Two lines are the same when they match ignoring case, so a
/// page that only reflowed, re-indented or changed a heading's case is unchanged.
///
/// The diff counts lines, not their order: a line that only moved is neither added nor removed. Watching is about
/// what a page says (a price, a date, "In stock"), and a list re-sorted or a block of teasers moved is not that. It
/// also keeps the comparison linear on long pages, where a longest-common-subsequence diff is quadratic.
///
/// Nothing tries to recognise clocks, "5 minutes ago" or view counters: a rule for digits would also hide the price
/// a person asked about, and no test can pin what pages print. Such lines reach the model, whose instructions name
/// them as noise, and a watch whose page changes at every check shows it in its history.
public struct PageWatchDiff: Equatable, Sendable {
    /// A snapshot keeps the page's first 32 KiB of normalised text: ten watches stay well under a megabyte in
    /// page-watches.json, and a page longer than that is watched for its top part, where prices and notices sit.
    public static let maximumSnapshotBytes = 32_768
    /// A longer line (a paragraph the page wrote as one) is kept as its first 300 characters.
    public static let maximumLineLength = 300
    /// The most added, and the most removed, lines a diff carries; the prompt may show fewer (`PageWatchPrompt.fit`).
    public static let maximumLines = 40

    /// Lines on the new page that the old one didn't have, in page order, at most `maximumLines`.
    public let added: [String]
    /// Lines of the old page that are gone, in page order, at most `maximumLines`.
    public let removed: [String]
    /// How many lines were added and removed in all, before the cap.
    public let addedCount: Int
    public let removedCount: Int
    /// Every added and removed line, in page order: what `focused` picks from and `signature` is made of.
    let allAdded: [String]
    let allRemoved: [String]

    public var isEmpty: Bool { addedCount == 0 && removedCount == 0 }
    /// More lines changed than `added` and `removed` hold.
    public var isTruncated: Bool { addedCount > added.count || removedCount > removed.count }

    /// Both arguments are snapshots (`lines(from:)`).
    public init(old: [String], new: [String]) {
        var oldCounts: [String: Int] = [:]
        for line in old { oldCounts[Self.key(line), default: 0] += 1 }
        var newCounts: [String: Int] = [:]
        for line in new { newCounts[Self.key(line), default: 0] += 1 }
        var added: [String] = []
        for line in new {
            let k = Self.key(line)
            if let n = oldCounts[k], n > 0 { oldCounts[k] = n - 1 } else { added.append(line) }
        }
        var removed: [String] = []
        for line in old {
            let k = Self.key(line)
            if let n = newCounts[k], n > 0 { newCounts[k] = n - 1 } else { removed.append(line) }
        }
        addedCount = added.count
        removedCount = removed.count
        allAdded = added
        allRemoved = removed
        self.added = Array(added.prefix(Self.maximumLines))
        self.removed = Array(removed.prefix(Self.maximumLines))
    }

    private init(added: [String], removed: [String], of diff: PageWatchDiff) {
        self.added = added
        self.removed = removed
        addedCount = diff.addedCount
        removedCount = diff.removedCount
        allAdded = diff.allAdded
        allRemoved = diff.allRemoved
    }

    /// Whether `line` is one of the removed lines, those past the cap included.
    public func removes(_ line: String) -> Bool {
        let k = Self.key(line)
        return allRemoved.contains { Self.key($0) == k }
    }

    /// The whole change as one short string: the same lines added and removed give the same one, in any order and
    /// case. A watch keeps these for changes it dismissed (`PageWatch.dismissed`).
    public var signature: String {
        // FNV-1a, 64 bits: stable across launches (Hasher isn't), and CraCore has no CryptoKit.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
        }
        for line in allAdded.map(Self.key).sorted() { mix("+" + line + "\n") }
        for line in allRemoved.map(Self.key).sorted() { mix("-" + line + "\n") }
        return String(hash, radix: 16)
    }

    /// This change with the lines that have most to do with `query` as its `added` and `removed`, the most relevant
    /// first, when more changed than a diff carries; itself otherwise. A long page that changed in many places (a news
    /// front, a listing) then still shows the model the line that was asked about, where the first forty in page
    /// order would cut it off and the check would record that nothing asked for had changed.
    ///
    /// A line scores by the query's words it has, a rare word among the changed lines counting for more than one
    /// every line has. `amountsFirst` puts lines that have a number before those that don't: the amount asked about
    /// ("$279.99") often stands on a line without the word for it.
    public func focused(on query: String, amountsFirst: Bool = false) -> PageWatchDiff {
        guard isTruncated else { return self }
        let words = Set(Self.words(query))
        return PageWatchDiff(added: Self.most(allAdded, words: words, amountsFirst: amountsFirst),
                             removed: Self.most(allRemoved, words: words, amountsFirst: amountsFirst), of: self)
    }

    static func most(_ lines: [String], words: Set<String>, amountsFirst: Bool) -> [String] {
        guard lines.count > maximumLines else { return lines }
        let lineWords = lines.map { Set(Self.words($0)) }
        var weight: [String: Double] = [:]
        for word in words {
            let having = lineWords.filter { has($0, word) }.count
            weight[word] = having == 0 ? 0 : log(1 + Double(lines.count) / Double(having))
        }
        let scored = lines.indices.map { i -> (index: Int, amount: Bool, score: Double) in
            let score = words.reduce(0.0) { $0 + (has(lineWords[i], $1) ? weight[$1] ?? 0 : 0) }
            return (i, amountsFirst && !PageWatchAmount.numbers(in: lines[i]).isEmpty, score)
        }
        let ordered = scored.sorted {
            if $0.amount != $1.amount { return $0.amount }
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.index < $1.index
        }
        return ordered.prefix(maximumLines).map { lines[$0.index] }
    }

    /// A line's or a query's words: lowercased runs of letters and digits, three characters or more.
    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 }
    }

    /// Whether `word` is among `words`, or one of them is the same word in another form: one starts with the other
    /// and the shorter has at least four characters ("ticket" and "tickets", "Preis" and "Preise").
    static func has(_ words: Set<String>, _ word: String) -> Bool {
        if words.contains(word) { return true }
        return words.contains { other in
            let (short, long) = other.count < word.count ? (other, word) : (word, other)
            return short.count >= 4 && long.hasPrefix(short)
        }
    }

    /// The snapshot of a page's text (`AskOnPageContent`'s readable text, or any text with one block per line).
    public static func lines(from text: String) -> [String] {
        var result: [String] = []
        var bytes = 0
        var last: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let words = raw.split(whereSeparator: \.isWhitespace)
            guard !words.isEmpty else { continue }
            let line = String(words.joined(separator: " ").prefix(maximumLineLength))
            let k = key(line)
            if k == last { continue }
            bytes += line.utf8.count
            // Whole lines only: a line cut in half would read as a change once the page grows above it.
            if bytes > maximumSnapshotBytes { break }
            result.append(line)
            last = k
        }
        return result
    }

    /// `lines` normalised and bounded again: what a stored snapshot is held to, whatever wrote it.
    public static func snapshot(_ lines: [String]) -> [String] {
        Self.lines(from: lines.joined(separator: "\n"))
    }

    /// What two lines must share to be the same line.
    static func key(_ line: String) -> String { line.lowercased() }
}
