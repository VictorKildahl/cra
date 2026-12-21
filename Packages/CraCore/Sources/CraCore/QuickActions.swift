import Foundation

/// URL values retain the original string format; only JavaScript destinations need an object in quick-actions.json.
public enum QuickAction: Codable, Equatable, Sendable {
    case url(String)
    case javaScript(String)

    public enum Kind: String, CaseIterable, Identifiable {
        case url = "URL"
        case javaScript = "JavaScript"
        public var id: String { rawValue }
    }

    public var kind: Kind {
        switch self {
        case .url: return .url
        case .javaScript: return .javaScript
        }
    }

    private enum CodingKeys: String, CodingKey { case script }

    public init(from decoder: Decoder) throws {
        if let url = try? decoder.singleValueContainer().decode(String.self) {
            self = .url(url)
        } else {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self = .javaScript(try container.decode(String.self, forKey: .script))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .url(let url):
            var container = encoder.singleValueContainer()
            try container.encode(url)
        case .javaScript(let script):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(script, forKey: .script)
        }
    }
}

public struct QuickActions: Codable, Equatable, Sendable {
    public private(set) var entries: [String: QuickAction] = [:]

    public var destinations: [String: String] {
        entries.compactMapValues { if case .url(let url) = $0 { return url }; return nil }
    }

    public init(_ saved: [String: String] = [:]) {
        for (alias, url) in saved where alias == alias.lowercased() {
            _ = save(alias: alias, url: url)
        }
    }

    public init(from decoder: Decoder) throws {
        for (alias, action) in try [String: QuickAction](from: decoder) where alias == alias.lowercased() {
            _ = save(alias: alias, action: action)
        }
    }

    public func encode(to encoder: Encoder) throws {
        try entries.encode(to: encoder)
    }

    /// Match before the bar trims its query. A trailing space takes Return back to search.
    public func url(for typed: String) -> String? {
        guard case .url(let url)? = entries[typed.lowercased()] else { return nil }
        return url
    }

    public mutating func save(alias: String, url: String, replacing old: String? = nil) -> String? {
        save(alias: alias, action: .url(url), replacing: old)
    }

    public mutating func save(alias: String, action: QuickAction, replacing old: String? = nil) -> String? {
        let name = alias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard (1...32).contains(name.count), name.first?.isLetter == true || name.first?.isNumber == true,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }), !TypedURL.looksLikeURL(name) else {
            return "Use up to 32 letters, numbers, dashes or underscores. Start with a letter or number."
        }
        guard name == old || entries[name] == nil else { return "That alias is already in use." }

        let destination: QuickAction
        switch action {
        case .url(let url):
            let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.validURL(address) != nil else { return "Enter an HTTP or HTTPS URL without a username or password." }
            destination = .url(address)
        case .javaScript(let script):
            guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Enter a JavaScript snippet." }
            destination = .javaScript(script)
        }

        if let old { remove(old) }
        entries[name] = destination
        return nil
    }

    public mutating func remove(_ alias: String) {
        entries[alias] = nil
    }

    /// Only a complete first word selects a dynamic action. Static aliases still match the whole untrimmed query.
    public func invocation(for query: String, currentURL: String?) -> QuickActionInvocation? {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first, case .javaScript(let script)? = entries[first.lowercased()] else { return nil }
        return QuickActionInvocation(alias: first.lowercased(), script: script, args: Array(words.dropFirst()),
                                     currentURL: currentURL?.isEmpty == false ? currentURL : nil)
    }

    public static func validURL(_ value: String) -> String? {
        let invalid = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard !value.unicodeScalars.contains(where: invalid.contains),
              let parts = URLComponents(string: value, encodingInvalidCharacters: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return value
    }
}
