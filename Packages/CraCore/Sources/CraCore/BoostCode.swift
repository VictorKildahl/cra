import Foundation

/// Local editing only. Never run a Boost or inspect a page to obtain suggestions.
public enum BoostCode: Sendable {
    case css, js

    public enum Kind: Sendable {
        case comment, string, hex, number, property, selector, keyword
    }
    public struct Span: Sendable {
        public let kind: Kind
        public let range: NSRange
    }

    /// Hex colours in stylesheets use a trailing alpha byte, including the short #RGBA form.
    public struct CSSColor: Sendable {
        public var hue: Double
        public var saturation: Double
        public var brightness: Double
        public var opacity: Double

        public init?(_ literal: String) {
            guard literal.first == "#", [4, 5, 7, 9].contains(literal.count) else { return nil }
            let digits = literal.dropFirst()
            let full = digits.count <= 4 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
            guard full.allSatisfy(\.isHexDigit), let alpha = UInt8(full.count == 8 ? full.suffix(2) : "ff", radix: 16) else { return nil }
            (hue, saturation, brightness) = SpaceColorWheel.hsb(String(full.prefix(6)))
            opacity = Double(alpha) / 255
        }

        public var rgb: String { SpaceColorWheel.hex(hue: hue, saturation: saturation, brightness: brightness).lowercased() }
        public var literal: String {
            let byte = Int((min(1, max(0, opacity)) * 255).rounded())
            return byte == 255 ? rgb : rgb + String(format: "%02x", byte)
        }
    }

    private static let common = #"(/\*[\s\S]*?(?:\*/|\z))|("(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?)"#
    private static let hex = #"(#(?:[a-fA-F0-9]{3,4}|[a-fA-F0-9]{6}|[a-fA-F0-9]{8})\b)"#
    private static let number = #"(\b\d+(?:\.\d+)?(?:px|rem|em|vh|vw|s|%)?)"#
    private static let cssPattern = try! NSRegularExpression(pattern: common + "|"
        + hex + #"(?![^{};]{0,256}\{)|"# + number
        + #"|((?i:!important)\b)|(?<![\w-])([\w-]++)(?=\s*:)(?![^{};]{0,256}\{)|(?<![\w-])([.#@:]?[\w-]++)(?=[^{};]{0,256}\{)"#)
    private static let jsPattern = try! NSRegularExpression(pattern:
        #"(/\*[\s\S]*?(?:\*/|\z)|//[^\n]*)|("(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?|`(?:\\.|[^`\\])*`?)|"#
        + number + #"|\b(const|let|var|function|return|if|else|for|while|of|in|new|class|async|await|true|false|null|undefined|this|try|catch|throw|typeof|import|export|default|break|continue|switch|case)\b"#)

    public func spans(_ text: String) -> [Span] {
        // Keep typing responsive when a whole minified stylesheet is pasted.
        guard text.utf16.count <= 100_000 else { return [] }
        let pattern = self == .css ? Self.cssPattern : Self.jsPattern
        let kinds: [Kind] = self == .css ? [.comment, .string, .hex, .number, .keyword, .property, .selector]
            : [.comment, .string, .number, .keyword]
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            for i in 1..<match.numberOfRanges where match.range(at: i).location != NSNotFound {
                return Span(kind: kinds[i - 1], range: match.range(at: i))
            }
            return nil
        }
    }

    private static let properties = """
    background-color background background-image background-position background-repeat background-size background-clip
    backface-visibility background-attachment background-origin background-position-x background-position-y background-blend-mode backdrop-filter
    display color column-gap column-count color-scheme column-rule column-width columns color-interpolation-filters
    column-fill column-rule-color column-rule-style column-rule-width column-span
    width height max-width max-height min-width min-height padding padding-top padding-left padding-right padding-bottom
    margin margin-top margin-left margin-right margin-bottom border border-radius border-width border-style border-color border-bottom
    box-sizing box-shadow opacity outline visibility position inset top right bottom left z-index overflow overflow-x overflow-y
    font font-family font-size font-weight font-style line-height letter-spacing text-decoration text-align text-transform text-shadow
    white-space word-break content cursor pointer-events user-select object-fit flex flex-direction flex-wrap flex-grow flex-shrink
    justify-content align-items align-self gap grid grid-template-columns grid-template-rows grid-area place-items transform
    transform-origin transition animation filter fill stroke aspect-ratio float clear list-style vertical-align resize
    border-top border-left border-right outline-color outline-width text-overflow text-decoration-color
    text-decoration-line text-decoration-style text-indent word-spacing word-wrap overflow-wrap
    align-content justify-self place-content row-gap grid-auto-flow grid-auto-columns grid-auto-rows
    grid-column grid-row translate rotate scale transition-duration transition-property transition-timing-function
    animation-duration animation-name animation-delay mask mask-image accent-color caret-color appearance
    isolation contain container-type box-decoration-break mix-blend-mode scroll-behavior scrollbar-color
    scrollbar-width scroll-margin scroll-padding scroll-snap-type touch-action will-change object-position
    """
    private static let values = [
        "display": "block contents flex flexbox flow-root grid inline inline-block inline-flex inline-grid inline-table list-item none table",
        "position": "absolute fixed relative static sticky", "visibility": "visible hidden collapse",
        "overflow": "auto hidden scroll visible clip", "flex-direction": "row column row-reverse column-reverse",
        "justify-content": "center flex-start flex-end space-between space-around space-evenly",
        "align-items": "center flex-start flex-end baseline stretch", "font-weight": "bold normal lighter bolder",
        "text-align": "left center right justify start end", "pointer-events": "none auto",
        "color": "transparent currentColor white black red blue green orange yellow purple gray rgb rgba hsl hsla"
    ]
    private static let members = [
        "document": "querySelector querySelectorAll getElementById getElementsByClassName getElementsByTagName createElement createTextNode body head title documentElement addEventListener removeEventListener location cookie readyState",
        "console": "log warn error info debug table time timeEnd clear",
        "window": "document location addEventListener removeEventListener innerWidth innerHeight setTimeout setInterval clearTimeout requestAnimationFrame scrollTo getComputedStyle",
        "classList": "add remove toggle contains replace",
        "JSON": "parse stringify"
    ]

    public func prefix(_ source: String) -> String {
        let word = String(source.reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" || (self == .css ? $0 == "-" : $0 == "$") }.reversed())
        // Include the bang in the replacement so accepting !im never inserts it twice.
        return self == .css && source.dropLast(word.count).last == "!" ? "!" + word : word
    }

    public func suggestions(_ source: String) -> [String] {
        guard source.utf16.count <= 100_000 else { return [] }
        let word = prefix(source)
        let before = source.dropLast(word.count)
        if let last = spans(source).last, NSMaxRange(last.range) == source.utf16.count,
           last.kind == .string || last.kind == .comment { return [] }
        let choices: String
        switch self {
        case .css:
            guard let start = before.lastIndex(of: "{"), !before[start...].contains("}") else { return [] }
            let declaration = before[start...].split(separator: ";", omittingEmptySubsequences: false).last ?? ""
            if let colon = declaration.firstIndex(of: ":") {
                let value = declaration[declaration.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if word.hasPrefix("!") || (before.last?.isWhitespace == true && word.lowercased().hasPrefix("imp")) {
                    let token = word.hasPrefix("!") ? word : "!" + word
                    guard !value.isEmpty, !value.lowercased().contains("!important"),
                          value.filter({ $0 == "(" }).count == value.filter({ $0 == ")" }).count,
                          token.lowercased() != "!important", "!important".hasPrefix(token.lowercased()) else { return [] }
                    return ["!important"]
                }
                if !value.isEmpty && word.isEmpty { return [] }
                let key = declaration[..<colon].drop { $0 == "{" || $0.isWhitespace }.trimmingCharacters(in: .whitespaces)
                let group = key.hasSuffix("color") ? "color" : key
                choices = (Self.values[group] ?? "auto none") + " inherit initial unset revert var"
            } else {
                guard !word.isEmpty else { return [] }
                choices = Self.properties
            }
        case .js:
            if before.last == "." {
                let owner = prefix(String(before.dropLast()))
                choices = Self.members[owner] ?? "style classList textContent innerText innerHTML value remove append appendChild setAttribute getAttribute addEventListener querySelector querySelectorAll forEach filter map length"
            } else {
                guard !word.isEmpty else { return [] }
                choices = "document window console const let function return if else for while new class async await true false null undefined setTimeout setInterval requestAnimationFrame Array Object String Math Date JSON Promise fetch " + source.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.joined(separator: " ")
            }
        }
        var seen = Set<String>()
        var matches: [String] = []
        let wanted = word.lowercased()
        for candidate in choices.split(whereSeparator: \.isWhitespace) {
            let item = String(candidate)
            guard item != word, item.lowercased().hasPrefix(wanted), seen.insert(item).inserted else { continue }
            matches.append(item)
            if matches.count == 80 { break }
        }
        return matches
    }
}
