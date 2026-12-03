import CraCore
import Testing

/// The download indicator over the Library button and the speed on Library ▸ Downloads, as in Arc 1.175 (#1172).
struct DownloadBinTests {
    /// While the download runs the badge stands alone where the file lands later; Cra drew the file's white document
    /// there, under a grey ring.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func theBadgeStandsInForTheFileWhileItRuns() {
        #expect(!DownloadBin.showsFile(running: true))
        #expect(DownloadBin.showsFile(running: false))
        #expect(DownloadBin.badgeSize == 20)
        #expect(DownloadBin.rowBadgeSize == 24)
        // Arc's blue, not the sidebar's ink.
        #expect(DownloadBin.ink == RGB(0x2A / 255.0, 0x2E / 255.0, 0xFF / 255.0))
    }

    /// A click on the indicator opens Downloads, never a Finder window; without a download up, the page last shown.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func aClickOnTheIndicatorOpensDownloads() {
        #expect(DownloadBin.page(binShown: true, last: .media) == .downloads)
        #expect(DownloadBin.page(binShown: false, last: .media) == .media)
    }

    /// Hovering a running download shows its speed, in the sizes the rows use.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1172"))
    func aRunningDownloadShowsItsSpeed() {
        #expect(DownloadRow.speedText(9_700_000) == "9.7 MB/s")
        #expect(DownloadRow.speedText(3_000_000) == "3 MB/s")
        #expect(DownloadRow.speedText(512) == "512 bytes/s")
        #expect(DownloadRow.speedText(nil) == nil)
        #expect(DownloadRow.speedText(0) == nil)
        #expect(DownloadRow.speedText(.infinity) == nil)
    }
}
