import CraCore
import Foundation
import Testing

/// The sidebar as each Chromium profile's bookmarks (@rei_notion on X, 18 Dec 2026): what chrome://bookmarks lists and
/// its Export writes.
struct SidebarBookmarksTests {
    struct Sidebar {
        var doc: SidebarDocument
        var work: Space, home: Space, personal: Space
        var profile: UUID
        var ids: [String: UUID]
    }

    /// Two spaces on Default (Work with favorites, folders, a split, an easel, today tabs; Home), a third on a profile of
    /// its own sharing its favorites, a Blank Window's space and an incognito one.
    func sidebar() -> Sidebar {
        var items: [SidebarItem] = []
        var ids: [String: UUID] = [:]
        @discardableResult
        func add(_ item: SidebarItem, _ name: String? = nil) -> UUID {
            items.append(item)
            if let p = item.parentID, let i = items.firstIndex(where: { $0.id == p }) { items[i].children.append(item.id) }
            if let name { ids[name] = item.id }
            return item.id
        }
        func space(_ title: String, emoji: String = "", profile: UUID? = nil, favorites: UUID? = nil, standalone: UUID? = nil,
                   theme: SpaceTheme = SpaceTheme.presets[0]) -> Space {
            let id = UUID()
            let fav = favorites ?? add(.container(.favorites(spaceID: id)))
            let pinned = add(.container(.pinned(spaceID: id)))
            let today = add(.container(.today(spaceID: id)))
            return Space(id: id, title: title, emoji: emoji, theme: theme, favoritesContainerID: fav, pinnedContainerID: pinned,
                         todayContainerID: today, createdAt: Date(timeIntervalSince1970: 100), profileID: profile,
                         standaloneWindowID: standalone)
        }
        func moved(_ item: SidebarItem, to url: String) -> SidebarItem {
            var item = item, tab = item.tab!
            tab.url = url
            item.data = .tab(tab)
            return item
        }

        let profile = UUID()
        let sharedList = add(.container(.favorites(spaceID: ContainerKind.sharedFavoritesSpaceID)))
        let work = space("Work", emoji: "💼"), home = space("Home")
        let personal = space("Personal", profile: profile, favorites: sharedList)
        let blank = space("", standalone: UUID()), incognito = space("Incognito", theme: .incognito)

        add(.tab("https://mail.example.com/", title: "Mail", parent: work.favoritesContainerID), "mail")
        add(.tab("https://docs.example.com/", parent: work.pinnedContainerID), "docs")
        let projects = add(.folder("Projects", parent: work.pinnedContainerID), "projects")
        add(.tab("https://example.com/board", title: "Board", parent: projects))
        let split = add(.split(parent: projects))
        add(.tab("https://example.com/left", parent: split))
        add(.tab("https://example.com/right", parent: split))
        add(.tab("easel://\(UUID().uuidString)", title: "Ideas", parent: projects))
        add(.tab("about:blank", parent: projects))
        add(.folder("Empty", parent: work.pinnedContainerID))
        add(.tab("https://news.example.com/", parent: work.todayContainerID))
        add(moved(.tab("https://shop.example.com/", parent: home.pinnedContainerID), to: "https://shop.example.com/cart"))
        add(.tab("https://bank.example.com/", parent: sharedList))
        add(.tab("https://photos.example.com/", parent: personal.pinnedContainerID))
        add(.tab("https://example.org/blank-window", parent: blank.pinnedContainerID))
        add(.tab("https://example.org/incognito", parent: incognito.pinnedContainerID))

        var doc = SidebarDocument(spaceOrder: [work.id, home.id, personal.id, incognito.id, blank.id],
                                  spaces: [work, home, personal, incognito, blank], items: items)
        doc.profiles = [BrowserProfile(id: profile, name: "Personal")]
        doc.profileFavorites = [ProfileFavorites(profileID: profile, containerID: sharedList)]
        return Sidebar(doc: doc, work: work, home: home, personal: personal, profile: profile, ids: ids)
    }

    /// Titles and addresses only, indented by depth: what chrome://bookmarks shows under Bookmarks bar.
    func outline(_ nodes: [SidebarBookmarks.Node], depth: Int = 0) -> [String] {
        nodes.flatMap { n -> [String] in
            let pad = String(repeating: "  ", count: depth)
            return n.url.map { ["\(pad)\(n.title) \($0)"] } ?? ["\(pad)\(n.title)/"] + outline(n.children, depth: depth + 1)
        }
    }

    /// Discussion #929: extensions and chrome://bookmarks read these, so a locked space's folder isn't among them.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929"))
    func aLockedSpaceHasNoFolder() {
        let s = sidebar()
        let all = SidebarBookmarks.trees(s.doc), open = SidebarBookmarks.trees(s.doc, hiding: [s.work.id])
        #expect(outline(all[0].folders).contains("💼 Work/"))
        #expect(!outline(open[0].folders).contains("💼 Work/"))
        #expect(open[0].folders == all[0].folders.filter { $0.title != "💼 Work" })
        #expect(open[1] == all[1])
    }

    @Test func eachSpaceIsAFolderOfItsFavoritesAndPinnedTabs() {
        let s = sidebar()
        let trees = SidebarBookmarks.trees(s.doc)
        #expect(trees.map(\.profileID) == [nil, s.profile])
        #expect(outline(trees[0].folders) == [
            "💼 Work/",
            "  Favorites/",
            "    Mail https://mail.example.com/",
            "  docs.example.com https://docs.example.com/",
            "  Projects/",
            "    Board https://example.com/board",
            "    example.com https://example.com/left",
            "    example.com https://example.com/right",
            "  Empty/",
            "Home/",
            "  shop.example.com https://shop.example.com/",
        ])
    }

    /// A profile's own spaces only; favorites its spaces share come once, ahead of them.
    @Test func aProfileHoldsItsOwnSpacesAndSharedFavoritesOnce() {
        let s = sidebar()
        var doc = s.doc
        // A second space on the profile, showing the same favorites list.
        let id = UUID(), pinned = UUID(), today = UUID()
        doc.items += [.container(.pinned(spaceID: id), id: pinned), .container(.today(spaceID: id), id: today)]
        doc.spaces.append(Space(id: id, title: "Hobby", emoji: "", theme: SpaceTheme.presets[0], favoritesContainerID: s.personal.favoritesContainerID,
                                pinnedContainerID: pinned, todayContainerID: today, createdAt: Date(timeIntervalSince1970: 100), profileID: s.profile))
        doc.spaceOrder.append(id)
        #expect(outline(SidebarBookmarks.trees(doc)[1].folders) == [
            "Favorites/",
            "  bank.example.com https://bank.example.com/",
            "Personal/",
            "  photos.example.com https://photos.example.com/",
            "Hobby/",
        ])
    }

    /// The keys are the sidebar's ids, so a renamed or moved tab is the same bookmark to the engine.
    @Test func keysFollowTheSidebarsIDs() {
        let s = sidebar()
        let work = SidebarBookmarks.trees(s.doc)[0].folders[0]
        #expect(work.key == s.work.id.uuidString)
        #expect(work.children[0].key == "favorites:\(s.work.favoritesContainerID.uuidString)")
        #expect(work.children[0].children[0].key == s.ids["mail"]!.uuidString)
        #expect(work.children[2].key == s.ids["projects"]!.uuidString)
        #expect(work.created == Date(timeIntervalSince1970: 100))
    }

    /// A profile whose last space went keeps an empty tree, so the engine empties its bookmarks.
    @Test func aProfileWithNoSpaceHasAnEmptyTree() {
        var doc = sidebar().doc
        doc.spaceOrder.removeAll { id in doc.spaces.first { $0.id == id }?.title == "Personal" }
        let trees = SidebarBookmarks.trees(doc)
        #expect(trees.count == 2)
        #expect(trees[1].folders.isEmpty)
    }

    @Test func plistIsWhatTheEngineReads() {
        let node = SidebarBookmarks.Node(key: "f", title: "Folder", children: [
            .init(key: "t", title: "Tab", url: "https://example.com/", created: Date(timeIntervalSince1970: 5)),
        ], created: Date(timeIntervalSince1970: 3))
        let plist = SidebarBookmarks.plist([node])
        #expect(plist.count == 1)
        #expect(plist[0]["key"] as? String == "f")
        #expect(plist[0]["title"] as? String == "Folder")
        #expect(plist[0]["created"] as? Double == 3)
        #expect(plist[0]["url"] == nil)
        let kids = plist[0]["children"] as? [[String: Any]]
        #expect(kids?.first?["url"] as? String == "https://example.com/")
        #expect(kids?.first?["children"] == nil)
    }
}
