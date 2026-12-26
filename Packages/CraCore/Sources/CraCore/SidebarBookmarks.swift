import Foundation

/// Cra's sidebar in Chrome's bookmarks (asked for on X by @rei_notion, 18 Dec 2026; not in Arc, whose bookmark manager
/// never held its sidebar): each Chromium profile's bookmarks bar holds the spaces whose pages load in it, so
/// chrome://bookmarks lists their folders and pinned tabs, its Export writes them to a bookmarks file, and an
/// extension's chrome.bookmarks reads them. The tree is Cra's copy: the engine makes the profile's bookmarks match it
/// on every change (CraEngineRuntime.setSidebarBookmarks) and leaves bookmarks made in Chrome alone.
///
/// The tree is the one Settings' Export Spaces writes (SidebarExport): a folder per space, named as menus name it,
/// holding a Favorites folder and then the pinned tabs and folders as the sidebar orders them; a split gives its panes
/// to the folder it's in. Today tabs are left out, as Arc archives them, and so are pages with no address on the web
/// (an empty tab, an easel). Favorites shared by a profile's spaces (#154) are one Favorites folder ahead of the
/// spaces, not a copy in each.
public enum SidebarBookmarks {
    public struct Node: Equatable {
        /// What the engine finds the bookmark by from one change to the next, so a renamed or moved tab stays the same
        /// bookmark: the sidebar item's id, the space's id, or "favorites:" and the favorites list's id.
        public var key: String
        public var title: String
        /// nil for a folder.
        public var url: String?
        public var children: [Node]
        /// When the item was made: the bookmark's date added (ADD_DATE in an exported file).
        public var created: Date

        public init(key: String, title: String, url: String? = nil, children: [Node] = [], created: Date) {
            self.key = key
            self.title = title
            self.url = url
            self.children = children
            self.created = created
        }

        public var isFolder: Bool { url == nil }
    }

    /// One Chromium profile's share of the sidebar: nil is Default.
    public struct Tree: Equatable {
        public var profileID: UUID?
        public var folders: [Node]
    }

    /// The schemes a bookmark keeps. Cra's own pages (an easel, a note) mean nothing to another browser.
    static let schemes: Set<String> = ["http", "https", "file", "chrome", "chrome-extension"]

    /// Default first, then every profile in the file's order, each with the spaces on it. A profile with no space
    /// gets an empty tree, so the spaces it had leave its bookmarks.
    public static func trees(_ doc: SidebarDocument, hiding locked: Set<UUID> = []) -> [Tree] {
        let items = Dictionary(doc.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let shared = Set((doc.profileFavorites ?? []).map(\.containerID))
        let byID = Dictionary(doc.spaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let spaces = doc.spaceOrder.compactMap { byID[$0] }.filter { space in
            !locked.contains(space.id) && space.standaloneWindowID == nil && space.theme != .incognito && items[space.pinnedContainerID] != nil
        }

        func nodes(under id: UUID) -> [Node] {
            (items[id]?.children ?? []).flatMap { child -> [Node] in
                guard let item = items[child] else { return [] }
                if let tab = item.tab {
                    guard !item.isEmptyTab else { return [] }
                    let url = tab.savedURL.isEmpty ? tab.url : tab.savedURL
                    guard let scheme = URL(string: url)?.scheme?.lowercased(), schemes.contains(scheme) else { return [] }
                    return [Node(key: item.id.uuidString, title: item.displayTitle, url: url, created: item.createdAt)]
                }
                if item.isSplit { return nodes(under: item.id) }
                if item.isFolder {
                    return [Node(key: item.id.uuidString, title: item.displayTitle, children: nodes(under: item.id),
                                 created: item.createdAt)]
                }
                return []
            }
        }
        func favorites(_ container: UUID, created: Date) -> Node? {
            let list = nodes(under: container)
            guard !list.isEmpty else { return nil }
            return Node(key: "favorites:\(container.uuidString)", title: "Favorites", children: list, created: created)
        }

        let profiles: [UUID?] = [nil] + (doc.profiles ?? []).map(\.id)
        return profiles.map { profile in
            let mine = spaces.filter { $0.profileID == profile }
            var folders: [Node] = []
            var listed = Set<UUID>()
            for space in mine where shared.contains(space.favoritesContainerID) && listed.insert(space.favoritesContainerID).inserted {
                if let f = favorites(space.favoritesContainerID, created: space.createdAt) { folders.append(f) }
            }
            for space in mine {
                var children: [Node] = []
                if !shared.contains(space.favoritesContainerID),
                   let f = favorites(space.favoritesContainerID, created: space.createdAt) { children.append(f) }
                children += nodes(under: space.pinnedContainerID)
                folders.append(Node(key: space.id.uuidString, title: space.labeled, children: children, created: space.createdAt))
            }
            return Tree(profileID: profile, folders: folders)
        }
    }

    /// The tree as the engine takes it: per node "key", "title", "created" (seconds since 1970), and "url" for a
    /// bookmark or "children" for a folder.
    public static func plist(_ nodes: [Node]) -> [[String: Any]] {
        nodes.map { n in
            var d: [String: Any] = ["key": n.key, "title": n.title, "created": n.created.timeIntervalSince1970]
            if let url = n.url { d["url"] = url } else { d["children"] = plist(n.children) }
            return d
        }
    }
}
