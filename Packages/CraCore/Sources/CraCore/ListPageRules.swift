import Foundation

/// The rules of an added list that run on the page itself (#2641): its scriptlets (`Scriptlets`) and the hiding rules
/// WebKit's content rules can't express (`ProceduralHiding`). The iPhone counted all of them as rules it can't use,
/// which left paywall and first-party ad lists with half of what they do. Rules FilterList turns into WebKit's stay
/// there. The Mac keeps these lines with a list's hiding rules (`DesktopHidingRules.read`).
public struct ListPageRules: Equatable, Sendable {
    /// The lines Cra runs, as the list has them.
    public private(set) var lines: [String] = []
    /// Rules of this kind Cra can't run: a scriptlet it doesn't implement, a `trusted-` one or `:style()` from a list
    /// it doesn't trust (`Scriptlets.isTrusted`), or one in an `!#if` block for another blocker.
    public private(set) var skipped = 0

    public init() {}

    /// A whole list, read for these rules alone: at launch the first page waits for this, so lines that can't be one
    /// are passed over by their bytes.
    public init(text: String, trusted: Bool) {
        var text = text
        let candidates = text.withUTF8 { bytes in
            bytes.split(whereSeparator: { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") })
                .filter { Self.mayBeRule($0) || $0.contains(UInt8(ascii: "!")) && Self.isCondition($0) }
                .map { Substring(decoding: $0, as: UTF8.self) }
        }
        self.init(candidates: candidates, trusted: trusted)
    }

    /// `candidates`: the list's lines in order, of which only these rules and the `!#if` lines around them count.
    init(candidates: [Substring], trusted: Bool) {
        let (active, inactive) = FilterConditions.active(candidates.filter { Self.isCondition($0.utf8) || Self.isRule(Self.trimmed($0)) })
        skipped = inactive
        for raw in active {
            let line = Self.trimmed(raw)
            if line.hasPrefix("!") { continue }  // "!#include" and the like
            if Self.runs(line, trusted: trusted) { lines.append(line) } else { skipped += 1 }
        }
    }

    /// Whether `line` (trimmed) is a scriptlet, or a hiding rule only the page script can apply.
    static func isRule(_ line: String) -> Bool {
        guard mayBeRule(line.utf8), !line.hasPrefix("!") else { return false }
        if let parts = FilterList.cosmetic(line) {
            if FilterList.hidingRule(parts) != nil { return false }
            // An exception for a plain selector undoes a WebKit rule, which the page script can't.
            if parts.marker.hasPrefix("#@"), Scriptlets.parse(line) == nil, FilterList.usableSelector(parts.selector) != nil { return false }
        }
        return Scriptlets.parse(line) != nil || ProceduralHiding.parse(line, trusted: true) != nil
    }

    private static func runs(_ line: String, trusted: Bool) -> Bool {
        Scriptlets.parse(line) != nil ? ScriptletTable.counts(line, trusted: trusted) : ProceduralTable.counts(line, trusted: trusted)
    }

    /// `!#if …`, `!#else` or `!#endif`.
    static func isCondition<Bytes: Collection>(_ line: Bytes) -> Bool where Bytes.Element == UInt8 {
        line.drop(while: { $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t") }).starts(with: "!#".utf8)
    }

    /// Cheap and never wrong about a real one. What keeps a hiding rule from WebKit is a "site.*", "~site" or path
    /// among its sites, a marker of its own ("#?#", "#%#", "#$#", each also "#@…"), a "+js(", or an operator's ":name";
    /// most of a big list's lines have none, an address in a selector ("https://") included.
    private static func mayBeRule<Bytes: Collection>(_ line: Bytes) -> Bool where Bytes.Element == UInt8 {
        var hash = false, siteForm = false
        var previous: UInt8 = 0
        for byte in line {
            if hash {
                switch byte {
                case UInt8(ascii: "?"), UInt8(ascii: "%"), UInt8(ascii: "$"):
                    if previous == UInt8(ascii: "#") || previous == UInt8(ascii: "@") { return true }
                case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "-"):
                    if previous == UInt8(ascii: ":") || previous == UInt8(ascii: "+") { return true }
                default: break
                }
            } else if byte == UInt8(ascii: "#") {
                if siteForm { return true }
                hash = true
            } else if byte == UInt8(ascii: "*") || byte == UInt8(ascii: "~") || byte == UInt8(ascii: "/") {
                siteForm = true
            }
            previous = byte
        }
        return false
    }

    private static func trimmed(_ line: Substring) -> String { line.trimmingCharacters(in: .whitespaces) }
}
