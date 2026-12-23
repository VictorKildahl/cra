import CraCore
import Foundation
import Testing

struct PinnedTabOpeningTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2420"))
    func onlyPlainClicksOnPinnedTabsOpenTheSavedPage() {
        let pinned = SidebarItem.container(.pinned(spaceID: UUID()))
        let today = SidebarItem.container(.today(spaceID: UUID()))
        let favorites = SidebarItem.container(.favorites(spaceID: UUID()))
        let folder = SidebarItem.folder("Work", parent: pinned.id)
        var pin = SidebarItem.tab("https://example.com/saved", title: "Saved", parent: folder.id)
        var tab = pin.tab!
        tab.url = "https://example.com/away"
        pin.data = .tab(tab)
        let loose = SidebarItem.tab("https://example.com/today", parent: today.id)
        let favorite = SidebarItem.tab("https://example.com/favorite", parent: favorites.id)
        let empty = SidebarItem.tab("", parent: pinned.id)
        let items = Dictionary(uniqueKeysWithValues: [pinned, today, favorites, folder, pin, loose, favorite, empty].map { ($0.id, $0) })

        for enabled in [false, true] {
            for modified in [false, true] {
                #expect(PinnedTabOpening.todayURL(for: pin.id, enabled: enabled, modified: modified, item: { items[$0] })
                        == (enabled && !modified ? "https://example.com/saved" : nil))
            }
        }
        for id in [folder.id, loose.id, favorite.id, empty.id, UUID()] {
            #expect(PinnedTabOpening.todayURL(for: id, enabled: true, item: { items[$0] }) == nil)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2420"))
    func folderTabsKeepNestedOrderAndDuplicateSavedURLs() {
        let pinned = SidebarItem.container(.pinned(spaceID: UUID()))
        var folder = SidebarItem.folder("Work", parent: pinned.id)
        var nested = SidebarItem.folder("Nested", parent: folder.id)
        let first = SidebarItem.tab("https://example.com/first", parent: folder.id)
        var split = SidebarItem.split(parent: nested.id)
        let second = SidebarItem.tab("https://example.com/second", parent: split.id)
        let duplicate = SidebarItem.tab("https://example.com/first", parent: folder.id)
        let empty = SidebarItem.tab("", parent: folder.id)
        let today = SidebarItem.container(.today(spaceID: UUID()))
        var outside = SidebarItem.folder("Today", parent: today.id)
        outside.children = [first.id]
        folder.children = [first.id, nested.id, empty.id, duplicate.id]
        nested.children = [split.id]
        split.children = [second.id]
        let items = Dictionary(uniqueKeysWithValues: [pinned, folder, nested, split, first, second, duplicate, empty, today, outside].map { ($0.id, $0) })

        #expect(PinnedTabOpening.folderTabs(folder.id, item: { items[$0] }).map(\.id) == [first.id, second.id, duplicate.id])
        #expect(PinnedTabOpening.folderTabs(nested.id, item: { items[$0] }).map(\.id) == [second.id])
        for id in [first.id, outside.id, pinned.id, UUID()] {
            #expect(PinnedTabOpening.folderTabs(id, item: { items[$0] }).isEmpty)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2420"))
    func malformedAncestryAndCyclesDoNotLoop() {
        var folder = SidebarItem.folder("Cycle", parent: nil)
        folder.parentID = folder.id
        #expect(!PinnedTabOpening.isInPinned(folder.id, item: { $0 == folder.id ? folder : nil }))

        let pinned = SidebarItem.container(.pinned(spaceID: UUID()))
        folder.parentID = pinned.id
        folder.children = [folder.id, UUID()]
        let items = [pinned.id: pinned, folder.id: folder]
        #expect(PinnedTabOpening.folderTabs(folder.id, item: { items[$0] }).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2420"))
    func settingDefaultsOffAndRoundTrips() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.openPinnedTabsInToday)
        var settings = AppSettings()
        settings.openPinnedTabsInToday = true
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: saved).openPinnedTabsInToday)
        #expect(SettingsIndex.entries.contains { $0.title == "Open pinned tabs in Today" })
    }
}
