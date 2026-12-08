import CraCore
import Testing

/// The Little Window's strip takes the page's colour as soon as the page has painted.
struct LittleStripColorTests {
    /// The background stands in from the moment the engine reports it, before the corner is read.
    @Test
    func theBackgroundStandsInUntilTheCornerIsRead() {
        var color = LittleStripColor()
        color.committed()
        color.background("")
        #expect(color.hex == "")
        color.background("#D32F2F")
        #expect(color.hex == "#D32F2F")
        color.sampled("#1A73E8")
        #expect(color.hex == "#1A73E8")
    }

    /// A background reported after the reading (a page that changes its background) leaves the reading.
    @Test
    func theReadingIsKeptUntilTheNextPage() {
        var color = LittleStripColor()
        color.sampled("#1A73E8")
        color.background("#FFFFFF")
        #expect(color.hex == "#1A73E8")
        color.committed()
        color.background("#FFFFFF")
        #expect(color.hex == "#FFFFFF")
    }

    /// The corner is read once per page: a frame's load ending later doesn't read it again (#1366).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1366"))
    func aPageIsReadOnce() {
        var color = LittleStripColor()
        color.committed()
        #expect(!color.isRead)
        color.sampled("#1A73E8")
        #expect(color.isRead)
        color.background("#FFFFFF")
        #expect(color.isRead)
        color.committed()
        #expect(!color.isRead)
    }

    /// A reading of the page before, landing after the new page's, doesn't colour the new page or stop it being read.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1366"))
    func aLateReadingOfThePageBeforeIsIgnored() {
        var color = LittleStripColor()
        color.committed()
        let before = color.page
        color.committed()
        color.sampled("#1A73E8", page: color.page)
        color.sampled("#D32F2F", page: before)
        #expect(color.hex == "#1A73E8")
        color.committed()
        color.sampled("#D32F2F", page: before)
        #expect(!color.isRead)
    }
}
