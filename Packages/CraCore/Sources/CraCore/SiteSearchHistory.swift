import Foundation

/// The searches made on a site before, while Tab's site search is on (#2478), as in Arc (two recordings of 1.167.1): those
/// that begin with what is typed are above it, and the first of them completes it. Settings ▸ Design ▸ Command
/// bar ▸ "Past searches in site search" turns it off. They are read back from the addresses in the profile's history with
/// the site's own search address, so nothing more is kept, and what is deleted from history is gone here too.
public struct SiteSearchHistory: Equatable, Sendable {
    /// Where the site's search address holds the words.
    private enum Place: Equatable, Sendable {
        case parameter(String)
        case path(prefix: String)
        case fragment(prefix: String)
    }

    private let place: Place
    private let host: String
    private let path: String

    /// Nil for a site whose searches can't be told from its other pages: words right after the host
    /// ("https://github.com/%s"), and ChatGPT, whose questions Arc lists nothing for.
    public init?(_ site: SiteSearch) {
        let mark = "cra0words0"
        guard site != ChatGPTCommandBar.site, let search = URLComponents(string: site.searchURL(mark)),
              let host = search.host?.lowercased(), !host.isEmpty else { return nil }
        self.host = Self.bare(host)
        let path = search.percentEncodedPath
        if let name = search.percentEncodedQueryItems?.first(where: { $0.value == mark })?.name {
            place = .parameter(name)
            self.path = Self.trimmed(path)
        } else if let at = path.range(of: mark), at.upperBound == path.endIndex || path[at.upperBound] == "/",
                  !Self.trimmed(String(path[..<at.lowerBound])).isEmpty {
            place = .path(prefix: String(path[..<at.lowerBound]))
            self.path = ""
        } else if let fragment = search.percentEncodedFragment, let at = fragment.range(of: mark), at.lowerBound > fragment.startIndex {
            place = .fragment(prefix: String(fragment[..<at.lowerBound]))
            self.path = Self.trimmed(path)
        } else {
            return nil
        }
    }

    /// The words `address` searched the site for; nil when it isn't one of the site's searches.
    public func words(in address: String) -> String? {
        // Most of a history is on other sites: they go before the address is taken apart.
        guard let scheme = ["https://", "http://"].first(where: address.hasPrefix) else { return nil }
        let rest = address.dropFirst(scheme.count)
        guard rest.hasPrefix(host) || rest.hasPrefix("www." + host),
              let page = URLComponents(string: address), page.host.map({ Self.bare($0.lowercased()) }) == host else { return nil }
        let raw: Substring?
        switch place {
        case .parameter(let name):
            guard Self.trimmed(page.percentEncodedPath) == path else { return nil }
            raw = page.percentEncodedQueryItems?.first { $0.name == name }?.value.map { Substring($0) }
        case .path(let prefix):
            guard page.percentEncodedPath.hasPrefix(prefix) else { return nil }
            raw = page.percentEncodedPath.dropFirst(prefix.count).prefix { $0 != "/" }
        case .fragment(let prefix):
            guard Self.trimmed(page.percentEncodedPath) == path, let fragment = page.percentEncodedFragment, fragment.hasPrefix(prefix) else { return nil }
            raw = fragment.dropFirst(prefix.count).prefix { $0 != "/" }
        }
        guard let words = raw?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding?
            .split(whereSeparator: \.isWhitespace).joined(separator: " "), !words.isEmpty, words.count <= Self.longest else { return nil }
        return words
    }

    /// Longer than this is a pasted text or an address of the site's own, not words to search for again.
    static let longest = 120

    /// The past searches round the typed row.
    public struct Rows: Equatable, Sendable {
        /// Above what is typed, the first of them completing it; empty leaves what is typed first.
        public var above: [String]
        /// Under what is typed.
        public var below: [String]

        public init(above: [String], below: [String]) {
            self.above = above
            self.below = below
        }
    }

    /// The past searches for `typed`, the field's text as it is, at most `limit`. Those that begin with it are above it
    /// when the field may complete (`completing`) and can write the rest of the newest after what is in it. Text searched before as it
    /// is stays first itself, so Return never makes a longer search of it.
    public func rows(typed: String, completing: Bool, pages: [(url: String, lastVisit: Date)], limit: Int) -> Rows {
        let past = past(typed, pages: pages, limit: limit)
        guard completing, let best = past.first, best.count > typed.count, best.lowercased().hasPrefix(typed.lowercased()),
              !pages.contains(where: { words(in: $0.url).map(Self.folded) == Self.folded(typed) }) else { return Rows(above: [], below: past) }
        let wanted = Self.folded(typed.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        let above = past.prefix { Self.folded($0).hasPrefix(wanted) }
        return Rows(above: Array(above), below: Array(past.dropFirst(above.count)))
    }

    /// The past searches that `typed` starts, at most `limit`: first those that begin with it, then those where each
    /// typed word begins a word (or stands in one, in a script without spaces), the newest first in both. What is typed itself is left out (it has its own row), and a
    /// search made more than once is listed once, as it was last written.
    public func past(_ typed: String, pages: [(url: String, lastVisit: Date)], limit: Int) -> [String] {
        let wanted = Self.folded(typed.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        guard !wanted.isEmpty, limit > 0 else { return [] }
        let typedWords = wanted.split(separator: " ")
        var found: [String: (words: String, begins: Bool, at: Date)] = [:]
        for page in pages {
            guard let words = words(in: page.url) else { continue }
            let key = Self.folded(words)
            guard key != wanted, found[key].map({ page.lastVisit > $0.at }) ?? true else { continue }
            let begins = key.hasPrefix(wanted)
            let own = key.split(separator: " ")
            guard begins || typedWords.allSatisfy({ t in own.contains { UnspacedScript.finds(t, in: $0) } }) else { continue }
            found[key] = (words, begins, page.lastVisit)
        }
        return found.sorted { a, b in
            if a.value.begins != b.value.begins { return a.value.begins }
            if a.value.at != b.value.at { return a.value.at > b.value.at }
            return a.key < b.key
        }.prefix(limit).map(\.value.words)
    }

    private static func folded(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func bare(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
    private static func trimmed(_ path: String) -> String { path.hasSuffix("/") ? String(path.dropLast()) : path }
}
