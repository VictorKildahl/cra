import CraCore
import Foundation
import Testing

/// A tab whose page failed to load saved the error page's title, the failed page's host ("127.0.0.1"), as its name in
/// sidebar.json (5 Dec 2026). Arc's row shows the host while the error page shows, and Arc keeps the saved title of
/// the last page that loaded.
struct ErrorPageTitleTests {
    /// The item as sidebar.json keeps it: encoded and read back, as a relaunch does.
    private func saved(_ item: SidebarItem) throws -> SidebarItem {
        try JSONDecoder().decode(SidebarItem.self, from: JSONEncoder().encode(item))
    }

    /// The page loads, a reload fails, then it loads again, in the order both engines report it: another page starts,
    /// the load fails, then the error page sets its title. The row shows the host while the error page shows; the saved
    /// title, a pinned tab's home name too, keeps the page's. Once another page starts the row shows the saved title,
    /// and the page's own title names the tab again.
    @Test func aFailedLoadShowsTheHostAndSavesTheLastGoodPagesTitle() throws {
        var item = SidebarItem.tab("http://127.0.0.1:8497/page.html", parent: nil), titles = ErrorPageTitle()
        func pageSets(_ title: String) {
            item.notePageTitle(title, errorPage: !titles.namesTab, pinned: true)
        }
        pageSets("A page")
        titles.leaves()
        titles.failed()
        pageSets("127.0.0.1")
        #expect(item.displayTitle == "127.0.0.1")
        #expect(item.tab?.savedTitle == "A page" && item.tab?.homeTitle == "A page")
        #expect(try saved(item).displayTitle == "A page")
        titles.leaves()
        item.errorPageTitle = nil
        #expect(item.displayTitle == "A page")
        pageSets("A page, loaded again")
        #expect(item.displayTitle == "A page, loaded again")
        #expect(item.tab?.savedTitle == "A page, loaded again" && item.tab?.homeTitle == "A page, loaded again")
    }

    /// A tab that never loaded a page saves no title from its error page: its row shows the host, and after a relaunch
    /// the address's host, as it did.
    @Test func aTabThatNeverLoadedShowsTheHostAndSavesNoTitle() throws {
        var item = SidebarItem.tab("http://127.0.0.1:9/?n=gone", parent: nil), titles = ErrorPageTitle()
        titles.failed()
        item.notePageTitle("127.0.0.1", errorPage: !titles.namesTab, pinned: false)
        #expect(item.displayTitle == "127.0.0.1")
        #expect(item.tab?.savedTitle == "")
        #expect(try saved(item).displayTitle == "127.0.0.1")
    }
}
