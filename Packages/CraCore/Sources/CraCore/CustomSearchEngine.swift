import Foundation

/// A search engine added in Settings ▸ Profiles with one field: the address with `%s` where the words go, as
/// chrome://settings/searchEngines takes it. Cra makes its name and keyword from the address's host, and the card's
/// pencil changes them. Chromium keeps one list per profile; Cra keeps this one for the whole app (settings.json
/// `customSearchEngines`), so an engine added once is in every profile: its keyword takes Tab in the command bar as
/// Site Search does, and every profile's Search engine menu offers it.
public struct CustomSearchEngine: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// What the command bar takes Tab on, as a Chromium keyword: the host without `www.` until it is changed.
    public var keyword: String
    /// The address as it was typed, with `%s` where the words go.
    public var address: String

    public init(id: UUID = UUID(), name: String, keyword: String, address: String) {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.address = address
    }

    /// Why the field's text or the pencil's change isn't taken, in words the card shows under it.
    public enum Problem: Error, Equatable, Sendable {
        case noQuery
        case notAnAddress
        /// The list has that address already, under this name.
        case alreadyAdded(String)
        case noName
        case badKeyword
        /// Another engine has the keyword: its name.
        case keywordTaken(String)

        public var message: String {
            switch self {
            case .noQuery: return L10n.tr("Put %s where the search words go, as in https://example.com/search?q=%s")
            case .notAnAddress: return L10n.tr("Type a web address that starts with https:// or http://")
            case .alreadyAdded(let name): return L10n.tr("“\(name)” has this address already.")
            case .noName: return L10n.tr("Type a name.")
            case .badKeyword: return L10n.tr("Type a keyword with no spaces and no slashes.")
            case .keywordTaken(let name): return L10n.tr("“\(name)” uses this keyword already.")
            }
        }
    }

    /// The engine `text` makes: an address with `%s`, `https://` put before it when it has no scheme. `existing` is
    /// Cra's list and `others` a profile's own engines (Chromium's): the keyword gets a number when one of them has it.
    public static func parse(_ text: String, existing: [CustomSearchEngine], others: [ChromiumSearchEngine] = [])
        -> Result<CustomSearchEngine, Problem> {
        var address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.contains("://") { address = "https://" + address }
        guard let host = host(of: address) else { return .failure(.notAnAddress) }
        guard address.contains("%s") else { return .failure(.noQuery) }
        if let same = existing.first(where: { $0.address.lowercased() == address.lowercased() }) {
            return .failure(.alreadyAdded(same.name))
        }
        let taken = Set(existing.map { $0.keyword.lowercased() } + usableKeywords(others))
        var keyword = host
        var n = 2
        while taken.contains(keyword) {
            keyword = host + String(n)
            n += 1
        }
        return .success(CustomSearchEngine(name: name(forHost: host), keyword: keyword, address: address))
    }

    /// Whether the field's Add button is on: only once the text holds `%s`, as an address without it searches nothing.
    public static func canAdd(_ text: String) -> Bool { text.contains("%s") }

    /// The hint under the field while Add is off for a text typed without `%s`: why it is off. Nil for an empty field,
    /// which the row's caption explains, and once Add is on.
    public static func addHint(for text: String) -> String? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || canAdd(text) ? nil : Problem.noQuery.message
    }

    /// The host of an address with `%s` in it, lowercased and without `www.`; nil when it isn't an http or https address.
    static func host(of address: String) -> String? {
        guard !address.contains(where: \.isWhitespace), let url = URL(string: address.replacingOccurrences(of: "%s", with: "q")),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host.isEmpty ? nil : host
    }

    /// Arc's name for one of its Site Search sites ("GitHub" for github.com, "Wikipedia" for en.wikipedia.org), else
    /// the site's own label, capitalized: "Brave" for search.brave.com, "Bbc" for bbc.co.uk.
    static func name(forHost host: String) -> String {
        if let site = SiteSearch.all.first(where: { host == $0.host || host.hasSuffix("." + $0.host) }) { return site.name }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 2, !labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return host }
        var i = labels.count - 2
        if i > 0, secondLevel.contains(labels[i]) { i -= 1 }
        return labels[i].prefix(1).uppercased() + labels[i].dropFirst()
    }

    /// The labels that come before a country's own ending (bbc.co.uk, abc.net.au), so they don't name the site.
    private static let secondLevel: Set<String> = ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or"]

    /// The list with engine `id`'s name and keyword changed by the pencil, or why not. `others` as in `parse`.
    public static func editing(_ list: [CustomSearchEngine], id: UUID, name: String, keyword: String,
                               others: [ChromiumSearchEngine] = []) -> Result<[CustomSearchEngine], Problem> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = list.firstIndex(where: { $0.id == id }) else { return .success(list) }
        guard !name.isEmpty else { return .failure(.noName) }
        guard !keyword.isEmpty, !keyword.contains(where: { $0.isWhitespace || $0 == "/" }) else { return .failure(.badKeyword) }
        if let other = list.first(where: { $0.id != id && $0.keyword.lowercased() == keyword.lowercased() }) {
            return .failure(.keywordTaken(other.name))
        }
        if let other = others.first(where: { list[i].isSame(as: $0) == false && $0.isUsableKeyword
                                             && $0.keyword.lowercased() == keyword.lowercased() }) {
            return .failure(.keywordTaken(other.name))
        }
        var edited = list
        edited[i].name = name
        edited[i].keyword = keyword
        return .success(edited)
    }

    private static func usableKeywords(_ engines: [ChromiumSearchEngine]) -> [String] {
        engines.filter(\.isUsableKeyword).map { $0.keyword.lowercased() }
    }

    /// The engine as Chromium holds it: `%s` becomes `{searchTerms}`, as the settings page writes it (braces already in
    /// the address are escaped, so they stay text), and its GUID is this engine's id. Picked as a profile's default,
    /// Chromium keeps that GUID on the row it makes, so the row is known to be this engine (`isSame`).
    public var chromium: ChromiumSearchEngine {
        let url = address.replacingOccurrences(of: "{", with: "%7B").replacingOccurrences(of: "}", with: "%7D")
            .replacingOccurrences(of: "%s", with: "{searchTerms}")
        return ChromiumSearchEngine(name: name, keyword: keyword, url: url, isActive: 1, syncGUID: id.uuidString.lowercased())
    }

    /// Whether `engine`, a row or a default read back from Chromium, is this engine.
    public func isSame(as engine: ChromiumSearchEngine) -> Bool {
        engine.syncGUID.lowercased() == id.uuidString.lowercased()
    }

    /// A profile's own engines with Cra's list after them, as the command bar and the menus take them. A row Chromium
    /// made for one of Cra's engines (the profile picked it as its default) goes, and Cra's engine, as it is now,
    /// stands in for it. An engine whose keyword the profile uses already for an engine of its own is left out, as
    /// Chromium's keyword wins.
    public static func joined(_ chromium: [ChromiumSearchEngine], _ custom: [CustomSearchEngine]) -> [ChromiumSearchEngine] {
        guard !custom.isEmpty else { return chromium }
        let kept = chromium.filter { row in !custom.contains { $0.isSame(as: row) } }
        let taken = Set(usableKeywords(kept))
        return kept + custom.filter { !taken.contains($0.keyword.lowercased()) }.map(\.chromium)
    }
}

extension AppSettings {
    /// Settings ▸ Profiles' field: adds the engine `text` makes to the list, or says why not (CustomSearchEngine.parse).
    @discardableResult
    public mutating func addSearchEngine(_ text: String, others: [ChromiumSearchEngine] = []) -> Result<CustomSearchEngine, CustomSearchEngine.Problem> {
        let parsed = CustomSearchEngine.parse(text, existing: customSearchEngines, others: others)
        if case .success(let engine) = parsed { customSearchEngines.append(engine) }
        return parsed
    }

    /// The pencil: engine `id`'s new name and keyword, or why not (CustomSearchEngine.editing).
    @discardableResult
    public mutating func editSearchEngine(_ id: UUID, name: String, keyword: String,
                                          others: [ChromiumSearchEngine] = []) -> CustomSearchEngine.Problem? {
        switch CustomSearchEngine.editing(customSearchEngines, id: id, name: name, keyword: keyword, others: others) {
        case .success(let list):
            customSearchEngines = list
            return nil
        case .failure(let problem):
            return problem
        }
    }

    public mutating func removeSearchEngine(_ id: UUID) {
        customSearchEngines.removeAll { $0.id == id }
    }

    /// Site shortcuts' pencil: the address `text` makes for the built-in site at `host`, or why not. The site's own
    /// address is no change.
    @discardableResult
    public mutating func setSiteSearchAddress(_ text: String, forHost host: String) -> CustomSearchEngine.Problem? {
        switch CustomSearchEngine.parse(text, existing: []) {
        case .success(let engine):
            let isDefault = SiteSearch.all.contains { $0.host == host && $0.url == engine.address }
            siteSearchAddresses[host] = isDefault ? nil : engine.address
            return nil
        case .failure(let problem):
            return problem
        }
    }
}
