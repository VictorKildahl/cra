import Foundation

/// Settings ▸ Max ▸ "Add emoji to new tab groups", Cra's own (Dia's cloud AI picks a group's emoji; Cra asks only the Mac's
/// Apple Intelligence), off by default. While Open folders on cards is on, a group in Today gets one emoji, once: when it
/// first holds tabs from two or more sites. The model picks it from the group's tab titles and nothing else, and the app
/// saves it as the group's `groupIconKey`, so it shows by `GroupIcon`'s first rule and an icon the person picks replaces
/// it. Tabs that join or leave the group later do not change it. Asking the model and drawing the picture are the app's
/// (GroupEmojiService).
public enum GroupEmoji {
    /// At most this many titles go to the model, each cut to `titleLength` characters, well inside its context.
    public static let maximumTitles = 20
    public static let titleLength = 100
    public static let responseTokenLimit = 32

    /// The model's instructions. The titles come in the prompt, one line each, so a title cannot add an instruction.
    public static let instructions = """
    You pick one emoji for a group of tabs in a web browser. You get the titles of the tabs in the group, one per line. \
    Answer with the one emoji that best shows what the tabs have in common.
    """

    /// The group's sites: the host of each web page in it, "www." dropped, as the store lists a group's tabs, in a split
    /// or a group inside it too. A tab with no page, or an address that is not a web page, has no site.
    public static func sites(of group: SidebarItem, item: (UUID) -> SidebarItem?) -> Set<String> {
        Set(tabs(in: group, item: item).compactMap { t -> String? in
            guard let url = t.tab?.url, ["http", "https"].contains(URL(string: url)?.scheme?.lowercased()) else { return nil }
            let host = TidyTitles.host(url)
            return host.isEmpty ? nil : host
        })
    }

    /// What the model gets: the titles of the group's tabs in sidebar order, the name a person gave a tab first, each on
    /// one line. A tab with no page or no title yet gives none, so no address goes in.
    public static func titles(of group: SidebarItem, item: (UUID) -> SidebarItem?) -> [String] {
        let titles = tabs(in: group, item: item).compactMap { t -> String? in
            guard let tab = t.tab, !t.isEmptyTab else { return nil }
            let title = line(t.title.flatMap { $0.isEmpty ? nil : $0 } ?? tab.savedTitle)
            return title.isEmpty ? nil : TidyTitles.clip(title, titleLength, bytes: titleLength * 4)
        }
        return Array(titles.prefix(maximumTitles))
    }

    public static func prompt(titles: [String]) -> String {
        (["Tab titles:"] + titles.map { "- " + $0 }).joined(separator: "\n")
    }

    /// Whether `group` can take an emoji at all: a group in Today that shows an icon of its own on cards (`GroupIcon`), and
    /// not a ⌘-click group, which shows the tab clicked from. A live folder and a Tidy Tabs group keep their glyph, and a
    /// Tidy Tabs group's menu has no Change Icon… for a person to replace it. A folder in Pinned shows its first tab's logo
    /// on cards but is no new tab group, so it takes one only once it is let go in Today.
    public static func takes(_ group: SidebarItem, item: (UUID) -> SidebarItem?, cards: Bool) -> Bool {
        guard !group.isLinkGroup, GroupIcon.shown(group, item: item, cards: cards) != .folder,
              case .today? = GroupIcon.section(of: group, item: item) else { return false }
        return true
    }

    /// Whether Cra asks for the group's emoji: on cards, with the switch on and Apple Intelligence available, for a group
    /// that takes one (`takes`), has no icon, holds tabs from two or more sites, and was not asked about before.
    public static func asks(_ group: SidebarItem, item: (UUID) -> SidebarItem?, sites: Int, cards: Bool, enabled: Bool,
                            available: Bool, askedBefore: Bool) -> Bool {
        cards && enabled && available && !askedBefore && takes(group, item: item, cards: cards)
            && group.groupIconKey == nil && sites >= 2
    }

    /// The first emoji in the model's answer, a flag, a keycap or a joined sequence whole; nil for an answer with none.
    public static func emoji(in answer: String) -> String? {
        answer.first(where: isEmoji).map(String.init)
    }

    /// An emoji as shown: a picture by default, or a flag, a keycap or a joined sequence. A plain digit is not one.
    static func isEmoji(_ c: Character) -> Bool {
        guard let first = c.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation || (first.properties.isEmoji && c.unicodeScalars.count > 1)
    }

    /// What Cra keeps in memory between looks at the sidebar: the groups that take an emoji (`takes`) seen holding tabs
    /// from two or more sites, asked about or not, so each is asked about at most once, and only when it first holds
    /// them. The first look, after a launch or once cards, the switch and Apple Intelligence are all on again, only
    /// takes note: a group that already holds several sites then is not new. A group that does not take one is not
    /// noted, so a pinned folder let go in Today, or a ⌘-click group that becomes the person's, is new there.
    public struct Watch: Sendable {
        /// nil while the rule cannot act.
        private var seen: Set<UUID>?

        public init() {}

        /// The groups to ask about now.
        public mutating func groupsToAsk(_ groups: [SidebarItem], item: (UUID) -> SidebarItem?, cards: Bool, enabled: Bool,
                                         available: Bool) -> [UUID] {
            guard cards, enabled, available else { seen = nil; return [] }
            let first = seen == nil
            var seen = self.seen ?? []
            var ask: [UUID] = []
            for group in groups where !seen.contains(group.id) && GroupEmoji.takes(group, item: item, cards: cards) {
                let count = GroupEmoji.sites(of: group, item: item).count
                guard count >= 2 else { continue }
                if !first, GroupEmoji.asks(group, item: item, sites: count, cards: cards, enabled: enabled, available: available,
                                           askedBefore: false) {
                    ask.append(group.id)
                }
                seen.insert(group.id)
            }
            self.seen = seen
            return ask
        }
    }

    /// The tabs under `group`, depth first through its splits and the groups inside it, as the store lists a group's tabs.
    static func tabs(in group: SidebarItem, item: (UUID) -> SidebarItem?) -> [SidebarItem] {
        var out: [SidebarItem] = []
        func walk(_ it: SidebarItem, depth: Int) {
            guard depth < 64 else { return }
            for id in it.children {
                guard let c = item(id) else { continue }
                if c.isTab { out.append(c) } else if c.isFolder || c.isSplit { walk(c, depth: depth + 1) }
            }
        }
        walk(group, depth: 0)
        return out
    }

    /// A page's title on one line: control characters and line breaks become spaces, and runs of spaces one.
    static func line(_ title: String) -> String {
        let flat = String(String.UnicodeScalarView(title.unicodeScalars.map { scalar in
            scalar.properties.generalCategory == .control || CharacterSet.newlines.contains(scalar) ? " " : scalar
        }))
        return flat.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
