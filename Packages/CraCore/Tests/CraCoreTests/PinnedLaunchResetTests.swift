import Foundation
import Testing
@testable import CraCore

/// Settings ▸ General ▸ "Reset pinned tabs when Cra opens" (Cra's own, not in Arc: Zen's, asked on X by @NandiyaLive,
/// Victor 5 Dec 2026).
struct PinnedLaunchResetTests {
    private func tab(_ url: String, home: String, parent: UUID, title: String = "Away", homeTitle: String? = nil,
                     live: String? = nil) -> SidebarItem {
        var t = TabData(url: home, title: title)
        t.url = url
        t.homeTitle = homeTitle
        t.liveItemURL = live
        var item = SidebarItem.tab(home, parent: parent)
        item.data = .tab(t)
        return item
    }

    /// Every pinned tab and Favorite away from its pinned page goes back there, in a folder too, with its pinned page's
    /// title. Today's tabs, tabs already home and live folder tabs stay as they are.
    @Test func pinnedTabsAndFavoritesGoBackToTheirPinnedPage() {
        let space = UUID()
        let favorites = SidebarItem.container(.favorites(spaceID: space))
        var pinned = SidebarItem.container(.pinned(spaceID: space))
        let today = SidebarItem.container(.today(spaceID: space))
        var folder = SidebarItem.folder("Work", parent: pinned.id)
        let pin = tab("https://mail.example/inbox/42", home: "https://mail.example/", parent: pinned.id, homeTitle: "Inbox")
        let fav = tab("https://cal.example/week/9", home: "https://cal.example/", parent: favorites.id)
        let inFolder = tab("https://docs.example/d/1", home: "https://docs.example/", parent: folder.id)
        let home = tab("https://news.example/", home: "https://news.example/", parent: pinned.id, title: "News")
        let live = tab("https://git.example/pr/7", home: "https://git.example/pr/1", parent: folder.id, live: "https://git.example/pr/7")
        let loose = tab("https://shop.example/cart", home: "https://shop.example/", parent: today.id)
        folder.children = [inFolder.id, live.id]
        pinned.children = [pin.id, home.id, folder.id]
        let items = [favorites, pinned, today, folder, pin, fav, inFolder, home, live, loose]

        let reset = PinnedLaunchReset.reset(items)
        let byID = Dictionary(uniqueKeysWithValues: reset.map { ($0.id, $0) })
        #expect(Set(byID.keys) == [pin.id, fav.id, inFolder.id], "only the tabs that change come back")
        #expect(byID[pin.id]?.tab?.url == "https://mail.example/")
        #expect(byID[pin.id]?.tab?.savedTitle == "Inbox", "the pinned page's own name comes back with it")
        #expect(byID[fav.id]?.tab?.url == "https://cal.example/", "a Favorite too")
        #expect(byID[inFolder.id]?.tab?.url == "https://docs.example/", "a pinned tab in a folder too")
        #expect(byID[pin.id]?.tab?.savedURL == "https://mail.example/", "the pinned URL itself never changes")
    }

    /// Off by default (Arc keeps every pinned tab where it was left), saved, reported, and found by Settings search.
    @Test func resetPinnedTabsOnLaunchIsOffByDefaultAndSaved() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.resetPinnedTabsOnLaunch)
        #expect(!AppSettings().resetPinnedTabsOnLaunch)
        var on = AppSettings()
        on.resetPinnedTabsOnLaunch = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).resetPinnedTabsOnLaunch)
        #expect(UsageStats.reportedSettings.contains("resetPinnedTabsOnLaunch"))
        #expect(SettingsIndex.entries.contains { $0.title == "Reset pinned tabs when Cra opens" && $0.page == .behavior })
    }
}
