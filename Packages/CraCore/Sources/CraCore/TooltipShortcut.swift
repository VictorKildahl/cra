import Foundation

/// A tooltip's text and the shortcut at its end, which the tip draws as keycaps.
public enum TooltipShortcut {
    private static let modifiers: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]

    /// "Copy URL (⇧⌘C)" → ("Copy URL", ["⇧", "⌘", "C"]). Chinese and Japanese translators write the brackets full-width,
    /// with no space before them: "拷贝网址（⇧⌘C）" (PR #2390). Brackets around anything else stay in the text.
    public static func split(_ help: String) -> (text: String, keys: [String]) {
        let opening: Range<String.Index>? = switch help.last {
        case ")": help.range(of: " (", options: .backwards)
        case "）": help.range(of: "（", options: .backwards)
        default: nil
        }
        guard let opening else { return (help, []) }
        let shortcut = help[opening.upperBound...].dropLast()
        guard let first = shortcut.first, modifiers.contains(first), shortcut.count <= 6 else { return (help, []) }
        var keys = shortcut.prefix { modifiers.contains($0) }.map(String.init)
        let key = shortcut.drop { modifiers.contains($0) }
        if !key.isEmpty { keys.append(String(key)) }
        let text = help[..<opening.lowerBound]
        return (text.last == " " ? String(text.dropLast()) : String(text), keys)
    }
}
