import Foundation

/// Max ▸ Tidy Group Names (Cra's own; Victor, 3 Dec 2026): a folder that ⌘-clicked links make (`LinkGroupFolder`, "Group 1")
/// gets a short name from its tabs, by the Mac's Apple Intelligence model, the way Tidy Tabs names a group. Nothing
/// leaves the Mac. Only a link group that still has the name Cra gave it is named: a folder someone renamed is a plain
/// folder already (`SidebarStore.rename`), and a name Max gave stays, so it never moves under the user. These are the
/// decisions; TidyGroupNamesService asks the model and writes the name.
public enum LinkGroupNames {
    /// One tab of the group as the model sees it.
    public struct Tab: Equatable, Sendable {
        public var title: String
        public var url: String
        public init(title: String, url: String) {
            self.title = title
            self.url = url
        }
    }

    /// The model reads at most this many tabs: a group's first ones say what it is about.
    public static let maximumTabs = 12
    static let maximumTitleLength = 80

    /// "Group N", the name `LinkGroupFolder.name(taken:)` gives a new link group.
    public static func isDefaultName(_ title: String?) -> Bool {
        guard let title, title.hasPrefix("Group ") else { return false }
        let n = title.dropFirst("Group ".count)
        return !n.isEmpty && n.first != "0" && n.allSatisfy(\.isASCII) && n.allSatisfy(\.isNumber)
    }

    /// The name a new link group gets before, or without, Apple Intelligence (#999, Victor 4 Dec 2026): the site its links
    /// came from, so a ⌘-click on YouTube makes "YouTube", not Dia's "Group 1". Arc's own name for a site when it has one
    /// (Site Search's list: `mail.google.com` is "Gmail"), otherwise the address as people read it without `www.`
    /// (`nytimes.com`, `bbc.co.uk`, Unicode for a Punycode host as IDNDisplay allows). nil, so the group stays "Group N",
    /// for a page that isn't a site: not http(s), no host, an IP address, a one-word host (`localhost`, a printer), or a
    /// name reserved for tests and examples (RFC 2606, 6761: .example, .test, .invalid, .localhost).
    public static func siteName(url: String?) -> String? {
        guard let url, let u = URL(string: url), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = u.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        if host.contains(":") || host.allSatisfy({ $0.isNumber || $0 == "." }) { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, !labels.contains(where: \.isEmpty),
              !["example", "test", "invalid", "localhost"].contains(labels[labels.count - 1]),
              !(labels.count >= 2 && labels[labels.count - 2] == "example" && ["com", "net", "org"].contains(labels[labels.count - 1]))
        else { return nil }
        if let known = SiteSearch.all.filter({ host == $0.host || host.hasSuffix("." + $0.host) })
            .max(by: { $0.host.count < $1.host.count }) { return known.name }
        // The registrable part: the last two labels, three under a country's second level (co.uk, com.au, ne.jp).
        let secondLevel: Set<String> = ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or", "go", "gob", "nic"]
        let keep = labels.count >= 3 && labels[labels.count - 1].count == 2 && secondLevel.contains(labels[labels.count - 2]) ? 3 : 2
        return TidyTabs.clip(IDNDisplay.host(labels.suffix(keep).joined(separator: ".")), TidyTabs.maximumNameLength)
    }

    /// A new link group's name: its source page's site (`siteName`), or Dia's "Group N" (`LinkGroupFolder.name`).
    public static func newGroupName(sourceURL: String?, otherwise groupN: String) -> String {
        siteName(url: sourceURL) ?? groupN
    }

    /// Whether `title` is still a name Cra gave the group, not one the person or Max gave: "Group N", or the site name of
    /// one of its pages (`siteNames`, the group's tabs' and its source's), so Max may still replace it.
    public static func isCraName(_ title: String?, siteNames: Set<String>) -> Bool {
        isDefaultName(title) || title.map(siteNames.contains) == true
    }

    /// The site names `isCraName` accepts for a group whose pages (its tabs and the pinned tab or favorite it came from)
    /// are at `urls`.
    public static func siteNames(urls: [String?]) -> Set<String> { Set(urls.compactMap { siteName(url: $0) }) }

    /// Whether a tab's title has come in: a page still loading shows its address, or nothing.
    public static func hasTitle(_ tab: Tab) -> Bool {
        let t = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != tab.url, !t.hasPrefix("http://"), !t.hasPrefix("https://") else { return false }
        return t != (URL(string: tab.url)?.host ?? tab.url)
    }

    /// Whether to ask the model for the group's name now: the switch on, the model able to run, the folder still a link
    /// group under a name Cra gave it ("Group N" or its site's, `isCraName`), and at least two of its tabs with their titles in (a group is made from a page
    /// and a link that's still loading; it's asked again once the link's title comes).
    public static func asks(enabled: Bool, modelAvailable: Bool, isLinkGroup: Bool, title: String?, tabs: [Tab],
                            siteNames: Set<String> = []) -> Bool {
        enabled && modelAvailable && isLinkGroup && isCraName(title, siteNames: siteNames) && tabs.filter(hasTitle).count >= 2
    }

    /// The name, once the model answers, goes on the folder only if nothing changed it meanwhile: still a link group,
    /// still called what it was when Cra asked.
    public static func canApply(enabled: Bool, isLinkGroup: Bool, title: String?, askedTitle: String,
                                siteNames: Set<String> = []) -> Bool {
        enabled && isLinkGroup && title == askedTitle && isCraName(title, siteNames: siteNames)
    }

    /// The language names are written in: the Mac's first one, in English for the model ("Danish").
    public static func language(preferred: [String] = Locale.preferredLanguages) -> String {
        preferred.first.flatMap { Locale(identifier: "en_US").localizedString(forLanguageCode: $0) } ?? "English"
    }

    public static func instructions(language: String) -> String {
        if language == "French" {
            return """
            Donne au dossier un nom court en français, même si les titres sont dans une autre langue. \
            Choisis un nom selon le sujet, la tâche ou le projet commun, pas selon le site. \
            Exemples : « Achat d’un grille-pain », « Voyage à Lisbonne », « Concurrence en Swift ». \
            Conserve les noms propres. Réponds uniquement avec le nom.
            """
        }
        return """
        You name a folder of browser tabs. The person opened these tabs one from another, so they share a topic, task, \
        trip or project. Give the folder a short name for what they share, in one to three words, like "Toaster Shopping", \
        "Lisbon Trip" or "Swift Concurrency". Name it by topic, not by website. Write the name in \(language).
        """
    }

    /// The tabs as the prompt lists them: their titles (clipped), with each one's site.
    public static func prompt(tabs: [Tab]) -> String {
        let lines = tabs.filter(hasTitle).prefix(maximumTabs).enumerated().map { i, tab in
            let host = URL(string: tab.url)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? ""
            let title = TidyTabs.clip(tab.title.trimmingCharacters(in: .whitespacesAndNewlines), maximumTitleLength)
            return host.isEmpty ? "\(i): \(title)" : "\(i): \(title) (\(host))"
        }
        return "Tabs:\n" + lines.joined(separator: "\n")
    }

    /// The model's answer as a folder name: one line, without quotes or trailing punctuation, at most Tidy Tabs' 32
    /// characters; nil when nothing is left, or when it is only another "Group N".
    public static func name(_ answer: String) -> String? {
        let line = answer.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let strip = CharacterSet.whitespaces.union(.punctuationCharacters).union(CharacterSet(charactersIn: "\"'“”‘’`*#"))
        let name = TidyTabs.clip(line.trimmingCharacters(in: strip), TidyTabs.maximumNameLength)
        guard !name.isEmpty, !isDefaultName(name) else { return nil }
        return name
    }
}
