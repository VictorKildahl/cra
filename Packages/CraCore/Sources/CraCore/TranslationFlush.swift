import Foundation

/// When the Mac's page translation writes what Apple's translator has handed over so far (#1311). Cra waited for a
/// whole batch (up to 4000 characters of a page's texts), at about a quarter of a second for each short text, and
/// wrote the page once at the end: 1.4 s before a short page's heading read translated, 41 s with 165 short
/// paragraphs under it, where Arc took under a second for both. Now the first translation is written at once, the
/// heading at the top of the page, and the rest in parts at most `interval` apart, then whatever is left at the end.
public struct TranslationFlush: Sendable {
    /// The longest a translation waits to be written once the first one is out.
    public static let interval: TimeInterval = 0.3

    private var pending: [Int: String] = [:]
    private var lastWrite: TimeInterval?
    private let interval: TimeInterval

    public init(interval: TimeInterval = TranslationFlush.interval) { self.interval = interval }

    /// One translation is in (the collected text's index): what to write now, or nil to keep it for the next part.
    public mutating func add(_ index: Int, _ text: String, now: TimeInterval) -> [Int: String]? {
        pending[index] = text
        if let last = lastWrite, now - last < interval { return nil }
        lastWrite = now
        defer { pending = [:] }
        return pending
    }

    /// The translator is done: what is still to write (empty when nothing is).
    public mutating func finish() -> [Int: String] {
        defer { pending = [:] }
        return pending
    }
}
