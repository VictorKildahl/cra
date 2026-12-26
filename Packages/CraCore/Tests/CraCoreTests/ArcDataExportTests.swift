import CraCore
import Foundation
import Testing

/// Arc's Settings ▸ Advanced ▸ Export Data ("Arc Data Export.md"), measured on Arc 1.176.1 (4 Dec 2026): Cra's
/// output from Victor's own Arc sidebar matched Arc's file byte for byte when built by these rules.
struct ArcDataExportTests {
    /// A sidebar with every kind of item: favorites, loose pinned tabs, today tabs, a folder whose subfolder comes
    /// before its own tabs, a folder three deep, an empty folder, a split, an easel, a blank tab, a second space
    /// and a Blank Window's space.
    func sidebar() -> SidebarDocument {
        var items: [SidebarItem] = []
        func add(_ item: SidebarItem) -> UUID {
            items.append(item)
            if let p = item.parentID, let i = items.firstIndex(where: { $0.id == p }) { items[i].children.append(item.id) }
            return item.id
        }
        func space(_ title: String, standalone: UUID? = nil) -> Space {
            let id = UUID()
            let fav = add(.container(.favorites(spaceID: id)))
            let pinned = add(.container(.pinned(spaceID: id)))
            let today = add(.container(.today(spaceID: id)))
            return Space(id: id, title: title, emoji: "", theme: SpaceTheme.presets[0], favoritesContainerID: fav, pinnedContainerID: pinned,
                         todayContainerID: today, createdAt: Date(timeIntervalSince1970: 0), standaloneWindowID: standalone)
        }
        /// The tab after it went on to `url` (TabData.url); its pinned address (savedURL) stays.
        func moved(_ item: SidebarItem, to url: String) -> SidebarItem {
            var item = item, tab = item.tab!
            tab.url = url
            item.data = .tab(tab)
            return item
        }
        let work = space("Work"), home = space("Home"), blank = space("", standalone: UUID())

        _ = add(.tab("https://mail.example.com/", title: "Mail", parent: work.favoritesContainerID))
        _ = add(.tab("https://cal.example.com/", parent: work.favoritesContainerID))
        _ = add(.tab("https://docs.example.com/", parent: work.pinnedContainerID))
        let projects = add(.folder("Projects", parent: work.pinnedContainerID))
        let specs = add(.folder("Specs", parent: projects))          // listed before the folder's own tabs
        _ = add(.tab("https://example.com/spec", parent: specs))
        let drafts = add(.folder("Drafts", parent: specs))
        _ = add(.tab("https://example.com/draft", parent: drafts))
        _ = add(.tab("https://example.com/board", parent: projects))
        let split = add(.split(parent: projects))
        _ = add(.tab("https://example.com/left", parent: split))
        _ = add(.tab("https://example.com/right", parent: split))
        _ = add(.tab("easel://\(UUID().uuidString)", title: "Ideas", parent: projects))
        _ = add(.folder("Empty", parent: work.pinnedContainerID))
        _ = add(.tab("https://docs.example.com/after-folders", parent: work.pinnedContainerID))
        _ = add(moved(.tab("https://news.example.com/", parent: work.todayContainerID), to: "https://news.example.com/story"))
        _ = add(.tab("about:blank", parent: work.todayContainerID))
        // A pinned tab that went on to another page exports its pinned address.
        _ = add(moved(.tab("https://shop.example.com/", parent: home.pinnedContainerID), to: "https://shop.example.com/cart"))
        _ = add(.tab("https://example.org/blank-window", parent: blank.todayContainerID))

        return SidebarDocument(spaceOrder: [work.id, home.id, blank.id], spaces: [work, home, blank], items: items)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1200"))
    func writesArcsMarkdown() {
        #expect(ArcDataExport.markdown(sidebar()) == """
        # Work

        ## Favorites
        - https://mail.example.com/
        - https://cal.example.com/
        - https://docs.example.com/
        - https://docs.example.com/after-folders
        - https://news.example.com/story

        ## Projects
        - https://example.com/board
        - https://example.com/left
        - https://example.com/right

        ### Specs
        - https://example.com/spec

        #### Drafts
        - https://example.com/draft

        ## Empty

        # Home

        ## Favorites
        - https://shop.example.com/

        """)
    }

    /// Arc's save panel offers "Arc Data Export.md" (its field shows "Arc Data Export", the extension hidden); Cra's
    /// says Cra, as its Settings do ("Play Cra sound effects").
    @Test(.bug("https://github.com/crabrowser/cra/issues/1200"))
    func savesUnderArcsNameWithCrasWord() {
        #expect(ArcDataExport.fileName == "Cra Data Export.md")
    }

    /// A space with no name still gets a heading, so its tabs don't land under the space before it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1200"))
    func anUnnamedSpaceStillGetsAHeading() {
        var doc = sidebar()
        doc.spaces[1].rename(to: "")
        #expect(ArcDataExport.markdown(doc).contains("\n# Space 2\n\n## Favorites\n- https://shop.example.com/\n"))
    }

    @Test(.bug("https://github.com/crabrowser/cra/discussions/929"))
    func hidesLockedSpacesAndHandlesAllHidden() {
        var items: [SidebarItem] = []
        func add(_ item: SidebarItem) -> UUID {
            items.append(item)
            if let p = item.parentID, let i = items.firstIndex(where: { $0.id == p }) { items[i].children.append(item.id) }
            return item.id
        }
        func space(_ title: String, theme: SpaceTheme = SpaceTheme.presets[0]) -> Space {
            let id = UUID()
            let fav = add(.container(.favorites(spaceID: id)))
            let pinned = add(.container(.pinned(spaceID: id)))
            let today = add(.container(.today(spaceID: id)))
            return Space(id: id, title: title, emoji: "", theme: theme, favoritesContainerID: fav, pinnedContainerID: pinned,
                         todayContainerID: today, createdAt: Date(timeIntervalSince1970: 0))
        }
        let secret = space("Secret")
        let incognito = space("Incognito", theme: .incognito)
        let unnamed = space("")
        let work = space("Work")
        _ = add(.tab("https://secret.example.com/fav", parent: secret.favoritesContainerID))
        _ = add(.tab("https://secret.example.com/pinned", parent: secret.pinnedContainerID))
        let folder = add(.folder("Vault", parent: secret.pinnedContainerID))
        _ = add(.tab("https://secret.example.com/folder", parent: folder))
        let split = add(.split(parent: secret.pinnedContainerID))
        _ = add(.tab("https://secret.example.com/split", parent: split))
        _ = add(.tab("https://secret.example.com/today", parent: secret.todayContainerID))
        _ = add(.tab("https://incognito.example.com/", parent: incognito.pinnedContainerID))
        _ = add(.tab("https://unnamed.example.com/", parent: unnamed.pinnedContainerID))
        _ = add(.tab("https://work.example.com/", parent: work.pinnedContainerID))

        let doc = SidebarDocument(spaceOrder: [secret.id, incognito.id, unnamed.id, work.id],
                                  spaces: [secret, incognito, unnamed, work], items: items)
        #expect(ArcDataExport.markdown(doc, hiding: [secret.id]) == """
        # Space 1

        ## Favorites
        - https://unnamed.example.com/

        # Work

        ## Favorites
        - https://work.example.com/

        """)
        #expect(ArcDataExport.markdown(doc).contains("# Secret\n"))
        #expect(!ArcDataExport.markdown(doc).contains("# Incognito"))
        #expect(!ArcDataExport.markdown(doc).contains("incognito.example.com"))
        #expect(ArcDataExport.markdown(doc, hiding: [secret.id, unnamed.id, work.id]) == "\n")
    }

    @Test func hidesIncognitoSpacesAndRenumbersUnnamedSpaces() {
        var items: [SidebarItem] = []
        func add(_ item: SidebarItem) -> UUID {
            items.append(item)
            if let p = item.parentID, let i = items.firstIndex(where: { $0.id == p }) { items[i].children.append(item.id) }
            return item.id
        }
        func space(_ title: String, theme: SpaceTheme = SpaceTheme.presets[0]) -> Space {
            let id = UUID()
            let fav = add(.container(.favorites(spaceID: id)))
            let pinned = add(.container(.pinned(spaceID: id)))
            let today = add(.container(.today(spaceID: id)))
            return Space(id: id, title: title, emoji: "", theme: theme, favoritesContainerID: fav, pinnedContainerID: pinned,
                         todayContainerID: today, createdAt: Date(timeIntervalSince1970: 0))
        }
        let incognito = space("Incognito", theme: .incognito)
        let unnamed = space("")
        _ = add(.tab("https://secret-incognito.example.com/", parent: incognito.pinnedContainerID))
        _ = add(.tab("https://secret-incognito.example.com/today", parent: incognito.todayContainerID))
        _ = add(.tab("https://visible.example.com/", parent: unnamed.pinnedContainerID))

        let doc = SidebarDocument(spaceOrder: [incognito.id, unnamed.id], spaces: [incognito, unnamed], items: items)
        #expect(ArcDataExport.markdown(doc) == """
        # Space 1

        ## Favorites
        - https://visible.example.com/

        """)
    }

    @Test func resolvesTargetURLBeforeFilteringEasels() {
        var items: [SidebarItem] = []
        func add(_ item: SidebarItem) -> UUID {
            items.append(item)
            if let p = item.parentID, let i = items.firstIndex(where: { $0.id == p }) { items[i].children.append(item.id) }
            return item.id
        }
        func moved(_ item: SidebarItem, to url: String) -> SidebarItem {
            var item = item, tab = item.tab!
            tab.url = url
            item.data = .tab(tab)
            return item
        }
        func withoutSavedURL(_ url: String, parent: UUID) -> SidebarItem {
            var item = SidebarItem.tab(url, parent: parent), tab = item.tab!
            tab.savedURL = ""
            item.data = .tab(tab)
            return item
        }
        let id = UUID()
        let fav = add(.container(.favorites(spaceID: id)))
        let pinned = add(.container(.pinned(spaceID: id)))
        let today = add(.container(.today(spaceID: id)))
        let work = Space(id: id, title: "Work", emoji: "", theme: SpaceTheme.presets[0], favoritesContainerID: fav,
                         pinnedContainerID: pinned, todayContainerID: today, createdAt: Date(timeIntervalSince1970: 0))

        // Favorites: navigated pinned Easel stays out; pinned web tab currently on an Easel stays in.
        _ = add(moved(.tab("easel://\(UUID().uuidString)", parent: fav), to: "https://example.com/fav-from-easel"))
        _ = add(moved(.tab("https://example.com/fav-home", parent: fav), to: "easel://\(UUID().uuidString)"))

        // Pinned: same rules, plus direct Easel, empty savedURL, split panes and folders.
        _ = add(moved(.tab("easel://\(UUID().uuidString)", parent: pinned), to: "https://example.com/pinned-from-easel"))
        _ = add(moved(.tab("https://example.com/pinned-home", parent: pinned), to: "easel://\(UUID().uuidString)"))
        _ = add(.tab("easel://\(UUID().uuidString)", parent: pinned))
        _ = add(withoutSavedURL("https://example.com/no-saved", parent: pinned))
        _ = add(withoutSavedURL("easel://\(UUID().uuidString)", parent: pinned))

        let split = add(.split(parent: pinned))
        _ = add(moved(.tab("easel://\(UUID().uuidString)", parent: split), to: "https://example.com/split-from-easel"))
        _ = add(moved(.tab("https://example.com/split-home", parent: split), to: "easel://\(UUID().uuidString)"))

        let folder = add(.folder("Docs", parent: pinned))
        _ = add(moved(.tab("easel://\(UUID().uuidString)", parent: folder), to: "https://example.com/folder-from-easel"))
        _ = add(moved(.tab("https://example.com/folder-home", parent: folder), to: "easel://\(UUID().uuidString)"))

        // Today uses the current URL, not savedURL.
        _ = add(moved(.tab("https://example.com/today-home", parent: today), to: "easel://\(UUID().uuidString)"))
        _ = add(moved(.tab("easel://\(UUID().uuidString)", parent: today), to: "https://example.com/today-web"))

        let doc = SidebarDocument(spaceOrder: [work.id], spaces: [work], items: items)
        #expect(ArcDataExport.markdown(doc) == """
        # Work

        ## Favorites
        - https://example.com/fav-home
        - https://example.com/pinned-home
        - https://example.com/no-saved
        - https://example.com/split-home
        - https://example.com/today-web

        ## Docs
        - https://example.com/folder-home

        """)
    }
}
