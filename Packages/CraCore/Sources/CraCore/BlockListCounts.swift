import Foundation

/// How many of a block list's rules Cra applies, and how many it reads but can't use: what Settings ▸
/// Privacy ▸ Block lists ▸ Advanced… shows under each list (asked for on WhatsApp, 26 Nov 2026: "how
/// much has rules"). A rule is one line Cra acts on: a blocked domain, a network rule (a path, an
/// exception, a rule for some sites) or an element-hiding rule.
public struct BlockListCount: Equatable, Sendable {
    public var applied: Int
    public var skipped: Int

    public init(applied: Int, skipped: Int = 0) {
        self.applied = applied
        self.skipped = skipped
    }

    /// A fetched list (or the person's own filters). With Chromium's network rules (`networkRules`), its
    /// domain lines, network rules and hiding rules apply; an Adblock Plus "||ads.example^" line is one
    /// network rule, not also a domain. Without them, its domains and hiding rules do.
    public init(_ list: CachedBlocklist, networkRules: Bool) {
        let trusted = Scriptlets.isTrusted(source: list.url)
        var used = 0
        var unused = 0
        for line in list.hidingRules {
            if Self.pageRuleRuns(line, trusted: trusted) { used += 1 } else { unused += 1 }
        }
        if networkRules && list.hasNetworkSource {
            applied = list.plainDomains.count + list.networkRules.count + used
        } else {
            applied = list.domains.count + used
        }
        skipped = list.skippedRules + unused
    }

    private static let styleMarker: [UInt8] = Array(":style(".utf8)

    private static func styleOperatorOffset(in line: String) -> Int? {
        Scriptlets.withUTF8Bytes(line) { bytes in
            let len = styleMarker.count
            guard bytes.count >= len else { return nil }
            let limit = bytes.count - len
            var i = 0
            while i <= limit {
                if bytes[i] == UInt8(ascii: ":"),
                   bytes[i + 1] == UInt8(ascii: "s"),
                   bytes[i + 2] == UInt8(ascii: "t"),
                   bytes[i + 3] == UInt8(ascii: "y"),
                   bytes[i + 4] == UInt8(ascii: "l"),
                   bytes[i + 5] == UInt8(ascii: "e"),
                   bytes[i + 6] == UInt8(ascii: "(") {
                    return i
                }
                i += 1
            }
            return nil
        }
    }

    /// True when the line's first `#` starts a cosmetic marker before `styleOffset`, so `:style(` is inside the
    /// selector (or the marker itself is unsupported) and `ProceduralTable.counts(line, trusted: false)` is always false.
    private static func isUntrustedStyleRejected(_ line: String, styleOffset: Int) -> Bool {
        Scriptlets.withUTF8Bytes(line) { bytes in
            var i = 0
            while i < styleOffset {
                if bytes[i] == UInt8(ascii: "#") {
                    guard i + 1 < bytes.count else { return false }
                    let b1 = bytes[i + 1]
                    if b1 == UInt8(ascii: "#") {
                        return i + 2 <= styleOffset
                    }
                    if b1 == UInt8(ascii: "@"), i + 2 < bytes.count {
                        let b2 = bytes[i + 2]
                        if b2 == UInt8(ascii: "#") { return i + 3 <= styleOffset }
                        if (b2 == UInt8(ascii: "?") || b2 == UInt8(ascii: "$") || b2 == UInt8(ascii: "%")),
                           i + 3 < bytes.count, bytes[i + 3] == UInt8(ascii: "#") {
                            return i + 4 <= styleOffset
                        }
                    } else if (b1 == UInt8(ascii: "?") || b1 == UInt8(ascii: "$") || b1 == UInt8(ascii: "%")),
                              i + 2 < bytes.count, bytes[i + 2] == UInt8(ascii: "#") {
                        return i + 3 <= styleOffset
                    }
                    return false
                }
                i += 1
            }
            return false
        }
    }

    private static func pageRuleRuns(_ line: String, trusted: Bool) -> Bool {
        if let rule = Scriptlets.parse(line) {
            return rule.exception || Scriptlets.runs(rule.call, trusted: trusted)
        }
        if let styleOffset = styleOperatorOffset(in: line) {
            if !trusted, isUntrustedStyleRejected(line, styleOffset: styleOffset) { return false }
            return ProceduralTable.counts(line, trusted: trusted)
        }
        return true
    }

    /// A list's page rules (element hiding, scriptlets, procedural hiding; #845): the ones Cra runs, and how many it
    /// keeps but doesn't (a scriptlet it doesn't implement, a `trusted-` one or `:style()` from a list it doesn't trust).
    public static func pageRules(_ list: CachedBlocklist) -> (used: [String], unused: Int) {
        let trusted = Scriptlets.isTrusted(source: list.url)
        var used: [String] = []
        used.reserveCapacity(list.hidingRules.count)
        var unused = 0
        for line in list.hidingRules {
            if pageRuleRuns(line, trusted: trusted) { used.append(line) } else { unused += 1 }
        }
        return (used, unused)
    }

    /// "48,210 rules · 3,102 Cra can’t use"; nothing when the list has no rule at all.
    public var summary: String {
        guard applied > 0 || skipped > 0 else { return "" }
        var text = Self.rules(applied)
        if skipped > 0 { text += " · " + L10n.tr("\(Self.number(skipped)) Cra can’t use") }
        return text
    }

    /// The rules in use across every list that is on, each counted once: Cra's built-in domains and hiding rules,
    /// the fetched lists and the person's own filters. Two lists naming one domain block it once.
    public static func total(builtIn: [[String]], builtInHiding: [String] = [], lists: [CachedBlocklist], networkRules: Bool) -> Int {
        var domainCap = builtIn.reduce(0) { $0 + $1.count }
        var networkCap = 0
        var hidingCap = builtInHiding.count
        for list in lists {
            if networkRules && list.hasNetworkSource {
                domainCap += list.plainDomains.count
                networkCap += list.networkRules.count
            } else {
                domainCap += list.domains.count
            }
            hidingCap += list.hidingRules.count
        }
        var domains = Set<String>()
        domains.reserveCapacity(domainCap)
        var network = Set<String>()
        network.reserveCapacity(networkCap)
        var hiding = Set<String>()
        hiding.reserveCapacity(hidingCap)
        hiding.formUnion(builtInHiding)
        for list in builtIn { domains.formUnion(list) }
        for list in lists {
            if networkRules && list.hasNetworkSource {
                domains.formUnion(list.plainDomains)
                network.formUnion(list.networkRules)
            } else {
                domains.formUnion(list.domains)
            }
            let trusted = Scriptlets.isTrusted(source: list.url)
            for line in list.hidingRules where pageRuleRuns(line, trusted: trusted) {
                hiding.insert(line)
            }
        }
        return domains.count + network.count + hiding.count
    }

    /// The Block lists row on the Privacy pane: what is in use now.
    public static func inUse(rules: Int, lists: Int) -> String {
        guard rules > 0, lists > 0 else { return L10n.tr("No block list is in use.") }
        return L10n.tr("In use: \(Self.rules(rules)) from \(Self.lists(lists)).")
    }

    /// The count is a value of its own, so it keeps its separator ("26,332"); only the word is counted text.
    static func rules(_ n: Int) -> String { L10n.tr("\(number(n)) \(L10n.plural("rules", one: "rule", n))") }
    static func lists(_ n: Int) -> String { L10n.plural("%lld lists", one: "%lld list", n) }

    static func number(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }
}
