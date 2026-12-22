import Foundation

/// The page menu's Pin tile with the Mac's Spaces on the phone: Arc Search's pin menu (April 2024, [img ATH3-5]).
/// "Favorite in App"; a "Pin to Space:" section with one row per Space, its icon at the right; and "Pin to Folder…",
/// the Spaces' folders. A row the page is pinned in is checked, and picking it again unpins the page there (Arc Search:
/// "tap the pin glyph and deselect"). Without the Mac's Spaces the tile only toggles the favorite, as before.
public struct MobilePinMenu: Equatable {
    public static let favoriteTitle = L10n.tr("Favorite in App")
    public static let spacesTitle = L10n.tr("Pin to Space:")
    public static let foldersTitle = L10n.tr("Pin to Folder…")

    public struct SpaceRow: Equatable, Identifiable {
        public var id: UUID
        public var title: String
        public var emoji: String
        public var symbol: String?
        /// The tab that holds the page in this Space's pinned tabs (outside any folder), if one does.
        public var pinnedTab: UUID?
    }

    public struct FolderRow: Equatable, Identifiable {
        public var id: UUID
        public var spaceID: UUID
        /// The folder's name, after its parent folders' ("Work › Docs"), since the menu is flat.
        public var title: String
        /// The tab that holds the page directly in this folder, if one does.
        public var pinnedTab: UUID?
    }

    /// A Space's folders, in sidebar order.
    public struct SpaceFolders: Equatable {
        public var space: SpaceRow
        public var folders: [FolderRow]
    }

    public var spaces: [SpaceRow]
    /// Each Space's folders, for the Spaces that have any.
    public var folders: [SpaceFolders]

    /// Whether the page is pinned anywhere the menu lists.
    public var isPinned: Bool {
        spaces.contains { $0.pinnedTab != nil } || folders.contains { $0.folders.contains { $0.pinnedTab != nil } }
    }

    /// The menu for `url` on the Mac's sidebar as the phone shows it (`PhonePins.applied`): the Spaces in the Mac's
    /// order, blank windows left out; folders inside folders listed under their path; live folders, which fill
    /// themselves, left out. Nil when the page can't be pinned (not a web address) or there are no Spaces.
    public static func menu(for url: String, in document: SidebarDocument) -> MobilePinMenu? {
        guard PhonePins.isPinnable(url) else { return nil }
        let items = Dictionary(document.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byID = Dictionary(document.spaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ordered = (document.spaceOrder.compactMap { byID[$0] } + document.spaces.filter { !document.spaceOrder.contains($0.id) })
            .filter { $0.standaloneWindowID == nil }
        guard !ordered.isEmpty else { return nil }

        func holder(of parent: UUID) -> UUID? {
            items[parent]?.children.first { id in items[id]?.tab.map { $0.savedURL == url || $0.url == url } ?? false }
        }
        func folders(under parent: UUID, path: String, spaceID: UUID, depth: Int) -> [FolderRow] {
            guard depth < 32, let box = items[parent] else { return [] }
            return box.children.flatMap { id -> [FolderRow] in
                guard let item = items[id], item.isFolder, !item.isLiveFolder else { return [] }
                let name = item.title?.isEmpty == false ? item.title! : L10n.tr("Folder")
                let title = path.isEmpty ? name : "\(path) › \(name)"
                return [FolderRow(id: id, spaceID: spaceID, title: title, pinnedTab: holder(of: id))]
                    + folders(under: id, path: title, spaceID: spaceID, depth: depth + 1)
            }
        }

        let rows = ordered.map { SpaceRow(id: $0.id, title: $0.title, emoji: $0.emoji, symbol: $0.symbol, pinnedTab: holder(of: $0.pinnedContainerID)) }
        var byFolder: [SpaceFolders] = []
        for (space, row) in zip(ordered, rows) {
            let list = folders(under: space.pinnedContainerID, path: "", spaceID: space.id, depth: 0)
            if !list.isEmpty { byFolder.append(SpaceFolders(space: row, folders: list)) }
        }
        return MobilePinMenu(spaces: rows, folders: byFolder)
    }
}
