import Foundation

/// The search engine's completions under the iPhone search field while the user types (#1940).
///
/// A keystroke used to empty them until the engine answered, and each answer could put them in another order, so the
/// rows flickered and jumped with every letter. Now, until the engine answers, the completions shown that still start
/// with the text stay where they are; an answer keeps a completion already shown in its row and fills the rows left
/// with the new ones in the engine's order; and text typed before (a backspace) shows its answer at once from a small
/// cache held in memory for the session, without asking again. The engine's row for the typed text itself is the
/// sheet's typed row, so it takes no place here.
public struct MobileCompletionFlow {
    /// The newest answers kept.
    public static let cacheSize = 64

    /// The completions shown now, in their rows' order.
    public private(set) var shown: [String] = []
    private var cache: [String: [String]] = [:]
    private var cacheOrder: [String] = []

    public init() {}

    /// The text is now `typed`, whose completions the engine is asked for at `key` (nil: nowhere to ask). Returns what
    /// to show until it answers, and whether to ask it: not when the answer is already at hand.
    public mutating func typed(_ typed: String, key: String?) -> (shown: [String], ask: Bool) {
        let query = Self.normalized(typed)
        guard !query.isEmpty, let key else {
            shown = []
            return ([], false)
        }
        let fitting = shown.filter { Self.normalized($0).hasPrefix(query) && Self.normalized($0) != query }
        if let cached = cache[key] {
            shown = Self.steady(shown: fitting, arrived: cached)
            return (shown, false)
        }
        shown = fitting
        return (shown, true)
    }

    /// The engine answered `found` for `typed`, asked at `key`. Returns the completions to show.
    public mutating func answered(_ found: [String], typed: String, key: String) -> [String] {
        let query = Self.normalized(typed)
        var seen: Set<String> = [query]
        let answer = found.filter { seen.insert(Self.normalized($0)).inserted }
        remember(answer, at: key)
        shown = Self.steady(shown: shown, arrived: answer)
        return shown
    }

    /// `arrived`, with each completion that `shown` has in the same row keeping it.
    static func steady(shown: [String], arrived: [String]) -> [String] {
        var rows = [String?](repeating: nil, count: arrived.count)
        var placed = Set<String>()
        for (i, text) in shown.enumerated() where i < rows.count && arrived.contains(text) {
            rows[i] = text
            placed.insert(text)
        }
        var rest = arrived.filter { !placed.contains($0) }.makeIterator()
        return rows.map { $0 ?? rest.next() ?? "" }.filter { !$0.isEmpty }
    }

    private mutating func remember(_ answer: [String], at key: String) {
        if cache.updateValue(answer, forKey: key) == nil { cacheOrder.append(key) }
        while cacheOrder.count > Self.cacheSize { cache[cacheOrder.removeFirst()] = nil }
    }

    private static func normalized(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces).lowercased() }
}
