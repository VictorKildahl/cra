import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs & Links ▸ "Show Favorites in dragged-out windows" (#2589): a window made by dragging a tab out looks up
/// the Favorites of the space the tab came from. Not in Arc, so it is off by default.
struct DraggedOutFavoritesTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func source(profile: UUID? = nil) -> Space {
        Space(id: UUID(), title: "Home", emoji: "🏠", theme: BlankWindow.theme, favoritesContainerID: UUID(), pinnedContainerID: UUID(),
              todayContainerID: UUID(), createdAt: date, profileID: profile)
    }

    private func window(from space: Space?, profile: UUID? = nil) -> Space {
        var s = BlankWindow.space(window: UUID(), at: date, profileID: profile).space
        s.tornOffFromSpaceID = space?.id
        return s
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2589"))
    func aDraggedOutWindowShowsItsSpacesFavoritesOnlyWhenAsked() {
        let home = source(), torn = window(from: home)
        #expect(BlankWindow.shownFavorites(of: torn, enabled: true, shared: false, source: home, lists: []) == home.favoritesContainerID)
        #expect(BlankWindow.shownFavorites(of: torn, enabled: false, shared: false, source: home, lists: []) == nil, "off, as in Arc")
        // A Blank Window from ⌃⌘N came from no space's tab, and a space of the sidebar has its own.
        #expect(BlankWindow.shownFavorites(of: window(from: nil), enabled: true, shared: false, source: nil, lists: []) == nil)
        #expect(BlankWindow.shownFavorites(of: home, enabled: true, shared: false, source: home, lists: []) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2589"))
    func aSpaceThatIsGoneOrOnAnotherProfileShowsNone() {
        let home = source(), work = UUID()
        #expect(BlankWindow.shownFavorites(of: window(from: home), enabled: true, shared: false, source: nil, lists: []) == nil)
        #expect(BlankWindow.shownFavorites(of: window(from: home), enabled: true, shared: false, source: source(), lists: []) == nil)
        #expect(BlankWindow.shownFavorites(of: window(from: home, profile: work), enabled: true, shared: false, source: home, lists: []) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2589"))
    func sharedFavoritesAreTheWindowsProfiles() {
        let work = UUID(), mine = ProfileFavorites(profileID: nil, containerID: UUID()), works = ProfileFavorites(profileID: work, containerID: UUID())
        let home = source()
        #expect(BlankWindow.shownFavorites(of: window(from: home), enabled: true, shared: true, source: home, lists: [works, mine]) == mine.containerID)
        #expect(BlankWindow.shownFavorites(of: window(from: home, profile: work), enabled: true, shared: true, source: nil, lists: [mine, works])
                == works.containerID)
        #expect(BlankWindow.shownFavorites(of: window(from: home, profile: UUID()), enabled: true, shared: true, source: home, lists: [mine]) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2589"))
    func aClickGoesBackToTheTabItOpened() {
        let mail = UUID(), video = UUID(), a = UUID(), b = UUID(), c = UUID(), page = "https://mail.test/"
        let tabs = [(id: a, url: page), (id: b, url: "https://mail.test/inbox/7"), (id: c, url: page)]
        #expect(BlankWindow.openTab(for: mail, page: page, tabs: tabs, openedFrom: [b: mail]) == b, "its own tab, wherever it went")
        #expect(BlankWindow.openTab(for: mail, page: page, tabs: tabs, openedFrom: [a: video]) == c, "not another Favorite's tab")
        #expect(BlankWindow.openTab(for: mail, page: page, tabs: tabs, openedFrom: [:]) == a, "after a relaunch, by address")
        #expect(BlankWindow.openTab(for: mail, page: page, tabs: [tabs[1]], openedFrom: [:]) == nil, "a new tab")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2589"))
    func theSettingIsOffAndSurvivesSavingAndSync() throws {
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!AppSettings().favoritesInDraggedOutWindows && !older.favoritesInDraggedOutWindows)
        var on = older
        on.favoritesInDraggedOutWindows = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        #expect(saved.favoritesInDraggedOutWindows && older.applyingSynced(saved).favoritesInDraggedOutWindows)
        #expect(UsageStats.reportedSettings.contains("favoritesInDraggedOutWindows"))
        #expect(SettingsSearch.results(for: "dragged-out").first?.title == "Show Favorites in dragged-out windows")
    }

    /// sidebar.json: the space a window's tab came from is saved with it; one without it is written as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2589"))
    func theWindowRemembersWhereItsTabCameFrom() throws {
        let home = source(), torn = window(from: home)
        #expect(try JSONDecoder().decode(Space.self, from: JSONEncoder().encode(torn)) == torn)
        let plain = try JSONEncoder().encode(window(from: nil))
        #expect(!String(decoding: plain, as: UTF8.self).contains("tornOffFromSpaceID"))
    }
}
