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

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1200"))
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
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1200"))
    func savesUnderArcsNameWithCrasWord() {
        #expect(ArcDataExport.fileName == "Cra Data Export.md")
    }

    /// A space with no name still gets a heading, so its tabs don't land under the space before it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1200"))
    func anUnnamedSpaceStillGetsAHeading() {
        var doc = sidebar()
        doc.spaces[1].rename(to: "")
        #expect(ArcDataExport.markdown(doc).contains("\n# Space 2\n\n## Favorites\n- https://shop.example.com/\n"))
    }
}
