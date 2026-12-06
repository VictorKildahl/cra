import CraCore
import Foundation
import Testing

/// A tab whose page failed to load saved the error page's title, the failed page's host ("127.0.0.1"), as its name in
/// sidebar.json (5 Dec 2026). Arc's row shows the host while the error page shows, and Arc keeps the saved title of
/// the last page that loaded.
struct ErrorPageTitleTests {
    /// One tab as BrowserManager reports its page to SidebarStore.
    private struct Tab {
        var item: SidebarItem
        var titles = ErrorPageTitle()
        let pinned: Bool

        init(_ url: String, pinned: Bool) {
            item = SidebarItem.tab(url, parent: nil)
            self.pinned = pinned
        }

        mutating func starts() { titles.leaves() }

        mutating func commits() {
            titles.committed()
            if titles.namesTab { item.errorPageTitle = nil }
        }

        mutating func fails(_ url: String) {
            titles.failed()
            item.notePageTitle(ErrorPageTitle.title(failedURL: url), errorPage: true, pinned: pinned)
        }

        mutating func pageSets(_ title: String) {
            item.notePageTitle(title, errorPage: !titles.namesTab, pinned: pinned)
        }

        /// The item as sidebar.json keeps it: encoded and read back, as a relaunch does.
        func saved() throws -> SidebarItem {
            try JSONDecoder().decode(SidebarItem.self, from: JSONEncoder().encode(item))
        }
    }

    /// The page loads, a reload fails, then it loads again, in Chromium's order: another page starts, the error page
    /// commits, the load fails, then the error page sets its title. The row shows the host while the error page shows;
    /// the saved title, a pinned tab's home name too, keeps the page's. Once another page commits the row shows the
    /// saved title, and the page's own title names the tab again.
    @Test func aFailedLoadShowsTheHostAndSavesTheLastGoodPagesTitle() throws {
        var tab = Tab("http://127.0.0.1:8497/page.html", pinned: true)
        tab.pageSets("A page")
        tab.starts()
        tab.commits()
        tab.fails("http://127.0.0.1:8497/page.html")
        tab.pageSets("127.0.0.1")
        #expect(tab.item.displayTitle == "127.0.0.1")
        #expect(tab.item.tab?.savedTitle == "A page" && tab.item.tab?.homeTitle == "A page")
        #expect(try tab.saved().displayTitle == "A page")
        tab.starts()
        tab.commits()
        #expect(tab.item.displayTitle == "A page")
        tab.pageSets("A page, loaded again")
        #expect(tab.item.displayTitle == "A page, loaded again")
        #expect(tab.item.tab?.savedTitle == "A page, loaded again" && tab.item.tab?.homeTitle == "A page, loaded again")
    }

    /// Chrome loads a failed page again 1 s, 5 s and 30 s after its error page shows (NetErrorAutoReloader), and gives
    /// that load up when it fails the same way: another page starts, nothing commits, and the error page stays. That
    /// start ended the error page, so the row showed the saved title again while the error page showed (6 Dec 2026).
    @Test func chromesRetryOfTheFailedPageKeepsTheErrorPage() {
        var titles = ErrorPageTitle()
        titles.leaves()
        titles.failed()
        titles.leaves()
        #expect(!titles.namesTab)
    }

    /// The same, with the row: after Chrome's retry the row still shows the host, and a title the error page sets
    /// still doesn't name the tab.
    @Test func theRowShowsTheHostThroughChromesRetries() {
        var tab = Tab("http://127.0.0.1:47199/?n=refused", pinned: false)
        tab.pageSets("A page")
        tab.starts()
        tab.commits()
        tab.fails("http://127.0.0.1:47199/?n=refused")
        tab.pageSets("127.0.0.1")
        tab.starts()
        #expect(tab.item.displayTitle == "127.0.0.1")
        tab.pageSets("127.0.0.1")
        #expect(tab.item.tab?.savedTitle == "A page")
    }

    /// An error page after another one on the same host sets no title: the engine reports none that it reported last.
    /// The row shows the host from the failure.
    @Test func aSecondErrorPageOnTheSameHostShowsTheHost() {
        var tab = Tab("http://127.0.0.1:47199/?n=refused", pinned: false)
        tab.pageSets("A page")
        tab.starts()
        tab.commits()
        tab.fails("http://127.0.0.1:47199/?n=refused")
        tab.pageSets("127.0.0.1")
        tab.starts()
        tab.commits()
        tab.fails("http://127.0.0.1:9/?n=gone")
        #expect(tab.item.displayTitle == "127.0.0.1")
        #expect(tab.item.tab?.savedTitle == "A page")
    }

    /// Safari's engine reports the failure first, then commits its own error page with no start of its own
    /// (WebKitBrowser.failed): that commit keeps the error page, and its title shows in the row only.
    @Test func safarisErrorPageCommitsAfterTheFailure() {
        var tab = Tab("http://localhost:8497/page.html", pinned: false)
        tab.pageSets("A page")
        tab.starts()
        tab.fails("http://localhost:8497/page.html")
        tab.commits()
        tab.pageSets("localhost")
        #expect(tab.item.displayTitle == "localhost")
        #expect(tab.item.tab?.savedTitle == "A page")
        tab.starts()
        tab.commits()
        tab.pageSets("A page")
        #expect(tab.item.displayTitle == "A page" && tab.item.errorPageTitle == nil)
    }

    /// A tab that never loaded a page saves no title from its error page: its row shows the host, and after a relaunch
    /// the address's host, as it did.
    @Test func aTabThatNeverLoadedShowsTheHostAndSavesNoTitle() throws {
        var tab = Tab("http://127.0.0.1:9/?n=gone", pinned: false)
        tab.starts()
        tab.commits()
        tab.fails("http://127.0.0.1:9/?n=gone")
        tab.pageSets("127.0.0.1")
        #expect(tab.item.displayTitle == "127.0.0.1")
        #expect(tab.item.tab?.savedTitle == "")
        #expect(try tab.saved().displayTitle == "127.0.0.1")
    }

    /// The error page's title, as Chromium's: the host of a web address, as people read it, or the whole address.
    @Test func theErrorPagesTitleIsTheHost() {
        #expect(ErrorPageTitle.title(failedURL: "http://127.0.0.1:9/?n=gone") == "127.0.0.1")
        #expect(ErrorPageTitle.title(failedURL: "https://xn--90afbaegsvtbbvj3lm.xn--p1ai/a") == "мысдобройодежды.рф")
        #expect(ErrorPageTitle.title(failedURL: "file:///tmp/gone.html") == "file:///tmp/gone.html")
    }
}
