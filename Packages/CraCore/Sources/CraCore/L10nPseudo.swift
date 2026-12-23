import Foundation

/// The pseudo-language (`CRA_PSEUDO_L10N=1`, Discussion #240): looked-up text comes back as `[Ćĺőšé Ţàƀ ~~]`, accented,
/// about 40 % longer (as German or Russian run) and in brackets. Text that never went through `L10n` stays plain
/// English next to it, and a cut-off label loses its closing bracket.
public enum L10nPseudo {
    static let accents: [Character: Character] = [
        "a": "à", "b": "ƀ", "c": "ć", "d": "ď", "e": "é", "f": "ƒ", "g": "ĝ", "h": "ĥ", "i": "í", "j": "ĵ", "k": "ķ",
        "l": "ĺ", "m": "ɱ", "n": "ñ", "o": "ő", "p": "þ", "q": "ʠ", "r": "ŕ", "s": "š", "t": "ţ", "u": "ú", "v": "ṽ",
        "w": "ŵ", "x": "ẋ", "y": "ý", "z": "ž",
        "A": "À", "B": "Ɓ", "C": "Ć", "D": "Ď", "E": "É", "F": "Ƒ", "G": "Ĝ", "H": "Ĥ", "I": "Í", "J": "Ĵ", "K": "Ķ",
        "L": "Ĺ", "M": "Ṁ", "N": "Ñ", "O": "Ő", "P": "Þ", "Q": "Ǫ", "R": "Ŕ", "S": "Š", "T": "Ţ", "U": "Ú", "V": "Ṽ",
        "W": "Ŵ", "X": "Ẋ", "Y": "Ý", "Z": "Ž",
    ]

    public static let open: Character = "["
    public static let close: Character = "]"

    /// `text` in the pseudo-language. Placeholders (`%@`, `%1$@`, `%lld`, `%%`) stay as they are.
    public static func transform(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = String(open)
        var letters = 0
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "%" {
                // Copy the placeholder through its conversion letter (or `@`).
                out.append(c)
                i += 1
                while i < chars.count {
                    let d = chars[i]
                    out.append(d)
                    i += 1
                    if d == "@" || d == "%" || (d.isLetter && d != "l" && d != "h" && d != "q") { break }
                }
                continue
            }
            if c.isLetter { letters += 1 }
            out.append(accents[c] ?? c)
            i += 1
        }
        let padding = max(1, (letters * 2 + 4) / 5)
        out += " " + String(repeating: "~", count: padding) + String(close)
        return out
    }

    /// The titles that never went through `L10n` in the pseudo-language, for the scenario that finds unwrapped text
    /// (l10n-pseudo): a title with no letters (a "—", a "⌘1") doesn't count.
    public static func untranslated(_ titles: [String]) -> [String] {
        titles.filter { $0.contains(where: \.isLetter) && !isPseudo($0) }
    }

    /// Whether `text` went through the pseudo-language whole: it starts with `[` and ends with `]`.
    public static func isPseudo(_ text: String) -> Bool {
        text.first == open && text.last == close
    }
}
