import Foundation

/// How a key's placeholders are read and filled (Discussion #240). Cra's keys hold only `%@` (one per
/// interpolation, in order) and `%%`; a translation may also number them, `%2$@ … %1$@`, to change their order.
/// Filling is done here, not by `String(format:)`, so a broken translation can only fall back to English: it can
/// never read an argument that isn't there.
public enum L10nFormat {
    /// One placeholder of a text: its argument number (from 1), or nil for an unnumbered `%@`.
    public enum Placeholder: Equatable, Sendable {
        case next
        case numbered(Int)
    }

    /// The placeholders of `text` in order, or nil when it has a `%` that is neither `%%`, `%@` nor `%n$@`.
    public static func placeholders(_ text: String) -> [Placeholder]? {
        var out: [Placeholder] = []
        var chars = text.unicodeScalars.makeIterator()
        while let c = chars.next() {
            guard c == "%" else { continue }
            guard let n = chars.next() else { return nil }
            if n == "%" { continue }
            if n == "@" { out.append(.next); continue }
            guard let first = Int(String(n)), first > 0 else { return nil }
            var number = first
            var closed = false
            while let d = chars.next() {
                if d == "$" { closed = true; break }
                guard let digit = Int(String(d)) else { return nil }
                number = number * 10 + digit
            }
            guard closed, chars.next() == "@" else { return nil }
            out.append(.numbered(number))
        }
        return out
    }

    /// Whether `translation` can stand in for `key`: it reads well-formed placeholders, and fills every one of
    /// the key's arguments exactly once (unnumbered in order, or numbered in any order, not mixed).
    public static func fits(_ translation: String, key: String) -> Bool {
        guard let wanted = placeholders(key), let got = placeholders(translation) else { return false }
        let count = wanted.count
        if got.allSatisfy({ $0 == .next }) { return got.count == count }
        let numbers = got.compactMap { p -> Int? in if case .numbered(let n) = p { return n } else { return nil } }
        guard numbers.count == got.count, count > 0 else { return false }
        return numbers.sorted() == Array(1...count)
    }

    /// `text` with its placeholders replaced by `args` and `%%` by `%`; nil when it doesn't read or asks for an
    /// argument `args` doesn't have.
    public static func fill(_ text: String, _ args: [String]) -> String? {
        var out = ""
        out.reserveCapacity(text.utf8.count + args.reduce(0) { $0 + $1.utf8.count })
        var next = 0
        var scalars = text.unicodeScalars.makeIterator()
        while let c = scalars.next() {
            guard c == "%" else { out.unicodeScalars.append(c); continue }
            guard let n = scalars.next() else { return nil }
            if n == "%" { out += "%"; continue }
            if n == "@" {
                guard next < args.count else { return nil }
                out += args[next]
                next += 1
                continue
            }
            guard let first = Int(String(n)), first > 0 else { return nil }
            var number = first
            var closed = false
            while let d = scalars.next() {
                if d == "$" { closed = true; break }
                guard let digit = Int(String(d)) else { return nil }
                number = number * 10 + digit
            }
            guard closed, scalars.next() == "@", number <= args.count else { return nil }
            out += args[number - 1]
        }
        return out
    }
}
