import Foundation

/// Cra's network rules for WebKit pages (the protected-media tabs and the sites switched to Safari's engine): the
/// same rules the Chromium engine gets (DesktopNetworkRules.compile, from every list that is on and My filters),
/// written as WebKit content-blocker lists (WKContentRuleList's JSON). WebKit has no per-request callback, so it
/// compiles these itself and checks each load against them.
///
/// WebKit reads a list's rules in order: `ignore-previous-rules` undoes what came before it, so the rules go out by
/// Chromium's priority (blocks, exceptions, `$important` blocks, `$important` exceptions). Each list is checked on its
/// own, so a big selection is split into lists that each repeat every rule above the plain blocks. Every list ends
/// by letting a tab's own page load, as Chromium's rules leave `main_frame` alone. A paused site isn't here: a WebKit
/// page takes the lists off before it loads one (WebKitContentBlocking).
public enum WebKitContentRules {
    /// WebKit refuses a list over 150,000 rules; Crest splits at 70,000, and so does Cra.
    public static let maxRulesPerList = 70_000

    /// The JSON of each list, none when `rules` holds nothing WebKit can use.
    public static func lists(from rules: [DesktopNetworkRules.Rule], maxRules: Int = maxRulesPerList) -> [String] {
        build(from: rules, maxRules: maxRules).lists
    }

    /// The lists' JSON and how many rules they hold in all (cra.log's count).
    public static func build(from rules: [DesktopNetworkRules.Rule], maxRules: Int = maxRulesPerList) -> (lists: [String], rules: Int) {
        var plain: [String] = []
        var after: [String] = []
        var blocksAfter = false
        let ordered = rules.enumerated().sorted { a, b in
            let pa = rank(a.element), pb = rank(b.element)
            return pa != pb ? pa < pb : a.offset < b.offset
        }
        for (_, rule) in ordered {
            let converted = convert(rule)
            if rule.priority <= 1 && rule.action.type == "block" { plain += converted } else {
                after += converted
                if rule.action.type == "block" && !converted.isEmpty { blocksAfter = true }
            }
        }
        guard !plain.isEmpty || blocksAfter else { return ([], 0) }
        after += pageLoads
        // Every list ends with the same rules.
        let tail = after.joined(separator: ",") + "]"
        let room = max(1, maxRules - after.count)
        var lists: [String] = []
        var count = 0
        var start = 0
        repeat {
            let slice = plain[start..<min(start + room, plain.count)]
            lists.append(slice.isEmpty ? "[" + tail : "[" + slice.joined(separator: ",") + "," + tail)
            count += slice.count + after.count
            start += room
        } while start < plain.count
        return (lists, count)
    }

    /// Order within the same priority: blocks before the exceptions that undo them.
    private static func rank(_ rule: DesktopNetworkRules.Rule) -> Int {
        rule.priority * 2 + (rule.action.type == "block" ? 0 : 1)
    }

    /// A tab's own page and a popup's page always load (Chromium's rules exclude `main_frame`); their subresources are
    /// still checked.
    static let pageLoads = [
        #"{"action":{"type":"ignore-previous-rules"},"trigger":{"load-context":["top-frame"],"resource-type":["document"],"url-filter":".*"}}"#,
        #"{"action":{"type":"ignore-previous-rules"},"trigger":{"resource-type":["popup"],"url-filter":".*"}}"#,
    ]

    /// One Chromium rule as WebKit rules, in JSON: one for each host it names (WebKit's url-filter has no alternation),
    /// none for what WebKit can't say. Written by hand, as Strict has 175,000 of them and a page waits for them; the keys
    /// stay sorted, as the compiled lists are kept under their text's hash.
    static func convert(_ rule: DesktopNetworkRules.Rule) -> [String] {
        let c = rule.condition
        let isBlock = rule.action.type == "block"
        var head = #"{"action":{"type":""# + (isBlock ? "block" : "ignore-previous-rules") + #""},"trigger":{"#
        // `$document` exceptions: every load of a page on the site.
        if rule.action.type == "allowAllRequests" {
            if let filter = c.urlFilter {
                guard let top = regex(filter) else { return [] }
                head += #""if-top-url":["# + quoted(top) + "],"
            } else if let hosts = c.requestDomains, !hosts.isEmpty {
                head += #""if-domain":"# + domains(hosts)
            } else {
                return []
            }
            return [head + #""url-filter":".*"}}"#]
        }
        if let only = c.initiatorDomains {
            // WebKit can't combine the two; an exception keeps the sites it names, a block whose sites have holes is
            // left out rather than blocking where the list said not to.
            if c.excludedInitiatorDomains != nil && isBlock { return [] }
            head += #""if-domain":"# + domains(only)
        }
        switch c.domainType {
        case "thirdParty": head += #""load-type":["third-party"],"#
        case "firstParty": head += #""load-type":["first-party"],"#
        default: break
        }
        if let types = resourceTypes(c) {
            guard !types.isEmpty else { return [] }
            head += #""resource-type":["# + types.map { "\"\($0)\"" }.joined(separator: ",") + "],"
        }
        if c.initiatorDomains == nil, let unless = c.excludedInitiatorDomains { head += #""unless-domain":"# + domains(unless) }
        head += #""url-filter":"#
        let end = c.isUrlFilterCaseSensitive == true ? #","url-filter-is-case-sensitive":true}}"# : "}}"
        if let hosts = c.requestDomains { return hosts.map { head + quoted(hostPattern($0)) + end } }
        guard let pattern = c.urlFilter else { return [head + #"".*""# + end] }
        return regex(pattern).map { [head + quoted($0) + end] } ?? []
    }

    private static func domains(_ hosts: [String]) -> String {
        "[" + hosts.map { quoted("*" + $0) }.joined(separator: ",") + "],"
    }

    /// `text` as a JSON string, as JSONSerialization writes it.
    private static func quoted(_ text: String) -> String {
        var out: [UInt8] = [UInt8(ascii: "\"")]
        out.reserveCapacity(text.utf8.count + 8)
        for byte in text.utf8 {
            if byte < 0x20 {
                let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
                return String(decoding: data ?? Data(#""""#.utf8), as: UTF8.self)
            }
            if byte == UInt8(ascii: "\\") || byte == UInt8(ascii: "\"") { out.append(UInt8(ascii: "\\")) }
            out.append(byte)
        }
        out.append(UInt8(ascii: "\""))
        return String(decoding: out, as: UTF8.self)
    }

    /// WebKit's resource types for Chromium's; nil for every type. `main_frame` needs nothing: `pageLoads` keeps it.
    static func resourceTypes(_ c: DesktopNetworkRules.Condition) -> [String]? {
        if c.resourceTypes == nil && c.excludedResourceTypes == ["main_frame"] { return nil }
        if let included = c.resourceTypes {
            return Array(Set(included.compactMap { webKitTypes[$0] })).sorted()
        }
        let excluded = Set((c.excludedResourceTypes ?? []).compactMap { webKitTypes[$0] })
        guard !excluded.isEmpty else { return nil }
        return allTypes.filter { !excluded.contains($0) }
    }

    private static let webKitTypes = [
        "script": "script", "image": "image", "stylesheet": "style-sheet", "sub_frame": "document",
        "xmlhttprequest": "fetch", "font": "font", "media": "media", "object": "other", "ping": "ping",
        "websocket": "websocket", "other": "other",
    ]
    private static let allTypes = ["document", "fetch", "font", "image", "media", "other", "ping", "script", "style-sheet", "svg-document", "websocket"]

    /// A whole host and its subdomains (`||host^`), on any scheme and port.
    static func hostPattern(_ host: String) -> String {
        "^[^:]+://+([^:/]+\\.)?" + escape(host) + "[:/]"
    }

    /// The separator `^` stands for: anything but a letter, a digit or `_ - . %` (the end of the address too).
    private static let separator = "[^a-zA-Z0-9_.%-]"

    /// An Adblock Plus address pattern (`||`, `|`, `*`, `^`) as the regular expression WebKit's url-filter takes, which
    /// has no alternation and anchors only at its ends. Nil for one it can't take.
    static func regex(_ pattern: String) -> String? {
        var body = pattern.utf8[...]
        var out: [UInt8] = []
        out.reserveCapacity(body.count + 32)
        if body.starts(with: "||".utf8) {
            out.append(contentsOf: "^[^:]+://+([^:/]+\\.)?".utf8)
            body = body.dropFirst(2)
        } else if body.first == UInt8(ascii: "|") {
            out.append(UInt8(ascii: "^"))
            body = body.dropFirst()
        }
        var anchoredEnd = false
        if body.last == UInt8(ascii: "|") {
            anchoredEnd = true
            body = body.dropLast()
        }
        // A leading or trailing wildcard says nothing (WebKit's filter isn't anchored), and slows WebKit's matcher.
        if out.isEmpty { while body.first == UInt8(ascii: "*") { body = body.dropFirst() } }
        if !anchoredEnd { while body.last == UInt8(ascii: "*") { body = body.dropLast() } }
        var i = body.startIndex
        while i < body.endIndex {
            let byte = body[i]
            let next = body.index(after: i)
            if byte == UInt8(ascii: "*") {
                out.append(contentsOf: ".*".utf8)
            } else if byte == UInt8(ascii: "^") {
                let last = next == body.endIndex
                out.append(contentsOf: (last ? (anchoredEnd ? separator + "?" : "(" + separator + ".*)?$") : separator).utf8)
                if last && !anchoredEnd { return String(decoding: out, as: UTF8.self) }
            } else {
                if isRegexSpecial(byte) { out.append(UInt8(ascii: "\\")) }
                out.append(byte)
            }
            i = next
        }
        if anchoredEnd { out.append(UInt8(ascii: "$")) }
        guard !out.isEmpty, out.allSatisfy({ $0 < 0x80 }) else { return out.isEmpty ? ".*" : nil }
        return String(decoding: out, as: UTF8.self)
    }

    private static func isRegexSpecial(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "\\"), UInt8(ascii: "."), UInt8(ascii: "+"), UInt8(ascii: "?"),
             UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "["), UInt8(ascii: "]"),
             UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "$"), UInt8(ascii: "|"),
             UInt8(ascii: "^"), UInt8(ascii: "*"): true
        default: false
        }
    }

    private static func escape(_ text: String) -> String {
        guard text.utf8.contains(where: isRegexSpecial) else { return text }
        var out: [UInt8] = []
        out.reserveCapacity(text.utf8.count + 8)
        for byte in text.utf8 {
            if isRegexSpecial(byte) { out.append(UInt8(ascii: "\\")) }
            out.append(byte)
        }
        return String(decoding: out, as: UTF8.self)
    }
}
