import CraCore
import Foundation
import Testing

/// A tab whose page failed to load saved the error page's title, the failed page's host ("127.0.0.1"), as its name in
/// sidebar.json (5 Dec 2026). Arc keeps the saved title of the last page that loaded.
struct ErrorPageTitleTests {
    /// The page loads, a reload fails, then it loads again, in the order both engines report it: another page starts,
    /// the load fails, then the error page sets its title. The tab keeps the page's name through the failure, a pinned
    /// tab its home's name too, and takes the page's own title again once it loads.
    @Test func aFailedLoadKeepsTheLastGoodPagesTitle() {
        var tab = TabData(url: "http://127.0.0.1:8497/page.html"), titles = ErrorPageTitle()
        func pageSets(_ title: String) {
            if titles.namesTab { tab.noteTitle(title, pinned: true) }
        }
        pageSets("A page")
        titles.leaves()
        titles.failed()
        pageSets("127.0.0.1")
        #expect(tab.savedTitle == "A page" && tab.homeTitle == "A page")
        titles.leaves()
        pageSets("A page, loaded again")
        #expect(tab.savedTitle == "A page, loaded again" && tab.homeTitle == "A page, loaded again")
    }

    /// A tab that never loaded a page saves no title from its error page: its row shows the address's host, as it did.
    @Test func aTabThatNeverLoadedShowsTheHost() {
        var tab = TabData(url: "http://127.0.0.1:9/?n=gone"), titles = ErrorPageTitle()
        titles.failed()
        if titles.namesTab { tab.noteTitle("127.0.0.1", pinned: false) }
        #expect(tab.savedTitle == "")
        #expect(SidebarItem.tab(tab.url, title: tab.savedTitle, parent: nil).displayTitle == "127.0.0.1")
    }
}
