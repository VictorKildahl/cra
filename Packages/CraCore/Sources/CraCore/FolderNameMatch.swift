import Foundation

/// How a folder's name is found by words that don't start it (#2798): the words of it in any order, with letters left out,
/// or with a slip. Accents don't count. The middle of a word doesn't find it, as everywhere in the command bar.
enum FolderNameMatch {
    /// The runs of letters and digits, without case and accents.
    static func words(_ text: String) -> [String] {
        UnspacedScript.words(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
    }

    /// Whether each word of `typed` starts a word of `name`, in any order.
    static func startsWords(_ typed: [String], of name: [String]) -> Bool {
        !typed.isEmpty && typed.allSatisfy { t in name.contains { UnspacedScript.finds(t, in: $0) } }
    }

    /// How surely `typed` means `name`, from 0.5 to under 1, though not every word is written as it is there; nil when it doesn't.
    /// A word shorter than `shortest` must start one of the name's.
    static func loosely(_ typed: [String], in name: [String], shortest: Int) -> Double? {
        guard !typed.isEmpty else { return nil }
        var least = 1.0
        for t in typed {
            if name.contains(where: { UnspacedScript.finds(t, in: $0) }) { continue }
            guard t.count >= shortest, let first = t.first, !UnspacedScript.holds(first) else { return nil }
            var best = 0.0
            for i in name.indices where name[i].first == first {
                best = max(best, scattered(t, in: name[i...].joined()) ?? 0, slip(t, in: name[i]) ? 0.9 : 0)
            }
            guard best >= 0.5 else { return nil }
            least = min(least, best)
        }
        return least
    }

    /// The letters of `typed` in order with others between them, from the start of `text`: 1 without a gap, less with each.
    private static func scattered(_ typed: String, in text: String) -> Double? { CommandBarScore.fuzzy(typed, in: text) }

    /// Whether `typed` is the start of `word` but for one letter wrong, missing, extra or swapped with the next, two from
    /// eight letters on. Under five letters a slip makes another word: "work" is not World.
    private static func slip(_ typed: String, in word: String) -> Bool {
        let a = Array(typed), b = Array(word)
        guard a.count >= 5 else { return false }
        let allowed = a.count >= 8 ? 2 : 1
        guard a.count <= b.count + allowed else { return false }
        // Edit distance with swaps; the last row holds `typed` against every start of `word`.
        var before = [Int](), last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(1, b.count) where j <= b.count {
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], before[j - 2] + 1) }
            }
            before = last
            last = row
        }
        return last.min()! <= allowed
    }
}
