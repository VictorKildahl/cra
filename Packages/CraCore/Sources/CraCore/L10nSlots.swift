import Foundation

/// A place in a translated sentence for something that isn't text: an icon, or a word in italics (Discussion #240).
///
/// `L10n.tr` gives back a `String`, so a SwiftUI view can't be a value in it. The sentence holds a slot instead,
/// `L10n.tr("Press the \(L10nSlots.at(0)) icon")` (key "Press the %@ icon"), a translation puts it where its grammar
/// wants it, and the app's `Text(_:slots:)` draws the view there.
public enum L10nSlots {
    public enum Part: Equatable, Sendable {
        case text(String)
        case slot(Int)
    }

    // Start and end of text, the control characters: no text Cra shows has them.
    private static let open: Character = "\u{2}"
    private static let close: Character = "\u{3}"

    /// What stands in the sentence for view number `index`.
    public static func at(_ index: Int) -> String { "\(open)\(index)\(close)" }

    /// The sentence cut at its slots, in the order it reads.
    public static func parts(_ sentence: String) -> [Part] {
        var out: [Part] = [], rest = Substring(sentence)
        while let start = rest.firstIndex(of: open), let end = rest[start...].firstIndex(of: close),
              let index = Int(rest[rest.index(after: start)..<end]) {
            if start > rest.startIndex { out.append(.text(String(rest[..<start]))) }
            out.append(.slot(index))
            rest = rest[rest.index(after: end)...]
        }
        if !rest.isEmpty { out.append(.text(String(rest))) }
        return out
    }

    /// The sentence with plain text in its slots: `values[n]` where it has `at(n)` (#2389). A name goes in this way,
    /// rather than after an English prefix, so a translation puts it where its grammar wants it.
    public static func fill(_ sentence: String, _ values: [String]) -> String {
        parts(sentence).map { part in
            switch part {
            case .text(let words): words
            case .slot(let index): values.indices.contains(index) ? values[index] : ""
            }
        }.joined()
    }

    /// What a sentence with one slot reads before and after it, for a label that draws the slot's words in a style
    /// of their own (an attributed string, a struct that holds the pieces).
    public static func around(_ sentence: String) -> (before: String, after: String) {
        var before = "", after = "", seen = false
        for part in parts(sentence) {
            switch part {
            case .text(let words): if seen { after += words } else { before += words }
            case .slot: seen = true
            }
        }
        return (before, after)
    }
}
