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

    public static func looksLikeURL(_ s: String, filePaths: Bool = true) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        if filePaths && isFilePath(t) { return true }
        if t.isEmpty || t.contains(" ") { return false }
        if t.range(of: #"^[a-zA-Z][a-zA-Z0-9+.\-]*://"#, options: .regularExpression) != nil { return true }
        if isLocalhost(t) || t.hasPrefix("about:") || t.hasPrefix("view-source:") || t.hasPrefix("data:") || t.hasPrefix("file:") { return true }
        if t.range(of: #"^(\d{1,3}\.){3}\d{1,3}(:\d+)?(/.*)?$"#, options: .regularExpression) != nil { return true }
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
        if isLocalhost(t) || t.range(of: #"^(\d{1,3}\.){3}\d{1,3}"#, options: .regularExpression) != nil {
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
    public static func navigation(typed: String, rowURL: String?, rowIsForTyped: Bool) -> String? {
        // A history row from Arc keeps its arc:// address: it opens the Chromium page too (#1768).
        if rowIsForTyped { return rowURL.map(ChromePageAddress.typed) ?? fromInput(typed) }
        return looksLikeURL(typed) ? fromInput(typed) : nil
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
