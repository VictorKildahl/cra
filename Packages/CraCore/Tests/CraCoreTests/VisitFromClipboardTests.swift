import CraCore
import Testing

/// Visit from clipboard: an empty ⌘T lists a copied full address as its first row, once per copy, and under macOS's
/// paste guard reads the clipboard only on Return.
struct VisitFromClipboardTests {
    /// A read that counts how often the bar read the clipboard.
    final class Board {
        var text: String?
        var reads = 0
        init(_ text: String?) { self.text = text }
        func read() -> String? {
            reads += 1
            return text
        }
    }

    @Test func onlyAFullHTTPOrHTTPSAddressIsALink() {
        #expect(VisitFromClipboard.link("https://byearc.workers.dev/") == "https://byearc.workers.dev/")
        #expect(VisitFromClipboard.link("http://127.0.0.1:47114/page.html?n=1#top") == "http://127.0.0.1:47114/page.html?n=1#top")
        #expect(VisitFromClipboard.link("HTTPS://Example.com/A") == "HTTPS://Example.com/A", "the scheme in capitals is still the scheme")
        #expect(VisitFromClipboard.link("https://user@example.com") == "https://user@example.com")
        #expect(VisitFromClipboard.link("https://[::1]:8080/") == "https://[::1]:8080/")
        // A copy from a page often brings a line end or spaces around it.
        #expect(VisitFromClipboard.link("  https://example.com/a\n") == "https://example.com/a")
        for text in [nil, "", " \n", "example.com", "www.example.com/a", "ftp://example.com", "file:///Users/x/a.html",
                     "mailto:a@example.com", "https://", "https:///path", "https://:80/", "https://user@", "see https://example.com",
                     "https://example.com and more", "https://a.example\nhttps://b.example", "httpsx://example.com"] {
            #expect(VisitFromClipboard.link(text) == nil, "\(text.debugDescription) is not a full address")
        }
        let long = "https://example.com/" + String(repeating: "a", count: VisitFromClipboard.maxLength)
        #expect(VisitFromClipboard.link(long) == nil, "longer than an address bar takes")
    }

    /// Allowed (macOS before 15.4, or Cra allowed always): the bar reads the copy as it opens and lists the link.
    @Test func allowedTheRowShowsTheLinkItself() {
        var v = VisitFromClipboard()
        let board = Board("https://example.com/a")
        #expect(v.listing(copy: 7, hasText: true, access: .allowed, read: board.read) == .row(.link("https://example.com/a")))
        #expect(board.reads == 1)
        #expect(VisitFromClipboard.texts(.link("https://example.com/a")) == ("https://example.com/a", "Visit from clipboard"))
        board.text = "best pizza in town"
        #expect(v.listing(copy: 8, hasText: true, access: .allowed, read: board.read) == .none, "text that isn't a link lists nothing")
    }

    /// Guarded: ⌘T never reads the clipboard. It asks macOS (no alert), lists the row without the address, and Return reads.
    @Test func guardedTheBarReadsOnlyOnReturn() {
        var v = VisitFromClipboard()
        let board = Board("https://example.com/a")
        #expect(!VisitFromClipboard.readsWhenListing(.guarded))
        #expect(v.listing(copy: 7, hasText: true, access: .guarded, read: board.read) == .ask)
        v.answered(probableLink: true, copy: 7)
        #expect(v.listing(copy: 7, hasText: true, access: .guarded, read: board.read) == .row(.unread))
        #expect(v.listing(copy: 7, hasText: true, access: .guarded, read: board.read) == .row(.unread), "asked once per copy")
        #expect(board.reads == 0, "⌘T read nothing")
        #expect(VisitFromClipboard.texts(.unread) == ("Visit from clipboard", nil))
        #expect(v.opened(.unread, copy: 7, read: board.read) == .link("https://example.com/a"))
        #expect(board.reads == 1, "Return read it once")
    }

    @Test func guardedMacOSSaysItIsNoLink() {
        var v = VisitFromClipboard()
        #expect(v.listing(copy: 3, hasText: true, access: .guarded) { nil } == .ask)
        v.answered(probableLink: false, copy: 3)
        #expect(v.listing(copy: 3, hasText: true, access: .guarded) { nil } == .none)
    }

    /// macOS calls "example.com" a web address, but it isn't a full one: Return opens it as Paste and Go (⌥⌘V) opens the
    /// same text, and the copy is spent.
    @Test func guardedReturnOnAShortAddressOpensItAsPasteAndGo() {
        var v = VisitFromClipboard()
        _ = v.listing(copy: 4, hasText: true, access: .guarded) { nil }
        v.answered(probableLink: true, copy: 4)
        #expect(v.opened(.unread, copy: 4) { "example.com" } == .pasteAndGo("example.com"))
        #expect(v.listing(copy: 4, hasText: true, access: .guarded) { nil } == .none)
        // The text Paste and Go would open, on one line: an address or a search is Paste and Go's call, not the row's.
        for text in ["127.0.0.1:47114/page.html?n=short", " www.example.com/a\n", "best pizza in town", "ftp://example.com"] {
            #expect(v.opened(.unread, copy: 4) { text } == .pasteAndGo(PasteAndGo.line(text)!), "\(text.debugDescription)")
        }
        #expect(v.opened(.unread, copy: 4) { "  https://example.com/a\n" } == .link("https://example.com/a"), "a full address is the link")
    }

    /// Return reads no text (the user didn't allow the paste), or only space: nothing opens, as before.
    @Test func guardedReturnWithNoTextOpensNothing() {
        var v = VisitFromClipboard()
        _ = v.listing(copy: 4, hasText: true, access: .guarded) { nil }
        v.answered(probableLink: true, copy: 4)
        #expect(v.opened(.unread, copy: 4) { nil } == nil, "the user didn't allow the paste: nothing to open")
        #expect(v.opened(.unread, copy: 4) { " \n" } == nil)
        #expect(v.listing(copy: 4, hasText: true, access: .guarded) { nil } == .none)
    }

    /// An answer for a copy that is no longer on the clipboard changes nothing.
    @Test func aLateAnswerForAnOlderCopyIsIgnored() {
        var v = VisitFromClipboard()
        _ = v.listing(copy: 5, hasText: true, access: .guarded) { nil }
        _ = v.listing(copy: 6, hasText: true, access: .guarded) { nil }
        v.answered(probableLink: true, copy: 5)
        #expect(v.listing(copy: 6, hasText: true, access: .guarded) { nil } == .ask)
    }

    @Test func deniedOrNoTextListsNothing() {
        var v = VisitFromClipboard()
        let board = Board("https://example.com/a")
        #expect(v.listing(copy: 1, hasText: true, access: .denied, read: board.read) == .none)
        #expect(v.listing(copy: 1, hasText: false, access: .allowed, read: board.read) == .none)
        #expect(board.reads == 0)
    }

    /// Opened, the copy never shows again. The same text copied again is a new copy, and it shows.
    @Test func openedTheCopyIsSpent() {
        var v = VisitFromClipboard()
        let board = Board("https://example.com/a")
        let row = VisitFromClipboard.Row.link("https://example.com/a")
        #expect(v.listing(copy: 10, hasText: true, access: .allowed, read: board.read) == .row(row))
        #expect(v.opened(row, copy: 10, read: board.read) == .link("https://example.com/a"))
        #expect(board.reads == 1, "the link listed opens; Return reads nothing more")
        #expect(v.spent)
        #expect(v.listing(copy: 10, hasText: true, access: .allowed, read: board.read) == .none)
        #expect(v.listing(copy: 11, hasText: true, access: .allowed, read: board.read) == .row(row), "copied again")
    }

    /// Two bars closed with the row listed, without it opened: the copy is spent.
    @Test func twoClosesSpendTheCopy() {
        var v = VisitFromClipboard()
        let row = VisitFromClipboard.Row.link("https://example.com/a")
        for close in 1...VisitFromClipboard.closesBeforeItGoes {
            #expect(v.listing(copy: 20, hasText: true, access: .allowed) { "https://example.com/a" } == .row(row))
            v.closed(copy: 20)
            #expect(v.closes == close)
        }
        #expect(VisitFromClipboard.closesBeforeItGoes == 2)
        #expect(v.spent)
        #expect(v.listing(copy: 20, hasText: true, access: .allowed) { "https://example.com/a" } == .none)
        v.closed(copy: 20)
        #expect(v.closes == 2, "a bar that listed nothing counts nothing")
    }

    /// A close counted for an older copy, or before the copy moved on, never spends the new one.
    @Test func aNewCopyStartsOver() {
        var v = VisitFromClipboard()
        _ = v.listing(copy: 30, hasText: true, access: .allowed) { "https://example.com/a" }
        v.closed(copy: 30)
        #expect(v.listing(copy: 31, hasText: true, access: .allowed) { "https://example.com/b" } == .row(.link("https://example.com/b")))
        #expect(v.closes == 0)
        v.closed(copy: 30)
        #expect(v.closes == 0)
        #expect(!v.spent)
    }

    /// A link to the page in front (⇧⌘C, Copy URL) lists no row: it would open the page you are on. Compared as the bar
    /// compares rows, without `www.`, a trailing slash or trackers, as Copy URL copies it. The copy isn't spent: another
    /// tab in front lists it.
    @Test func allowedTheLinkOfThePageInFrontListsNoRow() {
        var v = VisitFromClipboard()
        let board = Board("https://example.com/a?id=1")
        #expect(v.listing(copy: 40, hasText: true, access: .allowed, pageInFront: "https://example.com/a?id=1", read: board.read) == .none)
        for page in ["https://www.example.com/a/?id=1", "https://EXAMPLE.com/a?id=1&utm_source=x", "https://example.com/a?utm_medium=y&id=1"] {
            #expect(v.listing(copy: 40, hasText: true, access: .allowed, pageInFront: page, read: board.read) == .none, "\(page)")
        }
        // The bar counts a close only for a row it listed (CommandBarController's clipboardListed).
        #expect(v.closes == 0 && !v.spent, "listing no row spends nothing")
        let row = VisitFromClipboard.Listing.row(.link("https://example.com/a?id=1"))
        for page in [nil, "", "https://example.com/a?id=2", "https://example.com/b?id=1", "https://example.org/a?id=1"] {
            #expect(v.listing(copy: 40, hasText: true, access: .allowed, pageInFront: page, read: board.read) == row, "\(page.debugDescription)")
        }
    }

    /// Under the guard the address is unknown until Return, so the row lists for the page in front too, unread.
    @Test func guardedThePageInFrontStillListsTheUnreadRow() {
        var v = VisitFromClipboard()
        let board = Board("https://example.com/a")
        #expect(v.listing(copy: 41, hasText: true, access: .guarded, pageInFront: "https://example.com/a", read: board.read) == .ask)
        v.answered(probableLink: true, copy: 41)
        #expect(v.listing(copy: 41, hasText: true, access: .guarded, pageInFront: "https://example.com/a", read: board.read) == .row(.unread))
        #expect(board.reads == 0)
    }

    /// macOS answers after the bar listed: on the top row the selection goes to the new row, else it stays on its row.
    @Test func aRowThatComesInLateTakesTheTopSelection() {
        #expect(VisitFromClipboard.selectionWhenRowComesIn(selected: 0, arrowed: false) == 0)
        #expect(VisitFromClipboard.selectionWhenRowComesIn(selected: 2, arrowed: false) == 3, "a row the pointer picked stays picked")
        #expect(VisitFromClipboard.selectionWhenRowComesIn(selected: 0, arrowed: true) == nil, "the arrows hold the rows")
    }
}
