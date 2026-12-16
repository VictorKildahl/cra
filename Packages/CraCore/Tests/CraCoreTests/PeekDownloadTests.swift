import CraCore
import Testing

/// A Peek opened by a link that only downloads (#1756).
struct PeekDownloadTests {
    /// The link's Peek loaded nothing, then its download started: it closes, as Arc's does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1756"))
    func aBlankPeekClosesAsItsDownloadStarts() {
        #expect(PeekDownload.closesPeek(isPeek: true, closing: false, pageCommitted: false))
    }

    /// A Peek showing a page keeps it when the page downloads something; one already closing isn't closed again; a
    /// Little Window isn't a Peek.
    @Test func aPeekWithAPageStays() {
        #expect(!PeekDownload.closesPeek(isPeek: true, closing: false, pageCommitted: true))
        #expect(!PeekDownload.closesPeek(isPeek: true, closing: true, pageCommitted: false))
        #expect(!PeekDownload.closesPeek(isPeek: false, closing: false, pageCommitted: false))
    }
}
