import Foundation

/// A tab group an extension makes in the engine with `chrome.tabs.group` (Claude in Chrome's, while it works), as a
/// group in the sidebar on Open folders on cards (`TabGroupCards`), as Chrome shows one in its tab strip. With cards
/// off the sidebar shows none, as before.
///
/// The engine holds every page of a profile in one hidden Browser, so one engine group can hold tabs of two spaces. The
/// group shows in the space of its first tab, in that tab's place in Today, and holds the group's tabs that are in that
/// space's Today, loose or in a group there. A pinned tab, a favorite, a pane of a split and a tab in a live folder stay
/// where they are: the move would unpin the tab, take it off the favorites, break the split or take it from its
/// service. A tab in a Tidy Tabs group joins, and the group goes in the Tidy Tabs group's place, as a Tidy Tabs group
/// holds no group.
///
/// The name and the color are the extension's, the color as Dia shows it (`GroupColor(_:)`); an untitled group is
/// named "Group N", as New Group with Tab names one. The extension's id stays with the group, for its icon
/// (`SidebarItem.groupMaker`). Cra keeps the engine's group id in memory only (`Link`) and sends
/// nothing back to the engine: a rename, a color or a tab the person drags in or out shows in Cra's sidebar only, and
/// the extension keeps its own group. So a later change from the engine does not undo the person's: a renamed group
/// keeps its name, a recolored one its color, and a tab dragged out is not put back. A tab the extension takes out of
/// its group goes out of the sidebar group, right after it, as Chrome puts an ungrouped tab next to its group.
public enum EngineTabGroup {
    /// The engine's group after a change, as the bridge sends it (`CraEngineRuntime.setExtensionTabGroupHandler:`): its
    /// title, its color (`tab_groups::TabGroupColorId`) and its tabs in the engine's order, as Cra's tab ids. No tabs:
    /// the group closed.
    public struct Event: Equatable, Sendable {
        public var title: String
        public var color: Int
        public var tabs: [UUID]
        /// The id of the extension that made the group; nil on an engine that doesn't say.
        public var maker: String?

        public init(title: String, color: Int, tabs: [UUID], maker: String? = nil) {
            self.title = title; self.color = color; self.tabs = tabs; self.maker = maker
        }

        /// The color as Dia shows it; neutral for a color a newer engine adds.
        public var groupColor: GroupColor { GroupColor.Chromium(rawValue: color).map(GroupColor.init) ?? .neutral }
    }

    /// What Cra keeps of an engine group it shows, in memory only, by the engine's group id.
    public struct Link: Equatable, Sendable {
        /// The sidebar group.
        public var group: UUID
        /// The engine group's tabs at its last change.
        public var tabs: [UUID]
        /// Every tab Cra put in the sidebar group for the engine: one the person moved out since is not put back.
        public var placed: Set<UUID>
        /// The name and the color (as saved) Cra gave the group last: a group whose own differ was changed by the person.
        public var title: String?
        public var color: GroupColor?

        public init(group: UUID, tabs: [UUID], placed: Set<UUID>, title: String?, color: GroupColor?) {
            self.group = group; self.tabs = tabs; self.placed = placed; self.title = title; self.color = color
        }
    }

    /// A sidebar group for an engine group Cra does not show yet: named `name` in `color`, at `index` among `parent`'s
    /// children, holding `tabs` in the engine's order, and saved as made by the extension `maker` (`GroupIcon`).
    public struct Make: Equatable, Sendable {
        public var parent: UUID
        public var index: Int
        public var name: String
        public var color: GroupColor
        public var tabs: [UUID]
        public var maker: String?

        public init(parent: UUID, index: Int, name: String, color: GroupColor, tabs: [UUID], maker: String? = nil) {
            self.parent = parent; self.index = index; self.name = name; self.color = color; self.tabs = tabs; self.maker = maker
        }

        /// What Cra keeps of `event`'s group once it made `group` for it.
        public func link(group: UUID, event: Event) -> Link {
            Link(group: group, tabs: event.tabs, placed: Set(tabs), title: name, color: color)
        }
    }

    /// What an engine change does to the sidebar group Cra shows for it.
    public struct Update: Equatable, Sendable {
        /// The extension's new name, or nil.
        public var rename: String?
        /// The extension's new color, or nil.
        public var recolor: GroupColor?
        /// Tabs to the group's end, in this order.
        public var moveIn: [UUID] = []
        /// Tabs out of the group, right after it, in this order.
        public var moveOut: [UUID] = []
        /// The group goes, and what it still holds stays loose in its place, as Separate Tabs leaves it.
        public var separate = false
        /// What Cra keeps after the change; nil once the engine's group closed.
        public var link: Link?

        public init(rename: String? = nil, recolor: GroupColor? = nil, moveIn: [UUID] = [], moveOut: [UUID] = [],
                    separate: Bool = false, link: Link?) {
            self.rename = rename; self.recolor = recolor; self.moveIn = moveIn; self.moveOut = moveOut
            self.separate = separate; self.link = link
        }
    }

    /// The sidebar group for `event`'s engine group, which Cra does not show yet. `takesGroups` says whether a space
    /// shows groups from extensions (not an incognito or a Blank Window space, where New Group with Tab makes none), and
    /// `folderTitles` the folder names a space has. Nil with cards off, for a closed group, and for a group with no
    /// tab that joins.
    public static func make(_ event: Event, cards: Bool, item: (UUID) -> SidebarItem?, takesGroups: (UUID) -> Bool,
                            folderTitles: (UUID) -> Set<String>) -> Make? {
        guard cards else { return nil }
        for first in event.tabs {
            guard let today = today(of: first, item: item), let space = today.container?.spaceID, takesGroups(space),
                  let tab = item(first), let (parent, index) = place(of: tab, item: item) else { continue }
            var tabs: [UUID] = []
            for t in event.tabs where !tabs.contains(t) && Self.today(of: t, item: item)?.id == today.id { tabs.append(t) }
            let name = event.title.isEmpty ? LinkGroupFolder.name(taken: folderTitles(space)) : event.title
            return Make(parent: parent, index: index, name: name, color: event.groupColor, tabs: tabs, maker: event.maker)
        }
        return nil
    }

    /// What `event` does to the sidebar group `link` holds. `hasPage` says whether the engine still has a tab's page:
    /// a tab that left the engine's group with its page open was taken out by the extension, and one without lost its
    /// page in Cra (tab sleep closes a hidden page while its tab stays), which leaves its group.
    ///
    /// When the engine's group closes, the sidebar group goes and what it still holds stays loose in its place, as
    /// chrome.tabs.ungroup of every tab leaves them in Chrome. It stays, as the person's group, while it holds something
    /// and no tab in it was taken out by the extension: its tabs' pages closed in Cra, or the person put the rest there.
    /// A group the person removed (Close, Separate Tabs) is not made again: Cra waits for the engine's to close.
    public static func update(_ event: Event, link: Link, cards: Bool, item: (UUID) -> SidebarItem?,
                              hasPage: (UUID) -> Bool) -> Update {
        let closed = event.tabs.isEmpty
        guard cards, let group = item(link.group), group.isFolder else { return Update(link: closed ? nil : link) }
        if closed {
            let ungrouped = link.tabs.contains { hasPage($0) && item($0)?.parentID == link.group }
            return Update(separate: ungrouped || group.children.isEmpty, link: nil)
        }
        var update = Update(link: link)
        var after = link
        if !event.title.isEmpty, event.title != link.title, group.title == link.title {
            update.rename = event.title
            after.title = event.title
        }
        if event.groupColor != link.color, group.groupColor == link.color {
            update.recolor = event.groupColor
            after.color = event.groupColor
        }
        let now = Set(event.tabs)
        for t in link.tabs where !now.contains(t) && hasPage(t) {
            after.placed.remove(t)
            if item(t)?.parentID == link.group { update.moveOut.append(t) }
        }
        let space = section(of: group, item: item)?.spaceID
        for t in event.tabs where !after.placed.contains(t) {
            guard let today = today(of: t, item: item), today.container?.spaceID == space else { continue }
            after.placed.insert(t)
            if item(t)?.parentID != link.group { update.moveIn.append(t) }
        }
        after.tabs = event.tabs
        update.link = after
        return update
    }

    /// The Today `tab` joins a group from: its space's, while it is loose there or in a group there. None for a pinned
    /// tab, a favorite, a pane of a split and a tab in a live folder.
    static func today(of tab: UUID, item: (UUID) -> SidebarItem?) -> SidebarItem? {
        guard let t = item(tab), t.isTab else { return nil }
        var around = t.parentID.flatMap(item)
        for _ in 0..<64 {
            guard let a = around, !a.isSplit, !a.isLiveFolder else { return nil }
            if let section = a.container {
                if case .today = section { return a }
                return nil
            }
            around = a.parentID.flatMap(item)
        }
        return nil
    }

    /// Where a new group goes for `tab`: the tab's place, or, as a Tidy Tabs group holds no group, the Tidy Tabs
    /// group's place.
    static func place(of tab: SidebarItem, item: (UUID) -> SidebarItem?) -> (parent: UUID, index: Int)? {
        var child = tab
        for _ in 0..<64 {
            guard let id = child.parentID, let parent = item(id), let index = parent.children.firstIndex(of: child.id) else { return nil }
            if !parent.isTabGroup { return (id, index) }
            child = parent
        }
        return nil
    }

    /// The section `group` is in, Today, Pinned or Favorites, which names its space.
    static func section(of group: SidebarItem, item: (UUID) -> SidebarItem?) -> ContainerKind? {
        var around: SidebarItem? = group
        for _ in 0..<64 {
            guard let a = around else { return nil }
            if let section = a.container { return section }
            around = a.parentID.flatMap(item)
        }
        return nil
    }
}
