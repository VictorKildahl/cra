import Foundation
import Testing
@testable import CraCore

struct CopyURLTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1758"))
    func theCommandBarsSelectedPageIsWhatCopies() {
        #expect(CopyURL.source(commandBarOpen: true, rowURL: "https://youtube.com/", rowIsPage: true) == .commandBarRow("https://youtube.com/"))
        // Closed, the bar's last row doesn't count.
        #expect(CopyURL.source(commandBarOpen: false, rowURL: "https://youtube.com/", rowIsPage: true) == .tabs)
        // A search row's address is the search engine's: ⇧⌘C stays the tab's, and the bar stays open (#1428).
        #expect(CopyURL.source(commandBarOpen: true, rowURL: "https://www.google.com/search?q=half+typed", rowIsPage: false) == .tabs)
        // No row, or one with no address (a command).
        #expect(CopyURL.source(commandBarOpen: true, rowURL: nil, rowIsPage: true) == .tabs)
        #expect(CopyURL.source(commandBarOpen: true, rowURL: "", rowIsPage: true) == .tabs)
    }

    @Test func onlyASingleWebAddressPastesAsALink() {
        let address = "https://example.com/a%20b?id=7#section"
        #expect(CopyURL.webAddress(address)?.absoluteString == address)
        #expect(CopyURL.webAddress("http://example.com") != nil)
        let query = "https://example.com/?tag=[Draft]%20Notes"
        #expect(CopyURL.webAddress(query)?.absoluteString == "https://example.com/?tag=%5BDraft%5D%20Notes")
        for text in [CleanURL.links([address, address]), CleanURL.markdown(title: "Page", url: address),
                     "file:///tmp/example", "just text", "https://"] {
            #expect(CopyURL.webAddress(text) == nil)
        }
    }
}
