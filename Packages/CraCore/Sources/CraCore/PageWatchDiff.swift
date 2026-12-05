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
        self.added = Array(added.prefix(Self.maximumLines))
        self.removed = Array(removed.prefix(Self.maximumLines))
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
