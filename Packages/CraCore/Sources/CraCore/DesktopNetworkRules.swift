import Foundation

/// The intersection of ABP network filters and Chromium's declarative request API.
/// Keep all conditions of a rule or skip the entire rule.
public enum DesktopNetworkRules {
    public struct Condition: Codable, Hashable {
        public var urlFilter: String?
        public var requestDomains: [String]?
        public var initiatorDomains: [String]?
        public var excludedInitiatorDomains: [String]?
        public var resourceTypes: [String]?
        public var excludedResourceTypes: [String]?
        public var domainType: String?
        public var isUrlFilterCaseSensitive: Bool?
    }

    public struct Rule: Codable {
        public struct Action: Codable { public let type: String }
        public let id: Int
        public let priority: Int
        public let action: Action
        public let condition: Condition
    }

    struct Filter: Hashable {
        var condition: Condition
        var priority: Int
        var allow: Bool
    }

    private static let types = [
        "script": "script", "image": "image", "stylesheet": "stylesheet", "css": "stylesheet",
        "subdocument": "sub_frame", "frame": "sub_frame", "xmlhttprequest": "xmlhttprequest",
        "xhr": "xmlhttprequest", "font": "font", "media": "media", "object": "object",
        "ping": "ping", "beacon": "ping", "websocket": "websocket", "other": "other",
    ]

    static func parse(_ line: String) -> Filter? {
        let allow = line.hasPrefix("@@")
        let body = allow ? line.dropFirst(2) : line[...]
        let dollar = body.utf8.firstIndex(of: UInt8(ascii: "$"))
        let pattern = dollar.map { body[..<$0] } ?? body
        // Chromium rejects the entire dynamic update if a domain anchor starts with a wildcard.
        guard !pattern.isEmpty, pattern.utf8.count <= 2000,
              !pattern.hasPrefix("||*"),
              !pattern.utf8.contains(where: { $0 >= 0x80 || $0 == UInt8(ascii: "#") || $0 == 0x20 || (0x09...0x0D).contains($0) }),
              !(pattern.utf8.count > 1 && pattern.utf8.first == UInt8(ascii: "/") && pattern.utf8.last == UInt8(ascii: "/")) else { return nil }
        var c = Condition()
        var included = Set<String>()
        var excluded = Set<String>()
        var important = false
        var documentException = false
        if let dollar {
            let rawOptions = Substring(body.utf8[body.utf8.index(after: dollar)...])
            for raw in rawOptions.split(separator: ",", omittingEmptySubsequences: false) {
                let option = raw.lowercased()
                if option.hasPrefix("domain=") || option.hasPrefix("from=") {
                    let names = option.drop(while: { $0 != "=" }).dropFirst().split(separator: "|", omittingEmptySubsequences: false)
                    guard !names.isEmpty, c.initiatorDomains == nil, c.excludedInitiatorDomains == nil else { return nil }
                    var only: [String] = [], unless: [String] = []
                    for name in names {
                        let negated = name.first == "~"
                        guard let domain = ParsedBlocklist.domain(negated ? name.dropFirst() : name[...]),
                              !name.hasSuffix(".") else { return nil }
                        if negated { unless.append(domain) } else { only.append(domain) }
                    }
                    if !only.isEmpty { c.initiatorDomains = only.sorted() }
                    if !unless.isEmpty { c.excludedInitiatorDomains = unless.sorted() }
                    continue
                }
                switch option {
                case "third-party", "3p", "~first-party", "~1p": c.domainType = "thirdParty"
                case "first-party", "1p", "~third-party", "~3p": c.domainType = "firstParty"
                case "match-case": c.isUrlFilterCaseSensitive = true
                case "important": important = true
                case "document", "doc":
                    guard allow else { return nil }
                    documentException = true
                default:
                    let negated = option.hasPrefix("~")
                    guard let type = types[negated ? String(option.dropFirst()) : option] else { return nil }
                    if negated { excluded.insert(type) } else { included.insert(type) }
                }
            }
        }
        if documentException {
            guard included.isEmpty, excluded.isEmpty else { return nil }
            c.resourceTypes = ["main_frame", "sub_frame"]
        } else if !included.isEmpty {
            included.subtract(excluded)
            guard !included.isEmpty else { return nil }
            c.resourceTypes = included.sorted()
        } else {
            // Top-level browsing has always been allowed by Cra's advertising filter.
            c.excludedResourceTypes = excluded.isEmpty ? ["main_frame"] : excluded.union(["main_frame"]).sorted()
        }
        if pattern.utf8.starts(with: "||".utf8), pattern.utf8.last == UInt8(ascii: "^"),
           let host = ParsedBlocklist.domain(Substring(pattern.utf8[pattern.utf8.index(pattern.utf8.startIndex, offsetBy: 2)..<pattern.utf8.index(before: pattern.utf8.endIndex)])) {
            c.requestDomains = [host]
        } else if pattern != "*" {
            c.urlFilter = String(pattern)
        } else if dollar == nil {
            return nil
        }
        return Filter(condition: c, priority: important ? (allow ? 4 : 3) : (allow ? 2 : 1), allow: allow)
    }

    private static let badfilter = Array("badfilter".utf8)

    private static func hasBadfilter(_ utf8: Substring.UTF8View) -> Bool {
        guard utf8.count >= badfilter.count else { return false }
        var i = utf8.startIndex
        let limit = utf8.index(utf8.endIndex, offsetBy: -badfilter.count + 1)
        while i < limit {
            if utf8[i] == badfilter[0], utf8[i...].starts(with: badfilter) { return true }
            i = utf8.index(after: i)
        }
        return false
    }

    static func disabledRule(_ line: String) -> String? {
        // Nearly no line has it, and splitting every line's options to find out is slow.
        guard let firstDollar = line.utf8.firstIndex(of: UInt8(ascii: "$")),
              hasBadfilter(Substring(line.utf8[line.utf8.index(after: firstDollar)...]).utf8),
              let dollar = line.lastIndex(of: "$") else { return nil }
        let options = line[line.index(after: dollar)...].split(separator: ",")
        guard options.contains("badfilter") else { return nil }
        let remaining = options.filter { $0 != "badfilter" }.joined(separator: ",")
        return String(line[..<dollar]) + (remaining.isEmpty ? "" : "$" + remaining)
    }

    /// The host of a line that is only `||host^`, as about three quarters of the lists' lines are; nil for any other.
    private static func plainHost(_ line: String) -> String? {
        let utf8 = line.utf8
        guard utf8.count >= 5, utf8.count <= 2000,
              utf8.last == UInt8(ascii: "^"), utf8.starts(with: "||".utf8) else { return nil }
        let start = utf8.index(utf8.startIndex, offsetBy: 2)
        let end = utf8.index(before: utf8.endIndex)
        return ParsedBlocklist.domain(Substring(utf8[start..<end]))
    }

    public static let dynamicRuleLimit = 30_000

    /// A main-frame exception covers the whole document, including embedded frames.
    /// Anchoring the scheme and the end of the host keeps sibling hosts and subdomains independent.
    public static func siteExceptions(for hosts: [String], after count: Int) -> [Rule] {
        var rules: [Rule] = []
        for host in hosts.sorted() {
            for scheme in ["http", "https"] {
                let condition = Condition(urlFilter: "|\(scheme)://\(host)^", requestDomains: [host], resourceTypes: ["main_frame"])
                rules.append(Rule(id: count + rules.count + 1, priority: 5, action: .init(type: "allowAllRequests"), condition: condition))
            }
        }
        return rules
    }

    /// One group for hosts with identical conditions. Large DNS subscriptions therefore use
    /// hundreds of declarative rules instead of hundreds of thousands.
    public static func compile(domains: [String], lines: [String]) -> [Rule] {
        var filters = [Filter]()
        var seen = Set<Filter>()
        var groups = [Filter: [String]]()
        var order = [Filter]()
        if !domains.isEmpty {
            let c = Condition(excludedResourceTypes: ["main_frame"], domainType: "thirdParty")
            let base = Filter(condition: c, priority: 1, allow: false)
            order.append(base)
            groups[base] = domains
        }
        let disabled = Set(lines.compactMap(disabledRule).compactMap(parse))
        // `||host^` lines all make this one group, so they skip parse().
        let plain = Filter(condition: Condition(excludedResourceTypes: ["main_frame"]), priority: 1, allow: false)
        let disabledPlain = Set(disabled.compactMap { off -> String? in
            guard let host = off.condition.requestDomains?.first else { return nil }
            var base = off
            base.condition.requestDomains = nil
            return base == plain ? host : nil
        })
        var plainHosts: [String] = []
        for line in lines {
            if let host = plainHost(line) {
                if disabledPlain.contains(host) { continue }
                if plainHosts.isEmpty { order.append(plain) }
                plainHosts.append(host)
                continue
            }
            guard var filter = parse(line), !disabled.contains(filter) else { continue }
            if let host = filter.condition.requestDomains?.first {
                filter.condition.requestDomains = nil
                if groups[filter] == nil { order.append(filter) }
                groups[filter, default: []].append(host)
            } else if seen.insert(filter).inserted {
                filters.append(filter)
            }
        }
        if !plainHosts.isEmpty { groups[plain] = plainHosts }
        for base in order {
            var hosts = groups[base] ?? []
            hosts.sort()
            var unique = 0
            for host in hosts where unique == 0 || hosts[unique - 1] != host {
                hosts[unique] = host
                unique += 1
            }
            for start in stride(from: 0, to: unique, by: 1000) {
                var filter = base
                filter.condition.requestDomains = Array(hosts[start..<min(start + 1000, unique)])
                filters.append(filter)
            }
        }
        return filters.enumerated().map { i, f in
            Rule(id: i + 1, priority: f.priority, action: .init(type: f.allow && f.condition.resourceTypes?.contains("main_frame") == true ? "allowAllRequests" : (f.allow ? "allow" : "block")), condition: f.condition)
        }
    }
}
