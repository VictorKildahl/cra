import Testing
@testable import CraCore

@Suite struct WebKitPageMenuTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2209"))
    func pageMenuIsArcs() {
        let titles = WebKitPageMenu.groups.map { $0.map(\.title) }
        #expect(titles == [["Back", "Forward", "Reload"], ["Save As…", "Print…"], ["View Page Source", "Inspect"]])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2209"))
    func onlyThePagesOwnMenuChanges() {
        #expect(WebKitPageMenu.isPageMenu(identifiers: ["WKMenuItemIdentifierReload", ""]))
        #expect(WebKitPageMenu.isPageMenu(identifiers: ["WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierReload"]))
        #expect(WebKitPageMenu.isPageMenu(identifiers: ["WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierGoForward",
                                                        "WKMenuItemIdentifierStop"]))
        // A link's, a selection's and an unknown row's menus stay WebKit's; so does an empty one.
        #expect(!WebKitPageMenu.isPageMenu(identifiers: ["WKMenuItemIdentifierOpenLinkInNewWindow", "WKMenuItemIdentifierCopyLink"]))
        #expect(!WebKitPageMenu.isPageMenu(identifiers: ["WKMenuItemIdentifierReload", "", "WKMenuItemIdentifierCopy"]))
        #expect(!WebKitPageMenu.isPageMenu(identifiers: ["WKMenuItemIdentifierReload", "?"]))
        #expect(!WebKitPageMenu.isPageMenu(identifiers: ["", ""]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2209"))
    func backAndForwardGreyWithNowhereToGo() {
        #expect(!WebKitPageMenu.isEnabled(.back, canGoBack: false, canGoForward: true))
        #expect(WebKitPageMenu.isEnabled(.back, canGoBack: true, canGoForward: false))
        #expect(!WebKitPageMenu.isEnabled(.forward, canGoBack: true, canGoForward: false))
        #expect(WebKitPageMenu.isEnabled(.forward, canGoBack: false, canGoForward: true))
        for row in [WebKitPageMenu.Row.reload, .savePageAs, .print, .viewSource, .inspect] {
            #expect(WebKitPageMenu.isEnabled(row, canGoBack: false, canGoForward: false))
        }
    }
}
