import Foundation

/// What typed text means as an address: the command bar's rule for telling a URL from a search,
/// and the scheme it gets when it has none.
public enum TypedURL {
    /// Chrome's url_fixer treats absolute and home paths as file addresses (#900).
    private static func isFilePath(_ t: String) -> Bool {
        t.hasPrefix("/") || t == "~" || t.hasPrefix("~/")
    }

    /// A dotted host as typed: labels joined by dots, and one trailing dot, which Chromium's url_fixer keeps.
    private static let dottedHost = #"[\w\-]+(\.[\w\-]+)+\.?"#

    private static func isLocalhost(_ t: String) -> Bool {
        t.range(of: #"^localhost\.?(:\d*)?([/?#].*)?$"#, options: .regularExpression) != nil
    }

    /// A dotted-quad IPv4 address (each octet 0...255), with optional port and path, query or fragment.
    private static func isIPv4(_ t: String) -> Bool {
        guard t.range(of: #"^(\d{1,3}\.){3}\d{1,3}(:\d+)?([/?#]\S*)?$"#, options: .regularExpression) != nil else {
            return false
        }
        let host = t.prefix { !"/:?#".contains($0) }
        return host.split(separator: ".").allSatisfy { UInt8($0) != nil }
    }

    /// The host of "go/docs" or "go/": one word with no dot, then a slash, as a company's link service or intranet has
    /// (#2344). nil for anything else; "24/7" has no letter in its host, so it names none.
    private static func oneWordHost(_ t: String) -> String? {
        guard t.range(of: #"^[\w\-]+/\S*$"#, options: .regularExpression) != nil else { return nil }
        let host = t.prefix { $0 != "/" }
        return host.contains { $0.isLetter } ? host.lowercased() : nil
    }

    /// The one-word hosts whose address was entered in the command bar in `profile`, from history's typed counts:
    /// `looksLikeURL`'s `typedHosts`. Clearing history forgets them.
    public static func typedHosts(in history: some Sequence<HistoryEntry>, on profile: UUID?) -> Set<String> {
        var hosts: Set<String> = []
        for e in history where (e.typedCount ?? 0) > 0 && CommandBarProfileScope.suggests(e, on: profile) {
            guard let host = URLComponents(string: e.url)?.host?.lowercased(), !host.contains("."), oneWordHost(host + "/") != nil else { continue }
            hosts.insert(host)
        }
        return hosts
    }

    /// `typedHosts`: the one-word hosts entered as an address before (`typedHosts(in:on:)`), read only for text that
    /// needs them. As in Chromium's omnibox (autocomplete_input.cc, history_url_provider.cc), "go/docs" is a search,
    /// as "and/or" is, until "go" was entered as an address once; a slash at the end always makes it one ("go/").
    public static func looksLikeURL(_ s: String, filePaths: Bool = true, typedHosts: @autoclosure () -> Set<String> = []) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        if filePaths && isFilePath(t) { return true }
        if t.isEmpty || t.contains(" ") { return false }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil { return true }
        if !isLocalhost(t), let host = oneWordHost(t) { return t.hasSuffix("/") || typedHosts().contains(host) }
        if isLocalhost(t) || t.hasPrefix("about:") || t.hasPrefix("view-source:") || t.hasPrefix("data:") || t.hasPrefix("file:") { return true }
        if isIPv4(t) { return true }
        // host.tld[.][:port][/path|?query|#frag]: Chromium opens a host with a known TLD whatever follows it
        // (autocomplete_input.cc), so "example.com?q=1", "example.com#top" and "example.com." are addresses.
        guard t.range(of: "^" + dottedHost + #"(:\d+)?([/?#]\S*)?$"#, options: .regularExpression) != nil else { return false }
        // A top-level domain is never all digits: "3.14" or "chapter-2.16" is a search, as in Chrome (#545).
        // Nor one letter: "e.g." and "U.S." are searches. IPv4 addresses matched above.
        let host = t.prefix { !"/:?#".contains($0) }
        let tld = host.split(separator: ".").last ?? ""
        return tld.count > 1 && tld.contains { $0.isLetter }
    }

    public static func fromInput(_ s: String, home: String = NSHomeDirectory()) -> String {
        // cra://settings is Chromium's chrome://settings, as Arc's arc:// is (#944).
        let t = ChromePageAddress.typed(s.trimmingCharacters(in: .whitespaces))
        if isFilePath(t) {
            let path = t.hasPrefix("~") ? home + t.dropFirst() : t
            return URL(fileURLWithPath: path, isDirectory: path.hasSuffix("/")).absoluteString
        }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil { return t }
        // Before the bare-scheme check: "localhost:3000" is a host and port, not a "localhost:" URL.
        // A one-word host answers on the local network or to an extension, over HTTP (#2344).
        if isLocalhost(t) || oneWordHost(t) != nil || isIPv4(t) {
            return "http://" + t
        }
        // Before the bare-scheme check: a dotted host and port opens over HTTPS (#1191).
        if t.range(of: "^" + dottedHost + #":\d+([/?#].*)?$"#, options: .regularExpression) != nil {
            return "https://" + t
        }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*:"#, options: .regularExpression) != nil { return t }
        return "https://" + t
    }

    /// The page a command bar "go to" row opens on Return. While the typed text is still what the
    /// row was made for, the row's own address. Text typed past it before the rows caught up (a comma
    /// after "example.com") opens only if it is an address itself; nil means search it (#512).
    public static func navigation(typed: String, rowURL: String?, rowIsForTyped: Bool, typedHosts: @autoclosure () -> Set<String> = []) -> String? {
        // A history row from Arc keeps its arc:// address: it opens the Chromium page too (#1768).
        if rowIsForTyped { return rowURL.map(ChromePageAddress.typed) ?? fromInput(typed) }
        return looksLikeURL(typed, typedHosts: typedHosts()) ? fromInput(typed) : nil
    }

    /// Arc's Edit Pinned URL dialog: the address a pinned tab or favorite gets from the typed text,
    /// or nil when it isn't one (a search, a script, a web address without a host).
    public static func pinnedDestination(_ s: String) -> String? {
        let input = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard looksLikeURL(input) else { return nil }
        let url = fromInput(input)
        guard let parsed = URL(string: url) else { return nil }
        if ["http", "https"].contains(parsed.scheme?.lowercased() ?? ""), parsed.host?.isEmpty != false { return nil }
        return url
    }
}
