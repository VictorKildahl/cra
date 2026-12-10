import Foundation
import Testing
@testable import CraCore

/// Settings ▸ General ▸ "Show loaded tabs in closed folders" (Cra's own, not in Arc, Discussion #1031): a closed folder or
/// group keeps every loaded tab inside it in sight, not only the peeked ones (`FolderPeek.shown`).
struct ClosedFolderLoadedTabsTests {
    // A closed folder holding a, b, c and, in a folder inside it, d: b is the open tab (peeked), a and d have loaded pages,
    // c has none, and e is loaded but in another folder.
    let inside = ["a", "b", "c", "d"]
    let peeked = ["b"]
    let loaded: Set<String> = ["a", "d", "e"]

    /// On: the peeked tab and every loaded one inside, in sidebar order, each once; a tab with no page stays inside.
    @Test func onKeepsThePeekedAndEveryLoadedTabInSidebarOrder() {
        #expect(FolderPeek.shown(peeked: peeked, showsLoaded: true, isLoaded: loaded.contains, tabsInside: { inside }) == ["a", "b", "d"])
        #expect(FolderPeek.shown(peeked: ["a"], showsLoaded: true, isLoaded: loaded.contains, tabsInside: { inside }) == ["a", "d"],
                "a tab both peeked and loaded is listed once")
        #expect(FolderPeek.shown(peeked: [String](), showsLoaded: true, isLoaded: loaded.contains, tabsInside: { inside }) == ["a", "d"],
                "with the open tab elsewhere the loaded ones still stay")
        #expect(FolderPeek.shown(peeked: peeked, showsLoaded: true, isLoaded: { _ in false }, tabsInside: { inside }) == ["b"],
                "with nothing loaded, or every page put to sleep, only the peeked tab")
    }

    /// Off, as in Arc: only the peeked tabs, whatever is loaded, and the folder's tabs aren't read.
    @Test func offKeepsOnlyThePeekedTabs() {
        #expect(FolderPeek.shown(peeked: peeked, showsLoaded: false, isLoaded: loaded.contains,
                                 tabsInside: { Issue.record("read while off"); return inside }) == ["b"])
        #expect(FolderPeek.shown(peeked: [String](), showsLoaded: false, isLoaded: loaded.contains, tabsInside: { inside }).isEmpty)
    }

    /// Off by default (Arc), kept, merged from another Mac, reported like every switch, and found by Settings search.
    @Test func showLoadedTabsInClosedFoldersIsOffByDefaultAndSaved() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.showLoadedTabsInClosedFolders)
        #expect(!AppSettings().showLoadedTabsInClosedFolders)
        var on = AppSettings()
        on.showLoadedTabsInClosedFolders = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).showLoadedTabsInClosedFolders)
        #expect(SettingsMerge.merge(base: AppSettings(), local: AppSettings(), remote: on).showLoadedTabsInClosedFolders)
        #expect(UsageStats.reportedSettings.contains("showLoadedTabsInClosedFolders"))
        #expect(SettingsIndex.entries.contains { $0.title == "Show loaded tabs in closed folders" && $0.tab == .advanced })
    }
}
