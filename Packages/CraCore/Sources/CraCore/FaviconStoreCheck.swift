import Foundation

/// Whether an icon a page reports changes what the favicon cache keeps under a key (#1374). Chromium reports a page's
/// icon on every load and for each candidate it tries, mostly the same pixels again, and the cache stored each one under
/// all three keys of FaviconKey.chain: every sidebar list in every window rebuilt, the icon's colours were worked out
/// again and its file was written again. The same pixels now change nothing, unless they were kept only in memory (an
/// incognito page's) and a normal page now asks for them on disk.
public struct FaviconStoreCheck: Sendable {
    public enum Change: Equatable, Sendable {
        /// The key already holds these pixels where they need to be.
        case none
        /// The key holds these pixels in memory only, and now they go to disk as well.
        case writeOnly
        /// New pixels: kept, their readers told, their colours worked out again, and written when asked.
        case store
    }

    private struct Held: Sendable {
        var fingerprint: Data
        var written: Bool
    }

    private var held: [String: Held] = [:]

    public init() {}

    /// A report of an icon under `key`, by a `fingerprint` of its pixels (the same for the same picture, whatever its
    /// encoding); `persist` false keeps it in memory only. What the cache does with it, and it is taken as done.
    public mutating func report(_ fingerprint: Data, forKey key: String, persist: Bool) -> Change {
        if var h = held[key], h.fingerprint == fingerprint {
            guard persist, !h.written else { return .none }
            h.written = true
            held[key] = h
            return .writeOnly
        }
        held[key] = Held(fingerprint: fingerprint, written: persist)
        return .store
    }

    /// The key's icon went (a custom icon removed), or what it holds can't be vouched for (not compared, not
    /// written): the next report stores it again.
    public mutating func forget(_ key: String) { held[key] = nil }

    /// Everything went (the cache reloads from disk after an import): every next report stores again.
    public mutating func forgetAll() { held = [:] }
}
