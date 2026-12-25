import Foundation

/// Element hiding a stylesheet can't express (#845): a promoted post on X or Instagram is an ordinary post whose only
/// mark is the text "Promoted" or "Sponsored" in it, so lists find it with uBlock Origin's procedural operators,
/// `x.com##div[data-testid="cellInnerDiv"]:has(span:has-text(/^Ad$/))`, `:upward(3)` to the post around the label,
/// `:xpath(…)`, `:matches-css(…)`. Cra's runner (Resources/blocklist/procedural.js) evaluates these on the page in
/// Cra's own world and hides what they select, again as the page changes. It also takes site-specific selectors the
/// stylesheet path leaves out (DesktopHidingRules accepts only plain selector tokens), because the runner only
/// selects elements and never puts a list's text into a stylesheet. A rule for every site stays out: a procedural
/// selector on every page of every site costs too much.
public enum ProceduralHiding {
    /// The operators procedural.js runs (uBlock Origin's, AdGuard's and Adblock Plus's names).
    public static let operators = [
        "has-text", "contains", "-abp-contains", "has", "-abp-has", "if", "if-not", "not", "upward", "nth-ancestor",
        "xpath", "matches-css", "matches-css-before", "matches-css-after", "min-text-length", "matches-attr",
        "matches-path", "remove", "remove-attr", "remove-class", "watch-attr", "style",
    ]

    /// Operators a selector may contain that the runner can't, so the rule is left out.
    static let unsupported = [":matches-prop(", ":matches-media(", ":others(", ":shadow(", ":-abp-properties(", ":spath("]
    private static let unsupportedBytes: [[UInt8]] = unsupported.map { Array($0.utf8) }
    private static let extendedSyntaxBytes: [[UInt8]] = FilterList.extendedSyntax.map { Array($0.utf8) }
    private static let styleBytes: [UInt8] = Array(":style(".utf8)

    public struct Rule: Equatable, Sendable {
        public var hosts: [String]
        public var excluded: [String]
        public var selector: String
        public var exception: Bool
    }

    /// Global rules start directly with a cosmetic marker (`##`, `#@#`, `#?#`, …), so `parts.domains` is
    /// guaranteed empty and `parse` always skips them.
    private static func startsWithCosmeticMarker(_ line: String) -> Bool {
        line.utf8.withContiguousStorageIfAvailable { buf in
            let n = buf.count
            guard n >= 2, buf[0] == 0x23 else { return false }
            let mLen: Int
            switch buf[1] {
            case 0x23: mLen = 2 // ##
            case 0x40: // #@
                guard n >= 3 else { return false }
                if buf[2] == 0x23 { mLen = 3 } // #@#
                else if n >= 4, buf[3] == 0x23, buf[2] == 0x3F || buf[2] == 0x24 || buf[2] == 0x25 { mLen = 4 }
                else { return false }
            case 0x3F, 0x24, 0x25:
                guard n >= 3, buf[2] == 0x23 else { return false }
                mLen = 3
            default:
                return false
            }
            return mLen == n || buf[mLen] < 0x80
        } ?? false
    }

    @inline(__always)
    private static func matchesBytes(_ buf: UnsafeBufferPointer<UInt8>, at start: Int, _ needle: [UInt8]) -> Bool {
        let len = needle.count
        guard start + len <= buf.count else { return false }
        for k in 0..<len where buf[start + k] != needle[k] { return false }
        return true
    }

    /// Single-pass ASCII inspection of `selector` for braces and `:operator` markers. Returns `nil` if non-ASCII.
    private static func classifyASCII(_ selector: Substring, trusted: Bool) -> (rejected: Bool, procedural: Bool)? {
        let result: ((rejected: Bool, procedural: Bool)?)? = selector.utf8.withContiguousStorageIfAvailable { buf in
            let n = buf.count
            var hasColon = false
            for i in 0..<n {
                let b = buf[i]
                if b >= 0x80 { return nil }
                if b == 0x7B || b == 0x7D { return (true, false) } // '{' or '}'
                if b == 0x3A { hasColon = true }
            }
            guard hasColon else { return (false, false) }
            var procedural = false
            for i in 0..<n where buf[i] == 0x3A { // ':'
                for needle in unsupportedBytes where matchesBytes(buf, at: i, needle) {
                    return (true, false)
                }
                if !trusted, matchesBytes(buf, at: i, styleBytes) {
                    return (true, false)
                }
                if !procedural {
                    for needle in extendedSyntaxBytes where matchesBytes(buf, at: i, needle) {
                        procedural = true
                        break
                    }
                }
            }
            return (false, procedural)
        }
        return result ?? nil
    }

    /// One line, nil when the stylesheet path takes it (or nobody can).
    public static func parse(_ line: String, trusted: Bool) -> Rule? {
        guard line.utf8.count <= 4096, !startsWithCosmeticMarker(line),
              let parts = FilterList.cosmeticSlice(line), !parts.domains.isEmpty else { return nil }
        let isQuestion: Bool
        let exception: Bool
        switch parts.marker {
        case "##": isQuestion = false; exception = false
        case "#?#": isQuestion = true; exception = false
        case "#@#": isQuestion = false; exception = true
        case "#@?#": isQuestion = true; exception = true
        default: return nil
        }
        let rawSel = parts.selector
        let selector: Substring
        if let first = rawSel.utf8.first, let last = rawSel.utf8.last,
           first < 0x80, last < 0x80, first != 0x20, first != 0x09, last != 0x20, last != 0x09 {
            selector = rawSel
        } else {
            selector = Substring(rawSel.trimmingCharacters(in: .whitespaces))
        }
        guard let firstByte = selector.utf8.first else { return nil }
        if firstByte == 0x2B, selector.hasPrefix("+js(") { return nil }
        if firstByte == 0x5E, selector.hasPrefix("^") { return nil }
        let procedural: Bool
        if let ascii = classifyASCII(selector, trusted: trusted) {
            guard !ascii.rejected else { return nil }
            procedural = ascii.procedural
        } else {
            guard !selector.contains("{"), !selector.contains("}"),
                  !unsupported.contains(where: selector.contains) else { return nil }
            // :style() writes the list's CSS into the page: only from a list Cra trusts.
            if selector.contains(":style("), !trusted { return nil }
            procedural = selector.utf8.contains(0x3A) && FilterList.extendedSyntax.contains(where: selector.contains)
        }
        // `#?#` without a procedural operator (one line in EasyList) stays unused, as before #845 (#849's counts).
        if isQuestion, !procedural { return nil }
        // A plain selector the stylesheet path reads stays there.
        if !procedural, DesktopHidingRules.accepts(line: line, parts: parts) { return nil }
        guard let scopes = PageRuleDomains.parse(String(parts.domains)), !scopes.only.isEmpty else { return nil }
        let selectorString = String(selector)
        guard balanced(selectorString) else { return nil }
        return Rule(hosts: scopes.only, excluded: scopes.unless, selector: selectorString, exception: exception)
    }

    private static func balanced(_ s: String) -> Bool {
        if let fast = s.utf8.withContiguousStorageIfAvailable({ buf -> Bool? in
            var depth = 0
            var quote: UInt8 = 0
            var escaped = false
            for i in 0..<buf.count {
                let b = buf[i]
                if b >= 0x80 { return nil }
                if escaped { escaped = false; continue }
                if b == 0x5C { escaped = true; continue } // '\\'
                if quote != 0 { if b == quote { quote = 0 }; continue }
                if b == 0x22 || b == 0x27 { quote = b; continue } // '"' or '\''
                if b == 0x28 { depth += 1 } // '('
                else if b == 0x29 { depth -= 1; if depth < 0 { return false } } // ')'
            }
            return depth == 0 && quote == 0
        }) ?? nil {
            return fast
        }
        var depth = 0
        var quote: Character?
        var escaped = false
        for c in s {
            if escaped { escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if let q = quote { if c == q { quote = nil }; continue }
            if c == "\"" || c == "'" { quote = c; continue }
            if c == "(" { depth += 1 } else if c == ")" { depth -= 1; if depth < 0 { return false } }
        }
        return depth == 0 && quote == nil
    }
}

/// The procedural rules of the lists in use, by host.
public struct ProceduralTable: Equatable, Sendable {
    private var selectors: [String: [String]] = [:]
    private var exceptions: [String: Set<String>] = [:]
    private var excludedBy: [String: [String: [String]]] = [:]
    public private(set) var count = 0

    public init() {}

    public mutating func add(lines: [String], trusted: Bool) {
        var seenByHost: [String: Set<String>] = [:]
        for line in lines {
            guard let rule = ProceduralHiding.parse(line, trusted: trusted) else { continue }
            if rule.exception {
                for host in rule.hosts { exceptions[host, default: []].insert(rule.selector) }
                continue
            }
            var added = false
            for host in rule.hosts {
                if seenByHost[host] == nil {
                    seenByHost[host] = Set(selectors[host] ?? [])
                }
                guard seenByHost[host]!.insert(rule.selector).inserted else { continue }
                selectors[host, default: []].append(rule.selector)
                if !rule.excluded.isEmpty { excludedBy[host, default: [:]][rule.selector] = rule.excluded }
                added = true
            }
            if added { count += 1 }
        }
    }

    /// Whether `line` is a rule this table runs (for the list's counts).
    public static func counts(_ line: String, trusted: Bool) -> Bool { ProceduralHiding.parse(line, trusted: trusted) != nil }

    /// The selectors the runner applies on `host`.
    public func selectors(for host: String) -> [String] {
        let keys = ScriptletTable.keys(for: host).filter { !$0.isEmpty }
        let scopes = Set(keys)
        var off = Set<String>()
        for key in keys { off.formUnion(exceptions[key] ?? []) }
        var out: [String] = []
        for key in keys {
            for selector in selectors[key] ?? [] where !off.contains(selector) && !out.contains(selector) {
                if let excluded = excludedBy[key]?[selector], !scopes.isDisjoint(with: excluded) { continue }
                out.append(selector)
            }
        }
        return out
    }

    public var isEmpty: Bool { selectors.isEmpty }
}
