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

    /// Whether a tab's title has come in: a page still loading shows its address, or nothing.
    public static func hasTitle(_ tab: Tab) -> Bool {
        let t = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != tab.url, !t.hasPrefix("http://"), !t.hasPrefix("https://") else { return false }
        return t != (URL(string: tab.url)?.host ?? tab.url)
    }

    /// Whether to ask the model for the group's name now: the switch on, the model able to run, the folder still a link
    /// group under the name Cra gave it, and at least two of its tabs with their titles in (a group is made from a page
    /// and a link that's still loading; it's asked again once the link's title comes).
    public static func asks(enabled: Bool, modelAvailable: Bool, isLinkGroup: Bool, title: String?, tabs: [Tab]) -> Bool {
        enabled && modelAvailable && isLinkGroup && isDefaultName(title) && tabs.filter(hasTitle).count >= 2
    }

    /// The name, once the model answers, goes on the folder only if nothing changed it meanwhile: still a link group,
    /// still called what it was when Cra asked.
    public static func canApply(enabled: Bool, isLinkGroup: Bool, title: String?, askedTitle: String) -> Bool {
        enabled && isLinkGroup && title == askedTitle && isDefaultName(title)
    }

    public static func instructions(language: String) -> String {
        """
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
