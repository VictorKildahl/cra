import CraCore
import Foundation
import Testing

/// A tab's back and forward list across a relaunch, as in Arc (GitHub #273).
struct PageHistoryTests {
    private let saved = PageHistory(engine: .chromium, url: "https://example.com/b", state: Data([1, 2, 3]),
                                    savedAt: Date(timeIntervalSince1970: 0))

    /// After a relaunch the tab's page opens with its history: Back goes to the page before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/273"))
    func aTabStillOnItsPageOpensWithItsHistory() {
        #expect(saved.restores(into: .chromium, at: "https://example.com/b"))
    }

    /// History that ends elsewhere, or that the other engine wrote, isn't put back.
    @Test(.bug("https://github.com/crabrowser/cra/issues/273"))
    func aTabThatMovedOnOrChangedEngineStartsFresh() {
        #expect(!saved.restores(into: .chromium, at: "https://example.com/"))
        #expect(!saved.restores(into: .webKit, at: "https://example.com/b"))
        var empty = saved
        empty.state = Data()
        #expect(!empty.restores(into: .chromium, at: "https://example.com/b"))
    }

    /// ⌘W on a pinned tab on its pinned page drops the list that ends there, so the page loads from the server when the
    /// tab is clicked again, as in Arc, and not from Chromium's cache as a restored page does. One that ends on the page
    /// the tab had gone on to stays, for ⇧⌘T (#566).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1476"))
    func aPinnedTabClosedOnItsPinnedPageForgetsItsHistory() {
        #expect(saved.goesWithPinnedClose(home: "https://example.com/b"))
        #expect(!saved.goesWithPinnedClose(home: "https://example.com/"))
        var webKit = saved
        webKit.engine = .webKit
        #expect(webKit.goesWithPinnedClose(home: "https://example.com/b"))
    }

    /// A tab on one of Chromium's own pages loads its address and starts fresh. Cra 0.1.38 crashed
    /// at every launch when the selected tab was chrome://settings/privacy with a saved list:
    /// Chromium builds such a page's WebUI while the list is restored, before the browser is ready.
    @Test func aChromiumOwnPageStartsFresh() {
        for url in ["chrome://settings/privacy", "chrome://extensions", "chrome-untrusted://print/", "devtools://devtools/bundled/inspector.html"] {
            var own = saved
            own.url = url
            #expect(!own.restores(into: .chromium, at: url), "\(url)")
        }
        var extensionPage = saved
        extensionPage.url = "chrome-extension://abcdefghijklmnopabcdefghijklmnop/options.html"
        #expect(extensionPage.restores(into: .chromium, at: extensionPage.url))
    }

    /// Sidebar tabs keep theirs, and so do the 25 latest closed tabs, for ⇧⌘T.
    @Test(.bug("https://github.com/crabrowser/cra/issues/273"))
    func closedTabsKeepTheirsForReopening() {
        let open = UUID()
        let archive = (0..<30).map { _ in UUID() }
        let kept = PageHistory.kept(sidebarTabs: [open], archive: archive)
        #expect(kept.contains(open) && kept.isSuperset(of: archive.prefix(25)) && kept.isDisjoint(with: archive.suffix(5)))
    }

    /// Tabs auto-archived as Cra opens keep theirs, and so do the 25 closed before the launch.
    @Test(.bug("https://github.com/crabrowser/cra/pull/2408"))
    func tabsArchivedAtLaunchLeaveTheOlderOnesTheirPlaces() {
        let atLaunch = (0..<30).map { _ in UUID() }, before = (0..<30).map { _ in UUID() }
        let kept = PageHistory.kept(sidebarTabs: [], launchTabs: Set(atLaunch), archive: atLaunch + before)
        #expect(kept.isSuperset(of: atLaunch))
        #expect(kept.isSuperset(of: before.prefix(25)) && kept.isDisjoint(with: before.suffix(5)))
    }

    /// A page nudged under 100 pt opens at the top; a real scroll is put back.
    @Test(.bug("https://github.com/crabrowser/cra/issues/656"))
    func aSmallScrollOpensAtTheTop() {
        #expect(!saved.restoresAtTop, "a file from before the scroll was kept")
        var small = saved
        small.scrollY = 99
        #expect(small.restoresAtTop)
        small.scrollY = 100
        #expect(!small.restoresAtTop)
        small.scrollY = 240
        #expect(!small.restoresAtTop)
        small.scrollY = nil
        #expect(!small.restoresAtTop)
    }

    /// The file round-trips (PageHistory/<tab id>.json).
    @Test func savesAndLoads() throws {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        #expect(try d.decode(PageHistory.self, from: e.encode(saved)) == saved)
        var scrolled = saved
        scrolled.scrollY = 42
        #expect(try d.decode(PageHistory.self, from: e.encode(scrolled)) == scrolled)
    }
}
