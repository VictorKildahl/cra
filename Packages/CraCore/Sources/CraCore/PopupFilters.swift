import Foundation

/// The lists' `$popup` rules: the new tabs a page may not open. A click anywhere on some pages opens an ad in a new
/// tab, which Chromium's pop-up blocker allows because a click asked; uBlock Origin closes it when its address matches
/// a `$popup` rule, and Cra doesn't open it. Only rules that say `$popup` count, as in uBlock Origin: the others are
/// for a page's own requests. A rule with an option Cra doesn't know is left out whole, since the option could narrow it.
public struct PopupFilters: Sendable {
    struct Filter: Hashable {
        /// `||host^`: the host and its subdomains, any path. Otherwise `pattern` is matched against the whole address.
        var host: String?
        var pattern: String?
        var caseSensitive = false
        var onlyOn: [String] = []
        var notOn: [String] = []
        var thirdParty: Bool?
        var important = false
    }

    private struct Compiled: Sendable {
        let filter: Filter
        let regex: NSRegularExpression?

        func matches(url: String, host: String, opener: String?) -> Bool {
            if let only = filter.host {
                guard host == only || host.hasSuffix("." + only) else { return false }
            } else {
                guard let regex, regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil else { return false }
            }
            if !filter.onlyOn.isEmpty || !filter.notOn.isEmpty {
                guard let opener else { return false }
                let within = { (domain: String) in opener == domain || opener.hasSuffix("." + domain) }
                if !filter.onlyOn.isEmpty && !filter.onlyOn.contains(where: within) { return false }
                if filter.notOn.contains(where: within) { return false }
            }
            if let thirdParty = filter.thirdParty {
                guard let opener else { return !thirdParty }
                if (FilterList.site(host) != FilterList.site(opener)) != thirdParty { return false }
            }
            return true
        }
    }

    private var blocks: [Compiled] = []
    private var exceptions: [Compiled] = []

    public init() {}

    /// Every line of the lists that are on, in any order: lines without `$popup` are skipped here.
    public init(lines all: [String]) {
        let lines = all.filter(Self.mentionsPopup)
        let disabled = Set(lines.compactMap { line -> Filter? in
            guard let off = DesktopNetworkRules.disabledRule(line) else { return nil }
            return Self.parse(off)?.filter
        })
        var seen = Set<Filter>()
        for line in lines {
            guard let (filter, allow) = Self.parse(line), !disabled.contains(filter), seen.insert(filter).inserted else { continue }
            var regex: NSRegularExpression?
            if filter.host == nil {
                guard let pattern = filter.pattern, let source = WebKitContentRules.regex(pattern),
                      let compiled = try? NSRegularExpression(pattern: source, options: filter.caseSensitive ? [] : [.caseInsensitive])
                else { continue }
                regex = compiled
            }
            let entry = Compiled(filter: filter, regex: regex)
            if allow { exceptions.append(entry) } else { blocks.append(entry) }
        }
    }

    public var isEmpty: Bool { blocks.isEmpty }

    /// Whether a page at `opener` may not open a tab at `url`: a rule blocks it and no exception allows it (an
    /// `$important` rule wins over exceptions).
    public func blocks(url: String, opener: String) -> Bool {
        guard !blocks.isEmpty, let host = URL(string: url)?.host?.lowercased() else { return false }
        let openerHost = URL(string: opener)?.host?.lowercased()
        let matching = blocks.filter { $0.matches(url: url, host: host, opener: openerHost) }
        guard !matching.isEmpty else { return false }
        if matching.contains(where: \.filter.important) { return true }
        return !exceptions.contains { $0.matches(url: url, host: host, opener: openerHost) }
    }

    /// Whether `line` says "popup" at all, in any case. Nearly every line of a list doesn't, and reading its options is slow.
    static func mentionsPopup(_ line: String) -> Bool {
        var line = line
        return line.withUTF8 { bytes in
            guard bytes.count > 5 else { return false }
            for i in 0..<(bytes.count - 4) where bytes[i] | 0x20 == UInt8(ascii: "p") {
                if bytes[i + 1] | 0x20 == UInt8(ascii: "o"), bytes[i + 2] | 0x20 == UInt8(ascii: "p"),
                   bytes[i + 3] | 0x20 == UInt8(ascii: "u"), bytes[i + 4] | 0x20 == UInt8(ascii: "p") { return true }
            }
            return false
        }
    }

    /// A line as a pop-up rule and whether it's an exception; nil for one without `$popup` or with an option Cra
    /// doesn't know.
    static func parse(_ line: String) -> (filter: Filter, allow: Bool)? {
        let allow = line.hasPrefix("@@")
        let body = allow ? line.dropFirst(2) : line[...]
        guard let dollar = body.lastIndex(of: "$") else { return nil }
        let pattern = body[..<dollar]
        // A regular-expression rule (`/…/`) isn't one Cra reads.
        guard !pattern.isEmpty, !(pattern.count > 1 && pattern.first == "/" && pattern.last == "/"),
              !pattern.contains(where: { !$0.isASCII || $0.isWhitespace }) else { return nil }
        var filter = Filter()
        var popup = false
        for raw in body[body.index(after: dollar)...].split(separator: ",") {
            let option = raw.lowercased()
            if option.hasPrefix("domain=") || option.hasPrefix("from=") {
                for name in option.drop(while: { $0 != "=" }).dropFirst().split(separator: "|") {
                    let negated = name.first == "~"
                    guard let domain = ParsedBlocklist.domain(negated ? name.dropFirst() : name) else { return nil }
                    if negated { filter.notOn.append(domain) } else { filter.onlyOn.append(domain) }
                }
                continue
            }
            switch option {
            case "popup": popup = true
            case "third-party", "3p", "~first-party", "~1p": filter.thirdParty = true
            case "first-party", "1p", "~third-party", "~3p": filter.thirdParty = false
            case "match-case": filter.caseSensitive = true
            case "important": filter.important = true
            default: return nil
            }
        }
        guard popup else { return nil }
        filter.onlyOn.sort()
        filter.notOn.sort()
        if pattern.hasPrefix("||"), pattern.last == "^", let host = ParsedBlocklist.domain(pattern.dropFirst(2).dropLast()) {
            filter.host = host
        } else {
            filter.pattern = String(pattern)
        }
        return (filter, allow)
    }
}
