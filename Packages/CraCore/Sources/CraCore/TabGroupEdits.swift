import Foundation

/// What a move does to a group on Open folders on cards (`TabGroupCards`), after Dia 1.58: Dia's groups live in Today,
/// so on cards a group a person moves there stays a group. With cards off, Arc's rules.
public enum TabGroupEdits {
    /// Whether a folder moved into Today unpacks, its tabs taking its place. Arc's rule: every folder but a Tidy Tabs
    /// group and a ⌘-click group, which live in Today. On cards a group in Today stays a group, as in Dia, also one
    /// moved into a group there.
    public static func unpacksIntoToday(_ folder: SidebarItem, cards: Bool) -> Bool {
        !cards && folder.isFolder && !folder.isTabGroup && !folder.isLinkGroup
    }

    /// What a menu row calls the container it makes or names: Arc's Folder, and on cards Group, as cards draw every folder
    /// as Dia draws a group (New Group, Move to Group ▸, Export into Group, Share Group…, and the command bar's Show in
    /// Sidebar and Pin to rows of a group).
    public static func containerName(cards: Bool) -> String { cards ? L10n.tr("Group") : L10n.tr("Folder") }

    /// The Share row of a folder's menu, which copies its crabrowser.app link (FolderShareLink, #357): Arc's Share
    /// Folder…, and on cards Share Group…, as New Group in the same menu says Group. Its question and its toast say the
    /// same word (`containerName`). Whole sentences: the word for a folder takes its article with it in French.
    public static func shareRow(cards: Bool) -> String {
        L10n.lookup(cards ? L10n.key("Share Group…") : L10n.key("Share Folder…"),
                    english: L10n.tr("Share \(containerName(cards: cards))…"))
    }

    /// A space's Export row, by the same words.
    public static func exportRow(cards: Bool, space: String) -> String {
        let old = L10n.tr("Export “\(space)” into \(containerName(cards: cards))")
        return cards ? L10n.tr("Export “\(space)” into Group", otherwise: old) : L10n.tr("Export “\(space)” into Folder", otherwise: old)
    }

    /// The commands only cards offer: Settings ▸ Shortcuts and the command bar list them, and their keys run them, while
    /// cards are on. New Group with Tab has no key of its own: Dia's ⌃⌘N is Arc's Blank Window in Cra, so a person gives it
    /// one in Settings. Neither has Close Group, a command Arc and Dia don't have. New Tab in Group (Dia's ⌥⌘T, which no
    /// other command of Cra's has) is offered with cards off too, so a new tab opens in the open tab's folder, a pinned one
    /// included, without ⌥⇧-clicking a link.
    public static let cardsActions: Set<String> = ["newGroupWithTab", "closeGroup"]

    /// Whether the command `id` is offered: every command but those of cards, and those while cards are on.
    public static func offers(action id: String, cards: Bool) -> Bool { cards || !cardsActions.contains(id) }

    /// Where New Group with Tab puts its group: named `name`, at `index` among `parent`'s children, the tab's place.
    public struct NewGroup: Equatable, Sendable {
        public var parent: UUID
        public var index: Int
        public var name: String

        public init(parent: UUID, index: Int, name: String) {
            self.parent = parent; self.index = index; self.name = name
        }
    }

    /// New Group with Tab on `tab`: a group in its place named "Group N", the lowest N no folder of the space has
    /// (`folderTitles`), as Dia names a new group. In Today or Pinned, loose or in a folder, which then holds the new group.
    /// A pane of a split gives the split's place, and the whole split goes into the group, as one row
    /// (`LinkGroupFolder.row(of:)`, #1338); the split's own id does the same. None for a favorite, or a tab or a split in a
    /// live folder or a Tidy Tabs group: a live folder fills itself, and a Tidy Tabs group holds only tabs and splits. The
    /// walk up to the tab's section stops after 64 steps, as each walk of the sidebar does.
    public static func newGroup(with tab: UUID, item: (UUID) -> SidebarItem?, folderTitles: Set<String>) -> NewGroup? {
        let row = LinkGroupFolder.row(of: tab, item: item)
        guard let t = item(row), t.isTab || t.isSplit, let parentID = t.parentID, let parent = item(parentID),
              !parent.isTabGroup, let index = parent.children.firstIndex(of: row) else { return nil }
        var around: SidebarItem? = parent
        for _ in 0..<64 {
            guard let a = around, !a.isLiveFolder else { return nil }
            if let section = a.container {
                if case .favorites = section { return nil }
                return NewGroup(parent: parentID, index: index, name: LinkGroupFolder.name(taken: folderTitles))
            }
            around = a.parentID.flatMap(item)
        }
        return nil
    }

    /// The groups Move to Group ▸ lists for a tab of the space whose sections are `sections` (its Pinned, then its Today):
    /// every folder, in sidebar order with a nested one after the group around it, Tidy Tabs and ⌘-click groups too. A
    /// live folder fills itself from its service, so it and what it holds are left out. The walk stops 64 levels down, as
    /// each walk of the sidebar does.
    public static func moveTargets(in sections: [UUID], item: (UUID) -> SidebarItem?) -> [UUID] {
        var out: [UUID] = []
        func walk(_ id: UUID, depth: Int) {
            guard depth < 64, let it = item(id) else { return }
            for c in it.children {
                guard let child = item(c), child.isFolder, !child.isLiveFolder else { continue }
                out.append(c)
                walk(c, depth: depth + 1)
            }
        }
        for s in sections { walk(s, depth: 0) }
        return out
    }

    /// The last row of a group's menu, which archives its tabs and removes it. On cards a group below the line has Close,
    /// as its ✕ does, and a pinned group, which shows no ✕, has Delete (Dia). Arc's folder menu says what the row does to
    /// the tabs.
    public static func removeRow(belowLine: Bool, cards: Bool) -> String {
        cards ? (belowLine ? L10n.tr("Close") : L10n.tr("Delete")) : L10n.tr("Delete Folder (archives tabs)")
    }

    /// Whether removing a group writes the record a header's ✕ writes (#1207), so one ⇧⌘T or ⌘Z brings back the whole
    /// group with its tabs, as Dia brings back a closed group, and not Delete Folder's, which brings back the folder first
    /// and then one tab per press, as Arc 1.176.1 does (`ReopenClosedGroup.Record.foldersFirst`). On cards a group below
    /// the line closes so, by its ✕, by Close in its menu and by ⌘W on its last tab (`goneWithCommandW`). A pinned group's
    /// Delete, and Arc's Delete Folder with cards off, keep Delete Folder's record.
    public static func closesWhole(belowLine: Bool, cards: Bool) -> Bool { cards && belowLine }

    /// The groups under `today` that go when an archive of Today's rows takes `archived`: the automatic archive, Clear,
    /// and Archive Tabs Below, Above and Others. Each group whose every tab it takes, a group inside another too, inner
    /// ones first. On cards a group a person made stays until the person removes it, but these archives are there to
    /// clear Today, and an emptied group would stay, so a tab brought back from the Archive would come back into nothing:
    /// it comes back loose at the top of Today. A group that had no tab before the pass is the person's to remove, and
    /// stays, unless it sits inside a group that goes. A tab closed on its own is no such archive, and leaves its group.
    /// The walk stops 64 levels down, as each walk of the sidebar does.
    public static func goneWithArchive(_ archived: Set<UUID>, today: UUID, item: (UUID) -> SidebarItem?) -> [UUID] {
        var out: [UUID] = []
        // The tabs under `id`, and whether the pass takes all of them.
        func visit(_ id: UUID, depth: Int) -> (tabs: Int, allGo: Bool) {
            guard depth < 64, let it = item(id) else { return (0, true) }
            if it.isTab { return (1, archived.contains(id)) }
            var tabs = 0, allGo = true
            for c in it.children {
                let inner = visit(c, depth: depth + 1)
                tabs += inner.tabs
                allGo = allGo && inner.allGo
            }
            if it.isFolder, !it.isLiveFolder, tabs > 0, allGo { out.append(id) }
            return (tabs, allGo)
        }
        _ = visit(today, depth: 0)
        return out
    }

    /// The groups that go when ⌘W archives `tab` on cards, inner ones first: the group whose only row it is, and each
    /// group around that one that then holds nothing, removed as Close removes a group. In Dia ⌘W on a group's only tab
    /// removes the group too. Any other row keeps a group, an empty group beside the tab or a live folder too: ⌘W takes no
    /// group the person still has something in, and removing a live folder would lose its source, filters and hidden items
    /// with no archive entry. A ⌘-click group goes at one tab of its own (`LinkGroupFolder.dissolves`), and a live folder
    /// fills itself from its service, so neither is taken. Only Today's groups go: a pinned group goes only by Delete, and
    /// a folder in favorites stays, so a pinned tab that ⌘W archives, picked with a Today tab, takes none. Archive Tab in a
    /// tab's menu shows ⌘W's key and does what ⌘W does; a tab closed by its ✕ leaves its group. The walk up stops after 64
    /// steps, as each walk of the sidebar does.
    public static func goneWithCommandW(_ tab: UUID, item: (UUID) -> SidebarItem?) -> [UUID] {
        guard item(tab)?.isTab == true else { return [] }
        var out: [UUID] = [], from: UUID? = tab
        var around = item(tab)?.parentID.flatMap(item)
        // Up from the tab to its section. A level goes while it holds nothing but the level below, so a split's other
        // pane keeps the group around it; a level that stays keeps every level around it.
        for _ in 0..<64 {
            guard let a = around else { return [] }
            if let section = a.container {
                if case .today = section { return out }
                return []
            }
            if let f = from, a.isFolder || a.isSplit, !a.isLiveFolder, !a.isLinkGroup, a.children == [f] {
                if a.isFolder { out.append(a.id) }
                from = a.id
            } else {
                from = nil
            }
            around = a.parentID.flatMap(item)
        }
        return []
    }

    /// The rows New Group with Tab (shortcut or command bar) groups (#2368): with rows picked in the sidebar, every
    /// pick in sidebar order (a row inside a picked folder going with its folder, as `SidebarRowPicks.acted` does);
    /// otherwise the open tab alone. A pick no longer listed (its folder closed since) still counts and goes after the
    /// listed ones (as in `CleanURL.tabsToCopy`), unless a picked folder holds it.
    public static func targetsForNewGroup(picked: Set<UUID>, order: [UUID], folders: (UUID) -> [UUID], open: UUID?) -> [UUID] {
        guard !picked.isEmpty else { return open.map { [$0] } ?? [] }
        let listed = SidebarRowPicks.acted(picked, order: order, folders: folders)
        let listedSet = Set(listed)
        let hidden = picked
            .filter { !listedSet.contains($0) && !folders($0).contains(where: picked.contains) }
            .sorted { $0.uuidString < $1.uuidString }
        return listed + hidden
    }

    /// New Group with N Tabs on tabs picked with ⌘/⇧-click (#356), `picks` in sidebar order: a group named "Group N" as
    /// New Group with Tab names one, in the place of the first pick in Today, or of the first pick when no pick is in
    /// Today, so in Pinned when every pick is pinned. Arc's New Folder put a folder at the top of Pinned, because Arc had
    /// no folders in Today. A pick in a Tidy Tabs group, a split or a live folder, which hold no group, gives the group
    /// the place of that row. None for a favorite, and when no pick is a tab.
    public static func newGroup(with picks: [UUID], item: (UUID) -> SidebarItem?, folderTitles: Set<String>) -> NewGroup? {
        let places = picks.compactMap { groupPlace(of: $0, item: item) }
        guard let place = places.first(where: { $0.inToday }) ?? places.first else { return nil }
        return NewGroup(parent: place.parent, index: place.index, name: LinkGroupFolder.name(taken: folderTitles))
    }

    /// Where a group takes the place of the tab `tab`, and whether that is in Today: the tab's own place, or, while the
    /// row around it holds no group (a split, a Tidy Tabs group, a live folder or a folder in one), that row's place. The
    /// walk stops after 64 steps, as each walk of the sidebar does. None in favorites.
    private static func groupPlace(of tab: UUID, item: (UUID) -> SidebarItem?) -> (parent: UUID, index: Int, inToday: Bool)? {
        guard let t = item(tab), t.isTab else { return nil }
        var chain = [t]
        for _ in 0..<64 {
            guard let around = chain[chain.count - 1].parentID.flatMap(item) else { return nil }
            chain.append(around)
            guard let section = around.container else { continue }
            let inToday: Bool
            switch section {
            case .favorites: return nil
            case .pinned: inToday = false
            case .today: inToday = true
            }
            let outerLive = chain.lastIndex(where: \.isLiveFolder) ?? 0
            guard let i = ((outerLive + 1)..<chain.count).first(where: { chain[$0].container != nil || (chain[$0].isFolder && !chain[$0].isTabGroup) }),
                  let index = chain[i].children.firstIndex(of: chain[i - 1].id) else { return nil }
            return (chain[i].id, index, inToday)
        }
        return nil
    }

    /// The name the + menu, the Tabs menu, a space's menu and the command bar give the command `id`, whose name is `name`:
    /// on cards Arc's New Folder is Dia's New Group (`newGroup(inToday:)`). Every other command keeps its name.
    public static func commandName(_ id: String, name: String, cards: Bool) -> String {
        cards && id == "newFolder" ? L10n.key("New Group") : name
    }

    /// New Group where Arc's New Folder is, on cards: the + menu, the Tabs menu, a space's menu and the command bar. An
    /// empty group named "Group N", as New Group with Tab names one, at the top of the space's Today, `today`, where cards
    /// keep the groups a person makes. Arc's New Folder put a folder at the top of Pinned, as Arc had no folders in Today.
    public static func newGroup(inToday today: UUID, folderTitles: Set<String>) -> NewGroup {
        NewGroup(parent: today, index: 0, name: LinkGroupFolder.name(taken: folderTitles))
    }

    /// The rows New Group with Tab or New Group with N Tabs changes, as they were (`beforeGroup`): each tab it takes, each
    /// split, group, folder and section around one, and which groups and folders of them were open.
    public struct GroupBefore: Equatable {
        public var items: [SidebarItem]
        public var open: Set<UUID>

        public init(items: [SidebarItem], open: Set<UUID>) {
            self.items = items; self.open = open
        }
    }

    /// What New Group with Tab or New Group with N Tabs on `tabs` changes, read before it does: each tab and every row
    /// around it up to its section. That takes in the list the group goes into, each list a tab leaves, and a split or a
    /// group that goes with the rows it loses, a ⌘-click group's mark too. A split that goes into the group whole (#1338)
    /// brings its panes, whose pages a move within Pinned makes their homes. The walk up stops after 64 steps, as each walk
    /// of the sidebar does.
    public static func beforeGroup(of tabs: [UUID], item: (UUID) -> SidebarItem?, isOpen: (UUID) -> Bool) -> GroupBefore {
        var items: [SidebarItem] = [], seen: Set<UUID> = []
        for tab in tabs {
            for pane in item(tab).map({ $0.isSplit ? $0.children : [] }) ?? [] {
                if let p = item(pane), seen.insert(pane).inserted { items.append(p) }
            }
            var next = item(tab)
            for _ in 0..<64 {
                guard let it = next, seen.insert(it.id).inserted else { break }
                items.append(it)
                guard it.container == nil else { break }
                next = it.parentID.flatMap(item)
            }
        }
        return GroupBefore(items: items, open: Set(items.filter { $0.isFolder && isOpen($0.id) }.map(\.id)))
    }

    /// New Group with Tab or New Group with N Tabs as ⌘Z right after takes it back (`unmade`): the group, the tabs in it,
    /// the rows as they were before, and what each list held once the group was made.
    public struct MadeGroup: Equatable {
        public var group: UUID
        /// The group's rows once it was made.
        public var tabs: [UUID]
        public var before: GroupBefore
        /// The rows of each list in `before` still in the sidebar once the group was made. A split or a group that went with
        /// its rows, or a ⌘-click group left with one, is not in it.
        public var after: [UUID: [UUID]]

        public init(group: UUID, tabs: [UUID], before: GroupBefore, after: [UUID: [UUID]]) {
            self.group = group; self.tabs = tabs; self.before = before; self.after = after
        }
    }

    /// The record of `group` once it is made from what `before` held. None when no tab went into it.
    public static func made(_ group: UUID, before: GroupBefore, item: (UUID) -> SidebarItem?) -> MadeGroup? {
        guard let g = item(group), !g.children.isEmpty else { return nil }
        var after: [UUID: [UUID]] = [:]
        for it in before.items where !it.isTab {
            if let now = item(it.id) { after[it.id] = now.children }
        }
        return MadeGroup(group: group, tabs: g.children, before: before, after: after)
    }

    /// ⌘Z right after New Group with Tab or New Group with N Tabs (Dia): the group goes, and every list it took a tab from
    /// is as it was, each tab back in its place there. A split, a Tidy Tabs group or a ⌘-click group that went with the rows
    /// it lost comes back in its place with them, a ⌘-click group with its mark, and a split the group took whole (#1338)
    /// comes back in its place with its panes. A tab keeps the page it is on: one that
    /// was above the line gets back the page it is pinned to, and one from a live folder its item there. None once
    /// anything changed since but the group's name, color, icon or whether it is open: the group's rows, a list's rows, or
    /// a list that went and is back. Each row of the result goes in as it is, and the group goes.
    public static func unmade(_ made: MadeGroup, item: (UUID) -> SidebarItem?) -> [UUID: SidebarItem]? {
        guard item(made.group)?.children == made.tabs else { return nil }
        let lists = made.before.items.filter { !$0.isTab }
        for list in lists where item(list.id)?.children != made.after[list.id] { return nil }
        let was = Dictionary(made.before.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [UUID: SidebarItem] = [:]
        for list in lists {
            guard var now = item(list.id) else {
                out[list.id] = list
                continue
            }
            now.parentID = list.parentID
            now.children = list.children
            now.linkGroup = list.linkGroup
            now.linkGroupSource = list.linkGroupSource
            if list.isSplit { now.data = list.data }
            if let old = list.liveFolder { now.liveFolder?.hiddenItems = old.hiddenItems }
            out[list.id] = now
        }
        for list in lists {
            for c in list.children where out[c] == nil {
                guard var row = item(c) else { continue }
                row.parentID = list.id
                if let old = was[c], let before = old.tab, var tab = row.tab {
                    if before.liveItemURL != nil {
                        tab.liveItemURL = before.liveItemURL
                        tab.liveSubtitle = before.liveSubtitle
                    }
                    switch section(of: old, item: { was[$0] }) {
                    case .pinned?, .favorites?:
                        tab.savedURL = before.savedURL
                        tab.homeTitle = before.homeTitle
                    case .today?, nil:
                        break
                    }
                    row.data = .tab(tab)
                }
                out[c] = row
            }
        }
        return out
    }

    /// Whether ⌘Z typed in a name field takes back the group just made (`unmade`): in that group's own name field, which
    /// New Group with Tab and New Group with N Tabs open, while it still holds the name the group was given. Once a person
    /// types there, ⌘Z undoes the typing first, and takes back the group once the name is back.
    public static func undoesFromNameField(renaming: UUID?, typed: String, made group: UUID?, name: String?) -> Bool {
        group != nil && renaming == group && typed == (name ?? "")
    }

    /// The list `start` is in, at any depth: Today below the line, Pinned or Favorites above it. The walk up stops after 64
    /// steps, as each walk of the sidebar does.
    private static func section(of start: SidebarItem, item: (UUID) -> SidebarItem?) -> ContainerKind? {
        var around = start.parentID.flatMap(item)
        for _ in 0..<64 {
            guard let a = around else { return nil }
            if let section = a.container { return section }
            around = a.parentID.flatMap(item)
        }
        return nil
    }

    /// A row of a group's menu on cards (`menu`). `color` is Dia's row of 8 swatches (`GroupColor`).
    public enum MenuRow: Equatable, Sendable {
        case color, rename, changeIcon, pin, newTabInGroup, newGroup, separateTabs, duplicate, copyAllLinks, shareGroup, moveTo, remove
    }

    /// A group's menu on cards, in sections a separator apart: Dia 1.58's group menu, read from screenshots (30 Nov 2026),
    /// with Cra's own Share Group… and Move to ▸ after Copy All Links. It opens with the color swatches, and Pin is Unpin
    /// on a pinned group. Dia's Chat With is cloud AI, and Move to Window, Move to Profile and Move to Bookmark Bar have
    /// nothing to go to in Cra, so they are left out. Arc's Icon Color ▸ goes, as Dia's group takes a color instead. A
    /// ⌘-click group's menu is a folder's. A Tidy Tabs group has no name field, no icon of its own and moves to no other
    /// space (its Pin makes a plain group of it in Pinned), so it has no Rename…, Change Icon… or Move to ▸. A live folder keeps its own menu, under the swatches: these
    /// are the rows cards put before it. Dia's New Group follows New Tab in Group and makes a group inside the group
    /// (`GroupNesting`); a Tidy Tabs group holds no group, so it has none.
    public static func menu(_ group: TabGroupCards.Group) -> [[MenuRow]] {
        switch group {
        case .folder, .linkGroup:
            return [[.color, .rename, .changeIcon], [.pin], [.newTabInGroup, .newGroup], [.separateTabs, .duplicate],
                    [.copyAllLinks, .shareGroup, .moveTo], [.remove]]
        case .tidyTabs:
            return [[.color, .pin], [.newTabInGroup], [.separateTabs, .duplicate], [.copyAllLinks, .shareGroup], [.remove]]
        case .liveFolder:
            return [[.color]]
        }
    }

    /// Whether Unpin works on the pinned group `group`: not when a live folder is in it, at any depth, because a live folder
    /// never moves into Today (`SidebarStore.moveItem`), so the move would do nothing. The walk stops 64 levels down, as
    /// each walk of the sidebar does.
    public static func canUnpin(_ group: UUID, item: (UUID) -> SidebarItem?) -> Bool {
        func holdsLiveFolder(_ id: UUID, depth: Int) -> Bool {
            guard depth < 64, let it = item(id) else { return false }
            return it.isLiveFolder || it.children.contains { holdsLiveFolder($0, depth: depth + 1) }
        }
        return !holdsLiveFolder(group, depth: 0)
    }

    /// What Duplicate in a group's menu puts right below the group (Dia's Duplicate).
    public struct Duplicate {
        /// The group's copy.
        public var group: UUID
        /// Every copy, the group's among them with the group's parent, each holding its own copies as children.
        public var items: [SidebarItem]
        /// Each copy's original, by the copy's id.
        public var originals: [UUID: UUID]
        /// The key of each picture a group's copy shows, with the key of its original's picture to copy it from.
        public var icons: [String: String] = [:]
    }

    /// Duplicate on `group`: a copy of the group and of everything in it, in order, each made at `now`. A tab's copy is a
    /// new tab on the same page, with the tab's name, site icon and container, read and never visited, as Duplicate leaves
    /// a tab's copy, and back to `opener` when it closes; a split's copy holds a copy of each pane, in the split's
    /// orientation, sizes and stacks; a group's copy has the group's name, icon and color, an icon picked with Change Icon…
    /// as a picture of its own (`icons`), so a later pick on one group leaves the other's. Every group's copy is one a person made, so it stays
    /// until removed: a ⌘-click group's copy does not go at one tab, and a Tidy Tabs group's copy is a plain group, which
    /// Tidy never takes for its own. A live folder fills itself from its service, and is left out. Nil for anything but a
    /// group. The copy stops 64 levels down, as each walk of the sidebar does.
    public static func duplicate(_ group: UUID, item: (UUID) -> SidebarItem?, opener: UUID?, now: Date) -> Duplicate? {
        guard let root = item(group), root.isFolder, !root.isLiveFolder else { return nil }
        var items: [SidebarItem] = [], originals: [UUID: UUID] = [:], icons: [String: String] = [:]
        func copy(_ original: SidebarItem, parent: UUID?, depth: Int) -> UUID? {
            guard depth < 64 else { return nil }
            var c: SidebarItem
            switch original.data {
            case .tab(let t):
                c = .tab(t.url, title: t.savedTitle, parent: parent)
                var data = TabData(url: t.url, title: t.savedTitle)
                data.faviconKey = t.faviconKey
                data.containerID = t.containerID
                data.activeTabBeforeCreationID = opener
                c.data = .tab(data)
            case .split:
                c = .split(parent: parent)
            case .folder:
                guard !original.isLiveFolder else { return nil }
                c = .folder("", parent: parent)
                c.folderIcon = original.folderIcon
                c.folderSymbol = original.folderSymbol
                c.folderSystemSymbol = original.folderSystemSymbol
                c.groupColor = original.groupColor
                c.groupShowsFolder = original.groupShowsFolder
                if let key = original.groupIconKey {
                    let own = TabCustomIcon.copyKey(of: key)
                    c.groupIconKey = own
                    icons[own] = key
                }
            case .container:
                return nil
            }
            c.title = original.title
            c.createdAt = now
            var copies: [UUID: UUID] = [:]
            for child in original.children {
                guard let o = item(child), let id = copy(o, parent: c.id, depth: depth + 1) else { continue }
                copies[child] = id
                c.children.append(id)
            }
            if let s = original.split {
                guard !c.children.isEmpty else { return nil }
                var d = SplitData()
                d.orientation = s.orientation
                d.emoji = s.emoji
                d.symbol = s.symbol
                d.grid = s.grid
                d.stacks = s.stacks.map { st in
                    let pruned = st.pruned(to: original.children.filter { copies[$0] != nil })
                    return SplitStacks(
                        lines: pruned.lines.map { $0.compactMap { copies[$0] } },
                        lineFactors: pruned.lineFactors,
                        paneFactors: Dictionary(uniqueKeysWithValues: pruned.paneFactors.compactMap { k, v in copies[k].map { ($0, v) } })
                    )
                }
                d.widthFactors = Dictionary(uniqueKeysWithValues: s.widthFactors.compactMap { k, v in copies[k].map { ($0, v) } })
                d.focusTabID = s.focusTabID.flatMap { copies[$0] } ?? c.children.first
                c.data = .split(d)
            }
            items.append(c)
            originals[c.id] = original.id
            return c.id
        }
        guard let copied = copy(root, parent: root.parentID, depth: 0) else { return nil }
        return Duplicate(group: copied, items: items, originals: originals, icons: icons)
    }

    /// The group New Tab in Group (⌥⌘T) opens its tab at the end of, for the open `tab`: the group around it, a split's
    /// group for a pane. None for a loose tab or a favorite, and for a tab in a live folder, which fills itself from its
    /// service.
    public static func group(of tab: UUID, item: (UUID) -> SidebarItem?) -> UUID? {
        guard let t = item(tab), t.isTab, var around = t.parentID.flatMap(item) else { return nil }
        if around.isSplit {
            guard let outer = around.parentID.flatMap(item) else { return nil }
            around = outer
        }
        return around.isFolder && !around.isLiveFolder ? around.id : nil
    }

    /// The group File ▸ Close Group closes, for the open `tab`: the innermost one around it (`group`), a split's group for a
    /// pane, where that group's menu ends in Close (`closesWhole`). None in a pinned group, whose menu ends in Delete, and
    /// none with cards off, where a folder's menu has Delete Folder.
    public static func groupToClose(with tab: UUID, cards: Bool, item: (UUID) -> SidebarItem?) -> UUID? {
        guard let group = group(of: tab, item: item).flatMap(item), case .today? = section(of: group, item: item),
              closesWhole(belowLine: true, cards: cards) else { return nil }
        return group.id
    }

    /// The submenu of a tab's menu that lists the folders of its space (discussion #987; Arc's tab menu has none): Move to
    /// Folder, and on cards Move to Group, as cards draw each folder it lists as a group (`containerName`).
    public static func moveToRow(cards: Bool) -> String {
        cards ? L10n.tr("Move to Group") : L10n.tr("Move to Folder")
    }

    /// The last row of that submenu, which makes a folder at the top of Pinned with the tab in it, its name ready to
    /// type: New Folder, and on cards New Group, as New Group in a folder's menu says (`containerName`).
    public static func moveToNewRow(cards: Bool) -> String {
        cards ? L10n.tr("New Group") : L10n.tr("New Folder")
    }

    /// The name a new folder gets when none is given, before it is typed over (SidebarStore.createFolder(with:), the
    /// agent's folder_create): Arc's New Folder, and on cards New Group (`containerName`).
    public static func newName(cards: Bool) -> String {
        cards ? L10n.tr("New Group") : L10n.tr("New Folder")
    }

    /// Where Arc's New Folder puts its empty folder in a space's Pinned that holds `count` rows (the menu bar's Tabs, the
    /// command bar, the + menu, a space's menu, with cards off): last, below everything pinned, as Arc 1.177.0 does
    /// (measured 14 Dec 2026, #1649); first with Settings ▸ Tabs & Links ▸ New tabs ▸ "New folders at the top"
    /// (`AppSettings.newFoldersAtTop`, Cra's own). New Folder with N Items and New Folder Inside put theirs first either way.
    public static func newFolderIndex(inPinnedOf count: Int, atTop: Bool) -> Int {
        atTop ? 0 : max(count, 0)
    }

    /// The tooltip of the button on a Tidy Tabs group's header that makes a folder in Pinned from the group: Arc's Create
    /// Folder, and on cards Create Group, as cards draw that folder as a group (`containerName`).
    public static func createFolderHelp(cards: Bool) -> String {
        L10n.lookup(cards ? L10n.key("Create Group") : L10n.key("Create Folder"),
                    english: L10n.tr("Create \(containerName(cards: cards))"))
    }
}
