import Foundation
import CraCore
import Testing

/// The download indicator over the Library button and the speed on Library ▸ Downloads, as in Arc 1.175 (#1172).
struct DownloadBinTests {
    /// While the download runs the badge stands alone where the file lands later; Cra drew the file's white document
    /// there, under a grey ring.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1172"))
    func theBadgeStandsInForTheFileWhileItRuns() {
        #expect(!DownloadBin.showsFile(running: true))
        #expect(DownloadBin.showsFile(running: false))
        #expect(DownloadBin.badgeSize == 20)
        #expect(DownloadBin.rowBadgeSize == 24)
        // Arc's blue, not the sidebar's ink.
        #expect(DownloadBin.ink == RGB(0x2A / 255.0, 0x2E / 255.0, 0xFF / 255.0))
    }

    /// With "Ask Where to Save Each File" the animation and the bin wait for the save panel's answer: a download with no
    /// file name yet is still asking, and one cancelled there never gets one. Cra threw the file at the Library button
    /// while the panel was open, and after Cancel. A profile that doesn't ask has nothing to wait for (#491's bin).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1645"))
    func theAnimationWaitsForTheSavePanel() {
        #expect(!DownloadBin.flies(asksWhereToSave: true, hasFileName: false))
        #expect(DownloadBin.flies(asksWhereToSave: true, hasFileName: true))
        #expect(DownloadBin.flies(asksWhereToSave: false, hasFileName: false))
        #expect(DownloadBin.flies(asksWhereToSave: false, hasFileName: true))
    }

    /// GitHub #1718 (Chandraprakash-Darji, 0.1.71 on macOS 27): hovering the download's thumbnail over the Library button
    /// didn't open the downloads list; only the button under it did. The thumbnail hangs up and to the right of the
    /// button and takes its clicks as the button's once it has a file (#491), so its hover is the button's too: the list
    /// opens wherever a click would open the Library. Without a file it leaves the button beside it alone, as its clicks do.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1718"))
    func theThumbnailOpensTheListOnHoverAsTheButtonDoes() {
        // A 28 pt button, its 32 pt bin 9 pt right and 12 pt up (a flipped view: y down), as LibraryButtonView lays them.
        let button = CGRect(x: 0, y: 0, width: 28, height: 28)
        let bin = CGRect(x: 7, y: -14, width: 32, height: 32)
        let area = DownloadBin.hoverArea(button: button, bin: bin, binHasFile: true)
        #expect(area.contains(CGPoint(x: 30, y: -8)), "the thumbnail's top right, outside the button")
        #expect(area.contains(CGPoint(x: 14, y: 14)), "the button")
        #expect(area.contains(bin) && area.contains(button))
        #expect(DownloadBin.hoverArea(button: button, bin: bin, binHasFile: false) == button)
        #expect(DownloadBin.hoverArea(button: button, bin: nil, binHasFile: true) == button)
    }

    /// A click on the indicator opens Downloads, never a Finder window; without a download up, the page last shown.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1172"))
    func aClickOnTheIndicatorOpensDownloads() {
        #expect(DownloadBin.page(binShown: true, last: .media) == .downloads)
        #expect(DownloadBin.page(binShown: false, last: .media) == .media)
    }

    /// Hovering a running download shows its speed, in the sizes the rows use.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1172"))
    func aRunningDownloadShowsItsSpeed() {
        #expect(DownloadRow.speedText(9_700_000) == "9.7 MB/s")
        #expect(DownloadRow.speedText(3_000_000) == "3 MB/s")
        #expect(DownloadRow.speedText(512) == "512 bytes/s")
        #expect(DownloadRow.speedText(nil) == nil)
        #expect(DownloadRow.speedText(0) == nil)
        #expect(DownloadRow.speedText(.infinity) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1172"))
    func hidingTheBinsDownloadTakesTheBinAway() {
        let now = Date()
        var cancelled = DownloadList.Live(id: 7, name: "big.zip", path: "/d/big.zip", started: now, received: 1, total: 9, percent: 0, updated: now)
        cancelled.cancelled = true
        // Cancelled, then Hide from Arc: the bin over the Library button goes with the row.
        #expect(DownloadBin.hidingTakesBin(.live(cancelled), binID: 7, binPath: "/d/big.zip"))
        #expect(DownloadBin.hidingTakesBin(.live(cancelled), binID: 7, binPath: ""))
        // A finished file hidden: its bin goes too.
        let file = DownloadList.Entry(id: UUID(), path: "/d/a.pdf", date: now)
        #expect(DownloadBin.hidingTakesBin(.finished(file), binID: 3, binPath: "/d/a.pdf"))
        // Another row hidden: the bin's download is still listed, so it stays.
        #expect(!DownloadBin.hidingTakesBin(.live(cancelled), binID: 8, binPath: "/d/other.zip"))
        #expect(!DownloadBin.hidingTakesBin(.finished(file), binID: 3, binPath: "/d/b.pdf"))
        #expect(!DownloadBin.hidingTakesBin(.finished(DownloadList.Entry(id: UUID(), path: "", date: now)), binID: 3, binPath: ""))
    }

    /// A Little Window's download lands on the main window's Library button. With that window full screen on another
    /// Space, Cra still threw the glyph at it: the flight's panel, a child window, brought the window into view for a
    /// moment. The glyph only flies at a window on the Space in front with its Library button shown.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1459"))
    func theGlyphFliesOnlyAtAWindowOnTheSpaceInFront() {
        #expect(DownloadBin.flies(windowVisible: true, onActiveSpace: true, libraryShown: true))
        // Full screen on another Space: visible to AppKit, but not in front.
        #expect(!DownloadBin.flies(windowVisible: true, onActiveSpace: false, libraryShown: true))
        // Minimised or hidden, or the sidebar (and its Library button) out of sight.
        #expect(!DownloadBin.flies(windowVisible: false, onActiveSpace: false, libraryShown: true))
        #expect(!DownloadBin.flies(windowVisible: true, onActiveSpace: true, libraryShown: false))
    }

    /// GitHub #1747: with the downloads list open, the latest download's thumbnail stayed drawn over the Library button
    /// when Cra found no row for it there: four newer ones, a file moved away.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func nothingIsDrawnOverTheButtonWhileTheListIsOpen() {
        #expect(!DownloadBin.showsOverButton(listOpen: true))
        #expect(DownloadBin.showsOverButton(listOpen: false))
    }
}

@Suite struct DownloadBinNoCheckTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1747"))
    func theBadgeGoesWithNoCheck() {
        #expect(!DownloadBin.marksFinish(finished: true))
        #expect(!DownloadBin.marksFinish(finished: false))
    }
}
