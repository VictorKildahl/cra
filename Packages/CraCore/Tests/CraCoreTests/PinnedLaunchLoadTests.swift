import Foundation
import Testing
@testable import CraCore

/// Settings ▸ General ▸ "Load pinned tabs when Cra opens" (Cra's own, not in Arc: asked by @NandiyaLive, a Zen user,
/// GitHub #1283).
struct PinnedLaunchLoadTests {
    private func tab(_ url: String, parent: UUID, live: String? = nil) -> SidebarItem {
        var item = SidebarItem.tab(url, parent: parent)
        if var t = item.tab, let live { t.liveItemURL = live; item.data = .tab(t) }
        return item
    }

    /// Each space's Favorites, then its pinned tabs top to bottom, into folders and splits, in the order of the spaces.
    /// Today's tabs and a live folder's tabs, which come and go with their service, aren't loaded.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1283"))
    func favoritesThenPinnedTabsInSidebarOrder() {
        let first = UUID(), second = UUID()
        var favorites = SidebarItem.container(.favorites(spaceID: first))
        var pinned = SidebarItem.container(.pinned(spaceID: first))
        var today = SidebarItem.container(.today(spaceID: first))
        var otherPinned = SidebarItem.container(.pinned(spaceID: second))
        let otherFavorites = SidebarItem.container(.favorites(spaceID: second))
        let fav = tab("https://cal.example/", parent: favorites.id)
        let mail = tab("https://mail.example/", parent: pinned.id)
        var folder = SidebarItem.folder("Work", parent: pinned.id)
        let docs = tab("https://docs.example/", parent: folder.id)
        var liveFolder = SidebarItem.folder("Pull Requests", parent: pinned.id)
        liveFolder.liveFolder = LiveFolderData()
        let pr = tab("https://git.example/pr/7", parent: liveFolder.id, live: "https://git.example/pr/7")
        let loose = tab("https://shop.example/", parent: today.id)
        let other = tab("https://other.example/", parent: otherPinned.id)
        favorites.children = [fav.id]
        folder.children = [docs.id]
        liveFolder.children = [pr.id]
        pinned.children = [mail.id, folder.id, liveFolder.id]
        today.children = [loose.id]
        otherPinned.children = [other.id]
        let items = [favorites, pinned, today, otherPinned, otherFavorites, fav, mail, folder, docs, liveFolder, pr, loose, other]
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })

        let containers = [favorites.id, pinned.id, otherFavorites.id, otherPinned.id]
        #expect(PinnedLaunchLoad.tabs(in: containers) { byID[$0] } == [fav.id, mail.id, docs.id, other.id])
        #expect(PinnedLaunchLoad.tabs(in: []) { byID[$0] }.isEmpty)
    }
}
