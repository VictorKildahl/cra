import Foundation

public struct QuickActions: Equatable {
    public private(set) var destinations: [String: String] = [:]

    public init(_ saved: [String: String] = [:]) {
        for (alias, url) in saved where alias == alias.lowercased() {
            _ = save(alias: alias, url: url)
        }
    }

    /// Match before the bar trims its query. A trailing space takes Return back to search.
    public func url(for typed: String) -> String? {
        destinations[typed.lowercased()]
    }

    public mutating func save(alias: String, url: String, replacing old: String? = nil) -> String? {
        let name = alias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (1...32).contains(name.count), name.first?.isLetter == true || name.first?.isNumber == true,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }), !TypedURL.looksLikeURL(name) else {
            return "Use up to 32 letters, numbers, dashes or underscores. Start with a letter or number."
        }
        guard name == old || destinations[name] == nil else { return "That alias is already in use." }
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: address, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else {
            return "Enter an HTTP or HTTPS URL without a username or password."
        }
        if let old { remove(old) }
        destinations[name] = address
        return nil
    }

    public mutating func remove(_ alias: String) {
        destinations[alias] = nil
    }
}
