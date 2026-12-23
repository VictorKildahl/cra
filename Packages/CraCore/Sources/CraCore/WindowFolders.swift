import Foundation

/// A window's folders: which are open, which Tidy Tabs groups are closed on Open folders on cards, and the tabs each closed
/// folder keeps in sight (FolderPeek). Each window keeps its own, as Arc does: StorableWindows.json holds `expandedItems`
/// (open folders and their peeks) per window, opening or closing a folder changes only the window it is done in, and a
/// new window starts with the folders of the window it was opened from (Arc 1.177, offline copy, 14 Dec 2026, #1664).
public struct FolderState: Codable, Equatable {
    public var expandedFolders: Set<UUID> = []
    /// Tidy Tabs groups a person closed on Open folders on cards (TabGroupCards, #1093): such a group is open until
    /// closed, where a folder is closed until opened.
    public var collapsedTabGroups: Set<UUID> = []
    /// Closed folders that keep tabs in sight (FolderPeek): folder → its peeked tabs.
    public var peekedFolders: [UUID: [UUID]] = [:]

    public init(expandedFolders: Set<UUID> = [], collapsedTabGroups: Set<UUID> = [], peekedFolders: [UUID: [UUID]] = [:]) {
        self.expandedFolders = expandedFolders
        self.collapsedTabGroups = collapsedTabGroups
        self.peekedFolders = peekedFolders
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        expandedFolders = try c.decodeIfPresent(Set<UUID>.self, forKey: .expandedFolders) ?? []
        collapsedTabGroups = try c.decodeIfPresent(Set<UUID>.self, forKey: .collapsedTabGroups) ?? []
        peekedFolders = (try? c.decodeIfPresent([UUID: [UUID]].self, forKey: .peekedFolders)) ?? [:]
    }

    /// Whether a folder or a Tidy Tabs group is open. A folder is open while a person has it open (`expandedFolders`).
    /// Arc's Tidy Tabs group is always open; on cards it opens and closes as a folder does, and is open until a person
    /// closes it (`collapsedTabGroups`), so a group made before the switch was turned on starts open.
    public func isExpanded(_ id: UUID, tabGroup: Bool, cards: Bool) -> Bool {
        tabGroup ? !(cards && collapsedTabGroups.contains(id)) : expandedFolders.contains(id)
    }

    /// Whether a folder or a Tidy Tabs group is open as recorded, cards aside: what FolderPeek reads to keep an open tab
    /// in sight. With cards off a group closed on them is drawn open and stays closed in `collapsedTabGroups`; a tab
    /// opened in it meanwhile is kept in sight all the same, so the group lists it when cards are back.
    public func isRecordedExpanded(_ id: UUID, tabGroup: Bool) -> Bool {
        isExpanded(id, tabGroup: tabGroup, cards: true)
    }

    /// Records a folder or a Tidy Tabs group opened or closed: a folder in `expandedFolders`, a group in
    /// `collapsedTabGroups`.
    public mutating func setExpanded(_ id: UUID, _ expanded: Bool, tabGroup: Bool) {
        if tabGroup {
            if expanded { collapsedTabGroups.remove(id) } else { collapsedTabGroups.insert(id) }
        } else if expanded {
            expandedFolders.insert(id)
        } else {
            expandedFolders.remove(id)
        }
    }

    /// A folder or group that is gone: no window keeps it open, closed or peeked.
    public mutating func forget(_ id: UUID) {
        expandedFolders.remove(id)
        collapsedTabGroups.remove(id)
        peekedFolders[id] = nil
    }

    /// The folders and groups whose rows draw differently from `other`: each changed one, for its rows to be told.
    public func changed(from other: FolderState) -> Set<UUID> {
        var ids = expandedFolders.symmetricDifference(other.expandedFolders)
        ids.formUnion(collapsedTabGroups.symmetricDifference(other.collapsedTabGroups))
        for id in Set(peekedFolders.keys).union(other.peekedFolders.keys) where peekedFolders[id] != other.peekedFolders[id] {
            ids.insert(id)
        }
        return ids
    }
}

extension WindowPrefs {
    /// The top-level `expandedFolders`, `collapsedTabGroups` and `peekedFolders`: the folders of the window a person last
    /// changed them in. Builds before #1664 kept one set for every window there, so they still find them, and a file
    /// from such a build gives each of its windows these (`init(from:)`).
    public var lastFolders: FolderState {
        get { FolderState(expandedFolders: expandedFolders, collapsedTabGroups: collapsedTabGroups, peekedFolders: peekedFolders) }
        set {
            expandedFolders = newValue.expandedFolders
            collapsedTabGroups = newValue.collapsedTabGroups
            peekedFolders = newValue.peekedFolders
        }
    }

    /// Whether a folder or a Tidy Tabs group is open in the window changed last (FolderState.isExpanded): what builds
    /// before #1664 read for every window.
    public func isExpanded(_ id: UUID, tabGroup: Bool, cards: Bool) -> Bool {
        lastFolders.isExpanded(id, tabGroup: tabGroup, cards: cards)
    }

    /// Window `id`'s folders; for a window that isn't there, the last changed (a window being made has none yet).
    public func folders(in id: UUID) -> FolderState {
        windows.first { $0.id == id }?.folders ?? lastFolders
    }

    /// Changes window `id`'s folders only, as opening or closing a folder in Arc changes only its window; what older builds
    /// read follows (`lastFolders`).
    public mutating func changeFolders(in id: UUID, _ change: (inout FolderState) -> Void) {
        guard let i = windows.firstIndex(where: { $0.id == id }) else { return change(&lastFolders) }
        let before = windows[i].folders
        change(&windows[i].folders)
        if windows[i].folders != before { lastFolders = windows[i].folders }
    }

    /// Closes again, in window `id`, a folder a drag opened there (SidebarSpring): the tabs it kept in sight before are in
    /// sight again, those still inside it (`tabsInside`, in sidebar order), and so is the window's open tab. When the
    /// window went away during the drag nothing closes: the other windows' folders are not the drag's.
    public mutating func closeAgain(_ opened: SidebarSpring.Opened, in id: UUID, tabGroup: Bool, openTab: UUID?, tabsInside: [UUID]) {
        guard windows.contains(where: { $0.id == id }) else { return }
        let inSight = tabsInside.filter { $0 == openTab || opened.inSight.contains($0) }
        changeFolders(in: id) {
            $0.setExpanded(opened.folder, false, tabGroup: tabGroup)
            $0.peekedFolders[opened.folder] = inSight.isEmpty ? nil : inSight
        }
    }

    /// Changes every window's folders: a folder gone, or one copied (each copy open where its original is).
    public mutating func changeFoldersEverywhere(_ change: (inout FolderState) -> Void) {
        for i in windows.indices { change(&windows[i].folders) }
        change(&lastFolders)
    }
}
