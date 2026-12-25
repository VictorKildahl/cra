import Foundation
import Testing
@testable import CraCore

struct MobileLinkMenuTests {
    /// Arc Search's help centre: touch and hold a link, "Open in New Tab" or "Open in Background
    /// Tab"; Victor added "Open in Incognito" (#572). The other rows' words and the order are Arc
    /// Search's, from its menu's screenshot (#2269).
    @Test(.bug("https://github.com/crabrowser/cra/issues/572"), .bug("https://github.com/crabrowser/cra/issues/2269"))
    func aLinkOpensInANewABackgroundOrAnIncognitoTab() {
        let titles = MobileLinkMenu.items(incognito: false).map(\.title)
        #expect(titles == ["Open Link", "Open in New Tab", "Open in Background Tab", "Open in Incognito", "Download Linked File", "Copy Link", "Share Link"])
    }

    /// Arc Search's symbols, on the left of each row: compass, tab plus, badged tab, chain, paper plane.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2269")) func theRowsCarryArcSearchsSymbols() {
        let symbols = MobileLinkMenu.items(incognito: false).map(\.symbol)
        #expect(symbols == ["safari", "plus.square.on.square", "square.badge.plus", "eyes", "arrow.down.circle", "link", "paperplane"])
    }

    /// The header is the link's address as Arc Search writes it: no scheme, no www., no lone slash.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2269")) func theHeaderIsTheLinksShortAddress() {
        #expect(MobileLinkMenu.header(for: "https://www.iana.org/help/example-domains") == "iana.org/help/example-domains")
        #expect(MobileLinkMenu.header(for: "https://example.com/") == "example.com")
        #expect(MobileLinkMenu.header(for: "http://example.com:8080/a/?q=1#top") == "example.com:8080/a/?q=1#top")
        #expect(MobileLinkMenu.header(for: "https://user:pw@www.example.com/x") == "example.com/x")
        #expect(MobileLinkMenu.header(for: "mailto:a@example.com") == "mailto:a@example.com")
        #expect(MobileLinkMenu.header(for: "data:text/html,hi") == "data:text/html,hi")
    }

    /// The panel goes under the link when it fits, over it when it doesn't, and otherwise as low
    /// as the screen allows; across, centred on the link and kept on screen.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2269")) func thePanelSitsByTheLinkOnScreen() {
        let safe = CGRect(x: 0, y: 62, width: 402, height: 780)
        let size = CGSize(width: MobileLinkMenu.width, height: 320)
        let m = MobileLinkMenu.screenMargin, gap = MobileLinkMenu.linkGap
        // A link near the top: under it, centred on it.
        let high = CGRect(x: 150, y: 200, width: 100, height: 20)
        #expect(MobileLinkMenu.frame(size: size, link: high, safe: safe) == CGRect(x: 72, y: 220 + gap, width: 256, height: 320))
        // A link near the bottom: over it.
        let low = CGRect(x: 150, y: 700, width: 100, height: 20)
        #expect(MobileLinkMenu.frame(size: size, link: low, safe: safe).maxY == 700 - gap)
        // At the left edge: kept on screen.
        let left = CGRect(x: 0, y: 200, width: 40, height: 20)
        #expect(MobileLinkMenu.frame(size: size, link: left, safe: safe).minX == m)
        // A link in the middle of a short screen: neither fits, so as low as it goes.
        let short = CGRect(x: 0, y: 62, width: 402, height: 400)
        let middle = CGRect(x: 150, y: 250, width: 100, height: 20)
        #expect(MobileLinkMenu.frame(size: size, link: middle, safe: short).maxY == short.maxY - m)
    }

    /// On a private page every new tab is private already: no "Open in Incognito", and a
    /// background tab waits in the private session (`aPrivateBackgroundTabWaitsUntilSeen`).
    @Test(.bug("https://github.com/crabrowser/cra/issues/572")) func anIncognitoPageOpensLinksPrivately() {
        let titles = MobileLinkMenu.items(incognito: true).map(\.title)
        #expect(titles == ["Open Link", "Open in New Tab", "Open in Background Tab", "Download Linked File", "Copy Link", "Share Link"])
    }

    /// A PDF opens as a page on the phone, so its link has a download row; a link to no web address has nothing to fetch.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/2670")) func aWebLinkCanBeDownloaded() throws {
        for address in ["https://example.com/report.pdf", "HTTP://example.com/", "http://127.0.0.1:8080/a"] {
            #expect(MobileLinkMenu.downloads(try #require(URL(string: address))), "\(address)")
        }
        for address in ["data:text/html,hi", "mailto:a@example.com", "tel:123", "blob:https://example.com/1", "https:///a"] {
            #expect(!MobileLinkMenu.downloads(try #require(URL(string: address))), "\(address)")
        }
        #expect(MobileLinkMenu.items(incognito: false, downloads: true).contains(.download))
        #expect(MobileLinkMenu.items(incognito: false, downloads: false).map(\.title)
            == ["Open Link", "Open in New Tab", "Open in Background Tab", "Open in Incognito", "Copy Link", "Share Link"])
    }

    /// A tab opened in the background joins the end of the row and the page on screen stays.
    @Test(.bug("https://github.com/crabrowser/cra/issues/572")) func aBackgroundTabJoinsTheRowUnseen() {
        let shown = MobileTab(url: "https://one.example/", lastActive: .distantPast)
        var document = MobileTabsDocument(tabs: [shown], selected: shown.id)
        let later = MobileTab(url: "https://two.example/", lastActive: .distantPast)
        document.add(later)
        #expect(document.selected == shown.id)
        #expect(document.rowTabs.map(\.id) == [shown.id, later.id])
    }

    /// A private tab opened in the background joins the tab row like any tab and stays there,
    /// seen or not, private browsing left or not.
    @Test(.bug("https://github.com/crabrowser/cra/issues/572")) func aPrivateBackgroundTabStaysInTheRow() {
        let normal = MobileTab(url: "https://normal.example/", lastActive: .distantPast)
        let secret = MobileTab(url: "https://secret.example/", lastActive: .distantPast, isIncognito: true)
        var document = MobileTabsDocument(tabs: [normal, secret], selected: secret.id)
        let first = MobileTab(url: "https://later.example/1", lastActive: .distantPast, isIncognito: true)
        let second = MobileTab(url: "https://later.example/2", lastActive: .distantPast, isIncognito: true)
        document.addInBackground(first)
        document.addInBackground(second)
        #expect(document.selected == secret.id)
        #expect(document.rowTabs.map(\.id) == [normal.id, secret.id, first.id, second.id])
        document.select(first.id, now: .distantFuture)
        document.select(normal.id, now: .distantFuture)
        #expect(document.rowTabs.map(\.id) == [normal.id, secret.id, first.id, second.id])
    }

    /// A normal tab opened in the background is in the row like any other, private or not.
    @Test(.bug("https://github.com/crabrowser/cra/issues/572")) func aNormalBackgroundTabIsInTheRow() {
        let shown = MobileTab(url: "https://one.example/", lastActive: .distantPast)
        var document = MobileTabsDocument(tabs: [shown], selected: shown.id)
        let later = MobileTab(url: "https://two.example/", lastActive: .distantPast)
        document.addInBackground(later)
        #expect(document.rowTabs.map(\.id) == [shown.id, later.id])
        #expect(document.rowTabs.map(\.id) == [shown.id, later.id])
    }
}

struct MobileAddressEditTests {
    /// The page menu's address opens the search sheet with the page's address in it (#572).
    @Test(.bug("https://github.com/crabrowser/cra/issues/572")) func theAddressIsThePagesOwn() {
        #expect(MobileAddressEdit.text(tabAddress: "https://example.com/", pageAddress: "https://example.com/a?b=c") == "https://example.com/a?b=c")
        // Not loaded yet: the tab's address.
        #expect(MobileAddressEdit.text(tabAddress: "https://example.com/", pageAddress: nil) == "https://example.com/")
        #expect(MobileAddressEdit.text(tabAddress: "", pageAddress: "about:blank") == "")
    }

    /// A Browse for Me page has no address of its own: its question is what gets edited.
    @Test(.bug("https://github.com/crabrowser/cra/issues/572")) func aBrowseForMePageEditsItsQuestion() {
        let address = MobileBrowseForMe.tabAddress(query: "pizza ovens")
        #expect(MobileAddressEdit.text(tabAddress: address, pageAddress: "about:blank") == "pizza ovens")
    }

    /// Editing the address loads in the same tab; + opens a new one. A sheet switched to the other
    /// side of incognito than the tab can't load there (its private data store is fixed), so it
    /// opens a new tab.
    @Test(.bug("https://github.com/crabrowser/cra/issues/572")) func anEditedAddressStaysInItsTab() {
        #expect(MobileAddressEdit.target(editing: true, tabIsIncognito: false, sheetIsIncognito: false) == .currentTab)
        #expect(MobileAddressEdit.target(editing: true, tabIsIncognito: true, sheetIsIncognito: true) == .currentTab)
        #expect(MobileAddressEdit.target(editing: false, tabIsIncognito: false, sheetIsIncognito: false) == .newTab)
        #expect(MobileAddressEdit.target(editing: true, tabIsIncognito: false, sheetIsIncognito: true) == .newTab)
        #expect(MobileAddressEdit.target(editing: true, tabIsIncognito: true, sheetIsIncognito: false) == .newTab)
    }
}
