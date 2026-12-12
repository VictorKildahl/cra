import Testing
@testable import CraCore

/// A pinned tab away from its page showed the pinned page's title after a link took it to a page without one
/// (MetaMmodern, #1560): the page's own title decides once it has loaded.
struct PageTitleAfterLoadTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1560"))
    func aPageWithoutATitleDropsThePagesBefore() {
        #expect(PageTitleAfterLoad.title(document: "", saved: "Pinned home") == "")
        #expect(PageTitleAfterLoad.title(document: "  ", saved: "Pinned home") == "")
        // A page with the same title as the one before: nothing changes.
        #expect(PageTitleAfterLoad.title(document: "Inbox", saved: "Inbox") == nil)
        #expect(PageTitleAfterLoad.title(document: "New page", saved: "Pinned home") == "New page")
        #expect(PageTitleAfterLoad.title(document: nil, saved: "Pinned home") == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1560"))
    func onlyAPageThatToldNothingIsAsked() {
        #expect(PageTitleAfterLoad.asks(titleSinceDocumentStarted: false, errorPage: false))
        #expect(!PageTitleAfterLoad.asks(titleSinceDocumentStarted: true, errorPage: false))
        // An error page keeps the last page's name, as in Arc (ErrorPageTitle).
        #expect(!PageTitleAfterLoad.asks(titleSinceDocumentStarted: false, errorPage: true))
    }
}
