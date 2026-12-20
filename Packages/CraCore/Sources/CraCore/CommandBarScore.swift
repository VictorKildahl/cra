import Foundation

/// How well typed text matches a tab, an archived tab or a visited page in the command bar (GitHub #617).
/// The same rules SuggestionEngine had; at 5,000 tabs they ran on Swift strings, grapheme by grapheme,
/// and scoring alone took about 16 ms a keystroke. An ASCII query against ASCII text (nearly every title
/// and address) is now matched on its UTF-8 bytes, which gives the same answer; anything else still goes
/// through String.
public enum CommandBarScore {
    /// One row's text, prepared once per bar opening.
    public struct Key: Sendable {
        public let title: String
        public let words: [Substring]
        public let url: String
        public let host: String
        public let bareHost: String
        let titleBytes: [UInt8], urlBytes: [UInt8], hostBytes: [UInt8], bareHostBytes: [UInt8]
        /// Where each word starts in `titleBytes` (ASCII titles only).
        let wordStarts: [Int]
        let ascii: Bool

        /// `title` and `url` already lowercased; `host` from the address, lowercased.
        public init(title: String, url: String, host: String) {
            self.title = title
            words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            self.url = url
            self.host = host
            bareHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            // Printable ASCII only: "\r\n" is one Character to String, two bytes here.
            let ascii = [title, url, host].allSatisfy { $0.utf8.allSatisfy(Self.printable) }
            self.ascii = ascii
            // Other text keeps its bytes in NFC, as `Query` does, so a String match is always a byte match (`unicodeScore`).
            let bytes = { (s: String) in Array((ascii ? s : s.precomposedStringWithCanonicalMapping).utf8) }
            titleBytes = bytes(title); urlBytes = bytes(url); hostBytes = bytes(host); bareHostBytes = bytes(bareHost)
            var starts: [Int] = []
            if ascii {
                var inWord = false
                for (i, b) in titleBytes.enumerated() {
                    let wordByte = (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A)
                    if wordByte && !inWord { starts.append(i) }
                    inWord = wordByte
                }
            }
            wordStarts = starts
        }

        static func printable(_ b: UInt8) -> Bool { b >= 0x20 && b < 0x80 }
    }

    static func isWordByte(_ b: UInt8) -> Bool { (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) }

    /// Typed text, prepared once per keystroke rather than once per row.
    public struct Query: Sendable {
        public let text: String
        let ascii: Bool
        /// NFC, as a key's bytes are.
        let bytes: [UInt8]
        /// The words `stringScore` splits it into, with their NFC bytes and whether those are printable ASCII.
        let tokens: [(text: String, bytes: [UInt8], ascii: Bool)]

        /// Whether rows are scored at all: false past `maxQueryBytes`.
        let matches: Bool

        /// `text` already lowercased.
        public init(_ text: String) {
            self.text = text
            matches = text.utf8.count <= CommandBarScore.maxQueryBytes
            let ascii = text.utf8.allSatisfy(Key.printable)
            self.ascii = ascii
            let bytes = { (s: String) in Array((ascii ? s : s.precomposedStringWithCanonicalMapping).utf8) }
            self.bytes = bytes(text)
            tokens = text.split(separator: " ").map { (String($0), bytes(String($0)), $0.utf8.allSatisfy(Key.printable)) }
        }
    }

    /// Typed text longer than this matches no row. It was pasted to be searched or opened, and scoring each of its
    /// words against every row froze the bar: over a minute for 100 KB of text at 5,000 rows.
    public static let maxQueryBytes = 2_048

    /// The score for lowercased query `q`: 0 when nothing matches.
    public static func score(_ q: String, _ key: Key) -> Double { score(Query(q), key) }

    /// Whether hits for `q` (rows with score > 0) can serve as a narrowing seed for subsequent prefix extensions.
    public static func isNarrowable(_ q: String) -> Bool {
        !q.isEmpty && !q.contains(" ") && q.utf8.allSatisfy(Key.printable)
    }

    /// Whether every row that matches `current` (score > 0) must already have matched `previous` (score > 0),
    /// so `current` can narrow `previous`'s hits instead of rescanning the whole index. Crossing from fewer than
    /// 3 characters to 3 or more turns fuzzy matching on and cannot narrow.
    public static func canNarrow(from previous: String, to current: String) -> Bool {
        guard !previous.isEmpty, current.hasPrefix(previous) else { return false }
        if current == previous { return true }
        guard isNarrowable(previous), isNarrowable(current) else { return false }
        return previous.count >= 3 || current.count < 3
    }

    public static func score(_ query: Query, _ key: Key) -> Double {
        guard query.matches else { return 0 }
        if key.ascii, query.ascii { return asciiScore(query, key) }
        return unicodeScore(query, key)
    }

    // MARK: Bytes

    static func asciiScore(_ query: Query, _ key: Key) -> Double {
        let q = query.bytes, t = key.titleBytes, u = key.urlBytes
        var score = 0.0
        // The query's words, split once per keystroke: split again for each row, a long query took seconds.
        let tokens = query.tokens
        if tokens.count > 1 {
            // A token holds no space, so it is in "title url" only if it is in one of them.
            let hits = tokens.filter { contains(t, $0.bytes) || contains(u, $0.bytes) }.count
            if hits == tokens.count { score = 75 } else if hits > 0 { score = 30 * Double(hits) / Double(tokens.count) }
            if hasPrefix(t, q) { score = 95 }
            return score
        }
        if hasPrefix(t, q) { score = 100 }
        // A word is word characters only: a query with anything else is no word's prefix; one without that
        // matches at a word's start stays inside that word.
        else if q.allSatisfy(isWordByte), key.wordStarts.contains(where: { hasPrefix(t, q, at: $0) }) { score = 85 }
        else if contains(t, q) { score = 65 }
        else if let f = fuzzy(q, in: t) { score = 25 + 25 * f }
        if hasPrefix(key.bareHostBytes, q) || hasPrefix(key.hostBytes, q) { score = max(score, 95) }
        else if contains(key.bareHostBytes, q) { score = max(score, 70) }
        else if contains(u, q) { score = max(score, 55) }
        return score
    }

    static func hasPrefix(_ s: [UInt8], _ p: [UInt8], at start: Int = 0) -> Bool {
        guard s.count - start >= p.count else { return false }
        for i in 0..<p.count where s[start + i] != p[i] { return false }
        return true
    }

    static func contains(_ s: [UInt8], _ p: [UInt8]) -> Bool {
        if p.isEmpty { return true }
        guard s.count >= p.count else { return false }
        return s.withUnsafeBytes { sb in p.withUnsafeBytes { pb in memmem(sb.baseAddress, sb.count, pb.baseAddress, pb.count) != nil } }
    }

    static func fuzzy(_ q: [UInt8], in text: [UInt8]) -> Double? {
        guard q.count >= 3 else { return nil }
        var i = 0, gaps = 0, inGap = false
        for c in q {
            var found = false
            while i < text.count {
                let x = text[i]; i += 1
                if x == c { found = true; break }
                inGap = true
            }
            if !found { return nil }
            if inGap { gaps += 1; inGap = false }
        }
        return max(0, 1 - Double(gaps) / Double(q.count))
    }

    // MARK: Any other text

    /// `stringScore`'s answer for text that isn't all ASCII (an accented title or query), without walking Characters
    /// on rows that can't match: at 5,000 rows a query of a few words took hundreds of milliseconds a keystroke, as
    /// String's `contains` compares Character by Character. Both sides' bytes are NFC, so a match String finds is
    /// there in the bytes too: no byte match is no match. A byte match is checked on Characters, as an accent or a
    /// joined emoji can share bytes with text String doesn't match.
    static func unicodeScore(_ query: Query, _ key: Key) -> Double {
        let q = query.text, qb = query.bytes, t = key.title, u = key.url, host = key.host, bareHost = key.bareHost
        var score = 0.0
        if query.tokens.count > 1 {
            let hits = query.tokens.filter { token in
                // A token with a space byte (a space and a combining mark) may span the join: String decides.
                guard token.bytes.contains(0x20) || contains(key.titleBytes, token.bytes) || contains(key.urlBytes, token.bytes) else { return false }
                // ASCII in ASCII text: the bytes are the answer, as on the byte path.
                if key.ascii, token.ascii { return true }
                return (t + " " + u).contains(token.text)
            }.count
            if hits == query.tokens.count { score = 75 } else if hits > 0 { score = 30 * Double(hits) / Double(query.tokens.count) }
            if hasPrefix(key.titleBytes, qb), t.hasPrefix(q) { score = 95 }
            return score
        }
        let inTitle = contains(key.titleBytes, qb)
        if inTitle, t.hasPrefix(q) { score = 100 }
        else if inTitle, key.words.contains(where: { $0.hasPrefix(q) }) { score = 85 }
        else if inTitle, t.contains(q) { score = 65 }
        else if fuzzy(qb, in: key.titleBytes) != nil, let f = fuzzy(q, in: t) { score = 25 + 25 * f }
        if (contains(key.bareHostBytes, qb) && bareHost.hasPrefix(q)) || (contains(key.hostBytes, qb) && host.hasPrefix(q)) { score = max(score, 95) }
        else if contains(key.bareHostBytes, qb), bareHost.contains(q) { score = max(score, 70) }
        else if contains(key.urlBytes, qb), u.contains(q) { score = max(score, 55) }
        return score
    }

    // MARK: Strings (the reference for the byte paths)

    static func stringScore(_ q: String, _ key: Key) -> Double {
        let t = key.title, u = key.url, host = key.host, bareHost = key.bareHost
        var score = 0.0
        let tokens = q.split(separator: " ").map(String.init)
        if tokens.count > 1 {
            let hay = t + " " + u
            let hits = tokens.filter { hay.contains($0) }.count
            if hits == tokens.count { score = 75 } else if hits > 0 { score = 30 * Double(hits) / Double(tokens.count) }
            if t.hasPrefix(q) { score = 95 }
            return score
        }
        if t.hasPrefix(q) { score = 100 }
        else if key.words.contains(where: { $0.hasPrefix(q) }) { score = 85 }
        else if t.contains(q) { score = 65 }
        else if let f = fuzzy(q, in: t) { score = 25 + 25 * f }
        if bareHost.hasPrefix(q) || host.hasPrefix(q) { score = max(score, 95) }
        else if bareHost.contains(q) { score = max(score, 70) }
        else if u.contains(q) { score = max(score, 55) }
        return score
    }

    static func fuzzy(_ q: String, in text: String) -> Double? {
        guard q.count >= 3 else { return nil }
        var it = text.makeIterator()
        var gaps = 0
        var inGap = false
        for c in q {
            var found = false
            while let x = it.next() {
                if x == c { found = true; break }
                inGap = true
            }
            if !found { return nil }
            if inGap { gaps += 1; inGap = false }
        }
        return max(0, 1 - Double(gaps) / Double(q.count))
    }
}
