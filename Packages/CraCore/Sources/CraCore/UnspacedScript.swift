import Foundation

/// Chinese, Japanese, Thai, Lao, Burmese and Khmer put no spaces between words (Discussion #240). A search that looks for
/// the start of a word never finds one inside such text, and text cut or counted at its spaces is one long word.
public enum UnspacedScript {
    /// A letter of a script written without spaces between words.
    public static func holds(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        switch v {
        case 0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
             0x20000...0x3FFFF, 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF: return true
        default: return false
        }
    }

    /// Whether `typed` finds the word `word`, both in the same case: by its start, or anywhere in it when typed in a
    /// script without spaces.
    public static func finds(_ typed: some StringProtocol, in word: some StringProtocol) -> Bool {
        guard let first = typed.first else { return false }
        return holds(first) ? word.contains(typed) : word.hasPrefix(typed)
    }

    /// The runs of letters and digits in `text`. Where two kinds of script meet a new one starts: "在cra中打开" is 在, cra
    /// and 中打开.
    public static func words(_ text: String) -> [String] {
        var out: [String] = [], word = ""
        for ch in text {
            if ch.isLetter || ch.isNumber {
                if let last = word.last, holds(last) != holds(ch) { out.append(word); word = "" }
                word.append(ch)
            } else if !word.isEmpty {
                out.append(word)
                word = ""
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    /// How many words `run`, text without spaces, holds. The system's dictionary knows where they end in Chinese, Japanese
    /// and Thai; in any other script the run is one word.
    public static func count(in run: some StringProtocol) -> Int {
        guard run.contains(where: holds) else { return 1 }
        var count = 0
        let text = String(run)
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
        return max(1, count)
    }
}
