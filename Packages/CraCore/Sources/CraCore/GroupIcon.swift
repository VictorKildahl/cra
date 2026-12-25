import Foundation

/// The icon a group shows on Open folders on cards (`TabGroupCards`), after Dia 1.58: a site's logo or an icon the person
/// picked, not Arc's folder glyph, in Today as in Pinned. A live folder keeps its glyph with its service's mark, full or
/// empty, so its icon still shows where it fills from. A Tidy Tabs header keeps the folder glyph #1093 gives it on
/// cards, and its menu has no Change Icon…. With cards off every group keeps Arc's look. With Site icons on folders off
/// (`AppSettings.siteIconsOnFolders`) cards keep Arc's folder too, save a group's own icon picked in Change Icon….
public enum GroupIcon: Equatable, Sendable {
    /// Arc's folder glyph, with the symbol picked for it or a live folder's mark, or no icon where Arc's row has none:
    /// the row draws what it draws without this rule.
    case folder
    /// The icon picked in the group's Change Icon… (`SidebarItem.groupIconKey`): a favicon cache key, as a tab's
    /// `customIconKey` is.
    case picked(String)
    /// The icon of the extension with this id, which made the group (`SidebarItem.groupMaker`).
    case maker(String)
    /// The icon of `tab` as its own row shows it (`TabData.iconKey`), nil while the tab has none.
    case tab(UUID, key: String?)
    /// The easel `tab`, with no icon picked for it: its row shows Easel's glyph, not a picture (Arc's EaselCellView).
    case easel(UUID)
    /// A group with no tab in it and nothing picked, as New Group leaves one: an empty slot, not a folder.
    case empty

    /// What `group` shows, first match wins:
    /// 0. Arc's folder, when it was picked in Change Icon… (`groupShowsFolder`, #1426): the logo below is only the icon a
    ///    group starts with.
    /// 1. The icon saved on the group, `groupIconKey`. An emoji picked for the group by any means is saved there, so it
    ///    shows by this rule and a later pick replaces it.
    /// 2. The icon of the extension that made it with chrome.tabs.group, as Claude in Chrome does, while `makerIcon` says
    ///    that extension's icon can be drawn: once the extension is removed the group goes on to rule 3. It is no site's
    ///    icon, so it shows with `siteIcons` off too, unless a folder symbol was picked, which shows there.
    /// 3. Its first tab, in sidebar order, the first in a split or in a group inside it too. A ⌘-click group shows its
    ///    first tab too: the tab clicked from when a Today tab started it, its first link when a pinned tab or a favorite
    ///    did. That pinned tab or favorite is not in the group, so its logo would name none of the group's pages, and
    ///    Dia 1.61.0 shows no site's logo on such a group either.
    /// With `siteIcons` off (Site icons on folders) rule 3 gives Arc's folder, as an empty group does.
    /// A tab shows as its own row does: an easel with no icon picked shows Easel's glyph. Only a folder or a ⌘-click
    /// group in Today or in Pinned, at any depth, and only on cards; anything else is `.folder`. Change Icon… on a group
    /// that shows one of these opens a tab's Emoji | Icon picker, whose pick is the group's icon.
    public static func shown(_ group: SidebarItem, item: (UUID) -> SidebarItem?, cards: Bool,
                             siteIcons: Bool = true, makerIcon: (String) -> Bool = { _ in false }) -> GroupIcon {
        group.groupShowsFolder == true ? .folder : logo(group, item: item, cards: cards, siteIcons: siteIcons, makerIcon: makerIcon)
    }

    /// Whether Change Icon… on `group` opens a tab's Emoji | Icon picker (with its Folder choice), not Arc's folder
    /// symbols: a group that shows a logo or a picked icon, or would but has Arc's folder picked instead (#1426), so the
    /// folder picked can be changed back. With `siteIcons` off only a group with an icon picked or its extension's icon opens
    /// it, so its Remove gives Arc's folder or that icon back; any other opens Arc's folder symbols, as with cards off.
    public static func picksLikeATab(_ group: SidebarItem, item: (UUID) -> SidebarItem?, cards: Bool,
                                     siteIcons: Bool = true, makerIcon: (String) -> Bool = { _ in false }) -> Bool {
        logo(group, item: item, cards: cards, siteIcons: siteIcons, makerIcon: makerIcon) != .folder
    }

    /// A pick in a group's Change Icon… on cards (#1426).
    public enum Choice: Equatable, Sendable {
        /// The picker's Remove: the icon the group starts with again, its extension's or its first tab's logo (rules 2 and
        /// 3 of `shown`).
        case logo
        /// Arc's folder glyph, the folder that opens and closes.
        case folder
        /// An emoji, a symbol or a picture, saved under this favicon cache key.
        case picked(String)
    }

    /// `choice` saved on `group`: at most one of `groupIconKey` and `groupShowsFolder` is set after it. Returns the
    /// picked icon's key it threw away, for the favicon cache to delete, nil for none.
    @discardableResult
    public static func choose(_ choice: Choice, on group: inout SidebarItem) -> String? {
        let old = group.groupIconKey
        switch choice {
        case .logo: group.groupIconKey = nil; group.groupShowsFolder = nil
        case .folder: group.groupIconKey = nil; group.groupShowsFolder = true
        case .picked(let key): group.groupIconKey = key; group.groupShowsFolder = nil
        }
        return old == group.groupIconKey ? nil : old
    }

    /// What `group` shows without the folder picked: rules 1 to 3 of `shown`.
    static func logo(_ group: SidebarItem, item: (UUID) -> SidebarItem?, cards: Bool, siteIcons: Bool,
                     makerIcon: (String) -> Bool = { _ in false }) -> GroupIcon {
        guard cards, group.isFolder, !group.isLiveFolder, !group.isTabGroup else { return .folder }
        switch section(of: group, item: item) {
        case .today?, .pinned?: break
        case .favorites?, nil: return .folder
        }
        if let key = group.groupIconKey { return .picked(key) }
        if let maker = group.groupMaker, siteIcons || group.folderIconPick == nil, makerIcon(maker) { return .maker(maker) }
        guard siteIcons else { return .folder }
        guard let first = firstTab(in: group, item: item), let t = first.tab else { return .empty }
        return row(first.id, t)
    }

    /// The icon of the group's row in the command bar's Show in Sidebar: the picture under `key` while it is on hand,
    /// else `symbol`, which is what the sidebar draws then. The globe of a tab's icon not on hand, Easel's glyph, an empty
    /// group's dashed square, the puzzle piece of an extension's row, and Arc's folder only where the sidebar draws one.
    public var commandBar: (key: String?, symbol: String) {
        switch self {
        case .folder: (nil, "folder")
        case .picked(let key): (key, "globe")
        case .maker(let id): (ExtensionCommand.iconKey(id), "puzzlepiece.extension")
        case .tab(_, let key): (key, "globe")
        case .easel: (nil, "pencil.and.scribble")
        case .empty: (nil, "square.dashed")
        }
    }

    /// The icon the row of the tab `id` shows.
    public static func row(_ id: UUID, _ t: TabData) -> GroupIcon {
        Easel.id(fromURL: t.url) != nil && t.customIconKey == nil ? .easel(id) : .tab(id, key: t.iconKey)
    }

    /// The list `group` sits in, loose or in a group there: its space's Today, Pinned or Favorites, nil for none. The walk
    /// up stops after 64 steps, the bound each walk of the sidebar has against a parent cycle in a damaged file.
    static func section(of group: SidebarItem, item: (UUID) -> SidebarItem?) -> ContainerKind? {
        var around: SidebarItem? = group.parentID.flatMap(item)
        for _ in 0..<64 {
            guard let a = around else { return nil }
            if let section = a.container { return section }
            around = a.parentID.flatMap(item)
        }
        return nil
    }

    /// The first tab under `group`, depth first through its splits and the groups inside it, as the store lists a
    /// group's tabs.
    static func firstTab(in group: SidebarItem, item: (UUID) -> SidebarItem?) -> SidebarItem? {
        func walk(_ it: SidebarItem, depth: Int) -> SidebarItem? {
            guard depth < 64 else { return nil }
            for id in it.children {
                guard let c = item(id) else { continue }
                if c.isTab { return c }
                if c.isFolder || c.isSplit, let t = walk(c, depth: depth + 1) { return t }
            }
            return nil
        }
        return walk(group, depth: 0)
    }
}
