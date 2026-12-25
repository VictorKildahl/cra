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
/// (`SidebarItem.groupMaker`). Cra keeps the engine's group id in memory only (`Link`). A tab the extension takes out of
/// its group goes out of the sidebar group, right after it, as Chrome puts an ungrouped tab next to its group.
///
/// On an engine that takes edits (`Link.shared`), what the person changes in the sidebar goes to the engine, so the
/// extension hears of it (`look`, #2622): the name, the color, a tab in or out. The last change wins, the person's or the
/// extension's, as in Chrome. On an older engine nothing goes back, and a later change from the engine does not undo the
/// person's: a renamed group keeps its name, a recolored one its color, and a tab dragged out is not put back.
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
        /// What the engine and the sidebar last agreed on; nil while the engine takes no edits, so nothing is sent.
        public var shared: Shared?

        public init(group: UUID, tabs: [UUID], placed: Set<UUID>, title: String?, color: GroupColor?) {
            self.group = group; self.tabs = tabs; self.placed = placed; self.title = title; self.color = color
        }
    }

    /// The state `look` compares the sidebar with: the engine's own title and color, which Cra may show in another way
    /// ("Group 1" for an untitled group, the person's custom color), and the tabs the sidebar group held.
    public struct Shared: Equatable, Sendable {
        public var title: String
        /// `tab_groups::TabGroupColorId`, as in `Event`.
        public var color: Int
        /// The tabs in the sidebar group at the last look, asleep or not, and those an engine event put there since.
        public var held: Set<UUID>
        /// Tabs of `held` that join the engine's group once they have a page: put in the group without one, or in the
        /// engine's group when their page closed.
        public var waiting: Set<UUID> = []
        /// Tabs of `held` whose page the engine did not take (an Easel, a page on Safari's engine): their next page may be
        /// one it takes.
        public var refused: Set<UUID> = []
        /// The color the group drew at the last look, as `color`. A group with no color of its own sends it as it changes.
        public var drawn: Int?

        public init(title: String, color: Int, held: Set<UUID>) {
            self.title = title; self.color = color; self.held = held
        }
    }

    /// What the person changed in the sidebar, for the engine's group.
    public struct Edit: Equatable, Sendable {
        /// The new title, "" for none, or nil.
        public var title: String?
        /// The new `tab_groups::TabGroupColorId`, or nil.
        public var color: Int?
        /// Tabs that joined, in sidebar order.
        public var add: [UUID]
        /// Tabs that left.
        public var remove: [UUID]

        public init(title: String? = nil, color: Int? = nil, add: [UUID] = [], remove: [UUID] = []) {
            self.title = title; self.color = color; self.add = add; self.remove = remove
        }

        public var isEmpty: Bool { self == Edit() }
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
        // On an engine that takes edits, only what the engine itself changed: it also tells of the person's own change, and
        // of a tab in a group whose name or color Cra shows in another way.
        let retitled = link.shared.map { event.title != $0.title } ?? (event.title != link.title)
        let recolored = link.shared.map { event.color != $0.color } ?? (event.groupColor != link.color)
        if !event.title.isEmpty, retitled, group.title == link.title {
            update.rename = event.title
            after.title = event.title
        }
        if recolored, group.groupColor == link.color {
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
        if var shared = link.shared {
            shared.title = event.title
            shared.color = event.color
            shared.held = shared.held.subtracting(update.moveOut).union(update.moveIn)
            // One the extension took in itself is its to take out again.
            shared.refused.subtract(event.tabs)
            after.shared = shared
        }
        update.link = after
        return update
    }

    // MARK: The person's changes, to the engine

    /// `link` of a group just made for `event`, on an engine that takes edits: the engine's state is the start, so the
    /// first look sends nothing, also about a tab of the engine's group that did not join (a pinned one, another space's).
    public static func shared(_ link: Link, event: Event) -> Link {
        var link = link
        link.shared = Shared(title: event.title, color: event.color, held: link.placed)
        return link
    }

    /// What the sidebar group of `link` says that the engine was not told, and the link once the engine took it. Only a
    /// tab that joined or left the sidebar group since the last look counts: a tab the engine's group holds and the
    /// sidebar group never did stays in the engine's, and one the extension took out is not put back.
    ///
    /// `hasPage` says whether a tab has a page in the engine now. One put in the group without (not loaded yet, or its page
    /// closed) joins once it has one, and there is nothing to take out of one. A tab that is gone from the sidebar closes its
    /// page, which leaves by itself. `linked` holds every group shown for the engine: a tab counts for the nearest one
    /// around it, at any depth. With cards off nothing is sent, then or later: the sidebar as it is becomes the start again.
    public static func look(_ link: Link, linked: Set<UUID>, cards: Bool, item: (UUID) -> SidebarItem?,
                            hasPage: (UUID) -> Bool) -> (edit: Edit?, link: Link) {
        guard var shared = link.shared else { return (nil, link) }
        let last = shared.held
        let group = item(link.group).flatMap { $0.isFolder ? $0 : nil }
        let held = group.map { tabs(in: $0, linked: linked, item: item) } ?? []
        shared.held = Set(held)
        var after = link
        var edit = Edit()
        if let group {
            let title = group.title ?? "", own = group.groupColor
            if cards, group.title != link.title, title != shared.title {
                edit.title = title
                shared.title = title
            }
            // A group with no color of its own draws the one around it, which can change with none of its own changing.
            let color = GroupColor.Chromium(nearest: GroupColor.drawn(group.id, cards: true, item: item)).rawValue
            if cards, own != link.color || (own == nil && color != shared.drawn), color != shared.color {
                edit.color = color
                shared.color = color
            }
            shared.drawn = color
            after.title = group.title
            after.color = own
        }
        let joining = held.filter { shared.waiting.contains($0) || (cards && !last.contains($0)) }
        shared.waiting = Set(joining.filter { !hasPage($0) })
        shared.refused.formIntersection(shared.held)
        if cards {
            edit.add = joining.filter { hasPage($0) && !link.tabs.contains($0) }
            edit.remove = link.tabs.filter { last.contains($0) && !shared.held.contains($0) && item($0) != nil }
            after.tabs = link.tabs.filter { !edit.remove.contains($0) } + edit.add
            after.placed = link.placed.union(edit.add).subtracting(edit.remove)
        }
        after.shared = shared
        return (edit.isEmpty ? nil : edit, after)
    }

    /// `link` with the sidebar as it is now as the start again, after a change that is not the person's here: what sync
    /// brought from another Mac (`SidebarStore.replace(document:)`), whose place for a tab can win over this Mac's.
    public static func restarted(_ link: Link, linked: Set<UUID>, item: (UUID) -> SidebarItem?, hasPage: (UUID) -> Bool) -> Link {
        look(link, linked: linked, cards: false, item: item, hasPage: hasPage).link
    }

    /// The tabs that count for the sidebar group of `link` now.
    public static func inside(_ link: Link, linked: Set<UUID>, item: (UUID) -> SidebarItem?) -> Set<UUID> {
        Set(item(link.group).map { tabs(in: $0, linked: linked, item: item) } ?? [])
    }

    /// `link` after an engine event for another group. A tab that counts for this one now and did not `before` came here
    /// with that event (taken out of a group inside this one, or that group closed): the extension's doing, not the
    /// person's, so it is held and does not join.
    public static func landed(_ link: Link, before: Set<UUID>, linked: Set<UUID>, item: (UUID) -> SidebarItem?) -> Link {
        guard var shared = link.shared else { return link }
        shared.held.formUnion(inside(link, linked: linked, item: item).subtracting(before))
        var link = link
        link.shared = shared
        return link
    }

    /// What Cra keeps after it sent `edit`: `before` and `after` are the link at the look and what the look made of it, and
    /// `tabs` the engine's answer, the group's tabs now. A tab the engine did not take (an Easel, a page on Safari's engine
    /// or in a window an extension opened) stays in the sidebar group only, until its next page (`pageClosed`). Nil: the
    /// engine doesn't know the group, and gets no more edits to it.
    public static func answered(_ edit: Edit, before: Link, after: Link, tabs: [UUID]?) -> Link {
        guard let tabs else {
            var link = before
            link.shared = nil
            return link
        }
        var link = after
        let refused = Set(edit.add).subtracting(tabs)
        link.tabs.removeAll { refused.contains($0) }
        link.shared?.refused.formUnion(refused)
        return link
    }

    /// `tab` lost its page in Cra (a window closes the slept pages past its budget), so it left the engine's group and stays
    /// in the sidebar's. Its next page joins again, also when it comes before the engine tells that the last one left. So does
    /// the next page of a tab whose last one the engine did not take: a web address typed in an Easel, or a page back from
    /// Safari's engine. A tab that was not in the engine's group for another reason (the extension took it out, or it came
    /// with cards off) does not join by that.
    public static func pageClosed(_ tab: UUID, link: Link) -> Link {
        guard let shared = link.shared, link.tabs.contains(tab) || shared.refused.contains(tab) else { return link }
        var link = link
        link.shared?.waiting.insert(tab)
        link.shared?.refused.remove(tab)
        link.tabs.removeAll { $0 == tab }
        return link
    }

    /// The tabs under `group` in sidebar order, through its splits and the groups in it but not those in `linked`.
    static func tabs(in group: SidebarItem, linked: Set<UUID>, item: (UUID) -> SidebarItem?) -> [UUID] {
        var out: [UUID] = []
        func walk(_ around: SidebarItem, depth: Int) {
            guard depth < 64 else { return }
            for child in around.children.compactMap(item) {
                if child.isTab { out.append(child.id) } else if !linked.contains(child.id) { walk(child, depth: depth + 1) }
            }
        }
        walk(group, depth: 0)
        return out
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
